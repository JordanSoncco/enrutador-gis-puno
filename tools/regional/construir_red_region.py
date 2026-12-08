"""
Pipeline offline: OpenStreetMap (Geofabrik) -> grafo vial compacto de la Región Puno (formato PRV1).

Uso:
    python tools/regional/construir_red_region.py                      # región completa
    python tools/regional/construir_red_region.py --fixture salida.bin # grafo mini para pruebas

El binario resultante lo leen tanto Dart (RedVialCompacta) como C++ (EnrutadorUrbano::cargarDesdeBinario).
Formato (little-endian, struct-of-arrays):
    Header : magic 'PRV1' | version u16 | reservado u16 | nNodos u32 | nAristas u32 | nPuntosGeom u32
             | nNombres u32 | nPOI u32 | nCeldasX u32 | nCeldasY u32 | tamCeldaE6 i32 | bbox 4*i32 (minLat,minLon,maxLat,maxLon)
    Nodos  : lat i32[n], lon i32[n]                                   (microgrados)
    Aristas: origen u32[m], destino u32[m], metros f32[m], clase u8[m], flags u8[m],
             nombreIdx u32[m], localidadIdx u32[m], geomInicio u32[m+1]
    Geom   : lat i32[g], lon i32[g]
    Nombres: offsets u32[k+1], bytes UTF-8
    POI    : nodo u32[p], tipo u8[p], nombreIdx u32[p], lat i32[p], lon i32[p]
    Grilla : celdaInicio u32[cx*cy+1], aristaIds u32[...]
Los índices de nodo son 0-based en el archivo; Dart y C++ usan id = índice + 1.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import struct
import sys
import time
from array import array
from collections import defaultdict

URL_PBF = "https://download.geofabrik.de/south-america/peru-latest.osm.pbf"
ISO_REGION = "PE-PUN"
BBOX_REGION = (-17.40, -71.20, -12.90, -68.70)  # minLat, minLon, maxLat, maxLon (margen incluido)
TAM_CELDA = 0.02  # grados (~2.2 km)
MIN_NODOS_COMPONENTE = 30

# Clases de vía (0 = más importante). bit0 flags = sentido único, bit1 = solo peatonal.
CLASES = {
    "motorway": 0, "motorway_link": 0,
    "trunk": 1, "trunk_link": 1,
    "primary": 2, "primary_link": 2,
    "secondary": 3, "secondary_link": 3,
    "tertiary": 4, "tertiary_link": 4,
    "unclassified": 5,
    "residential": 6,
    "living_street": 7, "service": 7,
    "pedestrian": 8, "footway": 8,
}
SERVICE_EXCLUIDOS = {"driveway", "parking_aisle", "drive-through", "emergency_access"}
TIPOS_LUGAR = {"city": 0, "town": 1, "village": 2}
AMENITIES_POI = {"university", "hospital", "bus_station", "marketplace", "college", "clinic", "townhall"}

R_TIERRA = 6371000.0


def haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    rad = math.pi / 180.0
    dlat = (lat2 - lat1) * rad
    dlon = (lon2 - lon1) * rad
    a = math.sin(dlat / 2) ** 2 + math.cos(lat1 * rad) * math.cos(lat2 * rad) * math.sin(dlon / 2) ** 2
    return 2 * R_TIERRA * math.asin(min(1.0, math.sqrt(a)))


def simplificar(puntos: list[tuple[float, float]], tolerancia_m: float = 2.0) -> list[tuple[float, float]]:
    """Douglas-Peucker en metros aproximados (proyección equirectangular local)."""
    if len(puntos) <= 2:
        return puntos
    lat0 = puntos[0][0] * math.pi / 180.0
    kx = 111320.0 * math.cos(lat0)
    ky = 110540.0
    xy = [(p[1] * kx, p[0] * ky) for p in puntos]
    conservar = [False] * len(puntos)
    conservar[0] = conservar[-1] = True
    pila = [(0, len(puntos) - 1)]
    while pila:
        i, j = pila.pop()
        ax, ay = xy[i]
        bx, by = xy[j]
        dx, dy = bx - ax, by - ay
        largo2 = dx * dx + dy * dy
        mejor, idx = -1.0, -1
        for k in range(i + 1, j):
            px, py = xy[k]
            if largo2 == 0:
                d = math.hypot(px - ax, py - ay)
            else:
                t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / largo2))
                d = math.hypot(px - (ax + t * dx), py - (ay + t * dy))
            if d > mejor:
                mejor, idx = d, k
        if mejor > tolerancia_m and idx > 0:
            conservar[idx] = True
            pila.append((i, idx))
            pila.append((idx, j))
    return [p for p, c in zip(puntos, conservar) if c]


# ---------------------------------------------------------------------------
# Escritura del formato PRV1
# ---------------------------------------------------------------------------

def e6(v: float) -> int:
    return int(round(v * 1e6))


def relleno4(n: int) -> int:
    """Bytes de relleno para que la siguiente sección quede alineada a 4 bytes."""
    return (4 - n % 4) % 4


def escribir_binario(ruta: str, nodos: list[tuple[float, float]], aristas: list[dict],
                     nombres: list[str], pois: list[dict]) -> dict:
    """aristas: dicts con origen, destino (0-based), metros, clase, flags, nombre, localidad, geom[(lat,lon)]."""
    n, m = len(nodos), len(aristas)
    min_lat = min(p[0] for p in nodos)
    min_lon = min(p[1] for p in nodos)
    max_lat = max(p[0] for p in nodos)
    max_lon = max(p[1] for p in nodos)
    cx = max(1, int(math.ceil((max_lon - min_lon) / TAM_CELDA)) + 1)
    cy = max(1, int(math.ceil((max_lat - min_lat) / TAM_CELDA)) + 1)

    geom_lat, geom_lon, geom_ini = array("i"), array("i"), array("I")
    celdas: dict[int, list[int]] = defaultdict(list)
    for idx, a in enumerate(aristas):
        geom_ini.append(len(geom_lat))
        la = [p[0] for p in a["geom"]]
        lo = [p[1] for p in a["geom"]]
        for la_, lo_ in a["geom"]:
            geom_lat.append(e6(la_))
            geom_lon.append(e6(lo_))
        x0 = int((min(lo) - min_lon) / TAM_CELDA)
        x1 = int((max(lo) - min_lon) / TAM_CELDA)
        y0 = int((min(la) - min_lat) / TAM_CELDA)
        y1 = int((max(la) - min_lat) / TAM_CELDA)
        for yy in range(max(0, y0), min(cy - 1, y1) + 1):
            for xx in range(max(0, x0), min(cx - 1, x1) + 1):
                celdas[yy * cx + xx].append(idx)
    geom_ini.append(len(geom_lat))

    celda_ini, celda_ids = array("I"), array("I")
    for c in range(cx * cy):
        celda_ini.append(len(celda_ids))
        celda_ids.extend(celdas.get(c, ()))
    celda_ini.append(len(celda_ids))

    nombres_bytes = [s.encode("utf-8") for s in nombres]
    offs = array("I", [0])
    for b in nombres_bytes:
        offs.append(offs[-1] + len(b))

    with open(ruta + ".part", "wb") as f:
        f.write(b"PRV1")
        f.write(struct.pack("<HH", 1, 0))
        f.write(struct.pack("<IIIIIIIi", n, m, len(geom_lat), len(nombres), len(pois), cx, cy, e6(TAM_CELDA)))
        f.write(struct.pack("<iiii", e6(min_lat), e6(min_lon), e6(max_lat), e6(max_lon)))
        f.write(array("i", (e6(p[0]) for p in nodos)).tobytes())
        f.write(array("i", (e6(p[1]) for p in nodos)).tobytes())
        f.write(array("I", (a["origen"] for a in aristas)).tobytes())
        f.write(array("I", (a["destino"] for a in aristas)).tobytes())
        f.write(array("f", (a["metros"] for a in aristas)).tobytes())
        f.write(bytes(a["clase"] for a in aristas))
        f.write(b"\0" * relleno4(m))
        f.write(bytes(a["flags"] for a in aristas))
        f.write(b"\0" * relleno4(m))
        f.write(array("I", (a["nombre"] for a in aristas)).tobytes())
        f.write(array("I", (a["localidad"] for a in aristas)).tobytes())
        f.write(geom_ini.tobytes())
        f.write(geom_lat.tobytes())
        f.write(geom_lon.tobytes())
        f.write(offs.tobytes())
        for b in nombres_bytes:
            f.write(b)
        f.write(b"\0" * relleno4(offs[-1]))
        f.write(array("I", (p["nodo"] for p in pois)).tobytes())
        f.write(bytes(p["tipo"] for p in pois))
        f.write(b"\0" * relleno4(len(pois)))
        f.write(array("I", (p["nombre"] for p in pois)).tobytes())
        f.write(array("i", (e6(p["lat"]) for p in pois)).tobytes())
        f.write(array("i", (e6(p["lon"]) for p in pois)).tobytes())
        f.write(celda_ini.tobytes())
        f.write(celda_ids.tobytes())
    os.replace(ruta + ".part", ruta)
    return {"nodos": n, "aristas": m, "puntos_geom": len(geom_lat), "nombres": len(nombres),
            "poi": len(pois), "celdas": [cx, cy], "bytes": os.path.getsize(ruta)}


# ---------------------------------------------------------------------------
# Fixture mini para pruebas unitarias
# ---------------------------------------------------------------------------

def construir_fixture(ruta: str) -> dict:
    """Cuadrícula 3x3 alrededor del Parque Pino + una vía de sentido único y una peatonal."""
    base_lat, base_lon, paso = -15.8400, -70.0240, 0.0010
    nodos = [(base_lat + fy * paso, base_lon + fx * paso) for fy in range(3) for fx in range(3)]
    nombres = ["", "Puno", "Jr. Lima", "Av. El Sol", "Jr. Peatonal", "Jr. Sentido Unico", "Parque Pino"]
    aristas = []

    def agregar(a: int, b: int, clase: int, flags: int, nombre: int):
        geom = [nodos[a], nodos[b]]
        aristas.append({"origen": a, "destino": b, "metros": haversine(*nodos[a], *nodos[b]),
                        "clase": clase, "flags": flags, "nombre": nombre, "localidad": 1, "geom": geom})

    for fy in range(3):
        for fx in range(2):
            a = fy * 3 + fx
            nombre = 2 if fy == 1 else 3
            flags = 1 if (fy == 2 and fx == 0) else 0
            agregar(a, a + 1, 6 if nombre == 2 else 2, flags, 5 if flags else nombre)
    for fx in range(3):
        for fy in range(2):
            a = fy * 3 + fx
            peatonal = fx == 2 and fy == 0
            agregar(a, a + 3, 8 if peatonal else 6, 2 if peatonal else 0, 4 if peatonal else 2)
    pois = [{"nodo": 4, "tipo": 3, "nombre": 6, "lat": nodos[4][0], "lon": nodos[4][1]},
            {"nodo": 0, "tipo": 0, "nombre": 1, "lat": nodos[0][0], "lon": nodos[0][1]}]
    return escribir_binario(ruta, nodos, aristas, nombres, pois)


# ---------------------------------------------------------------------------
# Región completa desde OSM
# ---------------------------------------------------------------------------

def descargar(url: str, destino: str) -> None:
    import requests
    if os.path.exists(destino) and time.time() - os.path.getmtime(destino) < 7 * 86400:
        print(f"[pbf] usando caché {destino}")
        return
    print(f"[pbf] descargando {url}")
    with requests.get(url, stream=True, timeout=60) as r:
        r.raise_for_status()
        total = int(r.headers.get("Content-Length", 0))
        hecho = 0
        with open(destino + ".part", "wb") as f:
            for bloque in r.iter_content(1 << 20):
                f.write(bloque)
                hecho += len(bloque)
                if total:
                    print(f"\r[pbf] {hecho * 100 // total}%", end="", flush=True)
    os.replace(destino + ".part", destino)
    print()


def obtener_poligono_region(pbf: str):
    import osmium
    from shapely import wkb
    from shapely.ops import unary_union

    fab = osmium.geom.WKBFactory()
    partes = []
    for obj in osmium.FileProcessor(pbf).with_areas(osmium.filter.KeyFilter("ISO3166-2")):
        if obj.is_area() and obj.tags.get("ISO3166-2") == ISO_REGION:
            partes.append(wkb.loads(fab.create_multipolygon(obj), hex=True))
    if not partes:
        raise RuntimeError("No se encontró el límite PE-PUN en el PBF")
    return unary_union(partes)


def construir_region(pbf: str, salida: str, reporte: str) -> dict:
    import pickle
    from shapely import STRtree, points

    t0 = time.time()
    cache = os.path.splitext(pbf)[0] + ".puno.pickle"
    if os.path.exists(cache) and os.path.getmtime(cache) > os.path.getmtime(pbf):
        with open(cache, "rb") as f:
            vias, lugares, poi_lugares = pickle.load(f)
        print(f"[cache] vías={len(vias)} lugares={len(lugares)} ({time.time() - t0:.1f}s)")
    else:
        vias, lugares, poi_lugares = leer_osm_region(pbf)
        with open(cache, "wb") as f:
            pickle.dump((vias, lugares, poi_lugares), f, protocol=pickle.HIGHEST_PROTOCOL)
    return construir_grafo(vias, lugares, poi_lugares, salida, reporte, t0, STRtree, points)


def leer_osm_region(pbf: str):
    import osmium
    import shapely

    t0 = time.time()
    poligono = obtener_poligono_region(pbf)
    zona = poligono.buffer(0.02)  # ~2 km de margen
    shapely.prepare(zona)
    with open(os.path.join(os.path.dirname(pbf), "puno_region.geojson"), "w", encoding="utf-8") as f:
        f.write(shapely.to_geojson(zona.simplify(0.005)))
    print(f"[region] polígono PE-PUN listo ({time.time() - t0:.1f}s)")

    min_lat, min_lon, max_lat, max_lon = BBOX_REGION
    vias: list[tuple[list[int], list[tuple[float, float]], dict]] = []
    lugares: list[tuple[str, int, float, float]] = []
    poi_lugares: list[tuple[str, float, float]] = []

    filtro_tags = osmium.filter.KeyFilter("highway", "place", "amenity")
    proc = osmium.FileProcessor(pbf).with_locations().with_filter(filtro_tags)
    for obj in proc:
        if obj.is_node():
            loc = obj.location
            if not (min_lat <= loc.lat <= max_lat and min_lon <= loc.lon <= max_lon):
                continue
            nombre = obj.tags.get("name")
            if not nombre:
                continue
            tipo = TIPOS_LUGAR.get(obj.tags.get("place", ""))
            if tipo is not None:
                lugares.append((nombre, tipo, loc.lat, loc.lon))
            elif obj.tags.get("amenity") in AMENITIES_POI:
                poi_lugares.append((nombre, loc.lat, loc.lon))
        elif obj.is_way():
            hw = obj.tags.get("highway")
            clase = CLASES.get(hw or "")
            if clase is None:
                continue
            if hw == "service" and obj.tags.get("service") in SERVICE_EXCLUIDOS:
                continue
            nombre = obj.tags.get("name") or obj.tags.get("ref") or ""
            if hw == "footway" and not nombre:
                continue
            try:
                refs = [n.ref for n in obj.nodes]
                coords = [(n.lat, n.lon) for n in obj.nodes]
            except osmium.InvalidLocationError:
                continue
            if len(refs) < 2:
                continue
            if not any(min_lat <= la <= max_lat and min_lon <= lo <= max_lon for la, lo in coords):
                continue
            oneway = obj.tags.get("oneway", "")
            sentido = 0
            if oneway in ("yes", "1", "true") or obj.tags.get("junction") in ("roundabout", "circular") \
                    or hw in ("motorway", "motorway_link"):
                sentido = 1
            elif oneway == "-1":
                sentido = -1
            if oneway == "no":
                sentido = 0
            vias.append((refs, coords, {"clase": clase, "nombre": nombre, "sentido": sentido}))
    print(f"[osm] vías={len(vias)} lugares={len(lugares)} poi={len(poi_lugares)} ({time.time() - t0:.1f}s)")

    # Recortar al polígono (una vía entra si algún vértice cae dentro de la zona).
    def dentro(la: float, lo: float) -> bool:
        return bool(shapely.contains_xy(zona, lo, la))

    vias = [v for v in vias if any(dentro(la, lo) for la, lo in v[1][:: max(1, len(v[1]) // 6)] + [v[1][-1]])]
    lugares = [l for l in lugares if dentro(l[2], l[3])]
    poi_lugares = [p for p in poi_lugares if dentro(p[1], p[2])]
    print(f"[recorte] vías={len(vias)} lugares={len(lugares)}")
    return vias, lugares, poi_lugares


def normalizar_nombre_via(nombre: str) -> str:
    s = nombre.strip()
    if not s:
        return ""
    reemplazos = (
        ("Avenida ", "Av. "),
        ("AVENIDA ", "Av. "),
        ("Jirón Jirón ", "Jr. "),
        ("Jirón ", "Jr. "),
        ("Jiron ", "Jr. "),
        ("JIRÓN ", "Jr. "),
        ("JIRON ", "Jr. "),
        ("Pasaje ", "Psje. "),
        ("PASAJE ", "Psje. "),
    )
    for pref, nuevo in reemplazos:
        if s.startswith(pref):
            return nuevo + s[len(pref):].strip()
    return s


def construir_grafo(vias, lugares, poi_lugares, salida, reporte, t0, STRtree, points) -> dict:
    # Intersecciones: nodos usados por >1 vía (o repetidos) + extremos.
    uso: dict[int, int] = defaultdict(int)
    for refs, _, _ in vias:
        for r in refs:
            uso[r] += 1
        uso[refs[0]] += 1
        uso[refs[-1]] += 1

    id_nodo: dict[int, int] = {}
    nodos: list[tuple[float, float]] = []

    def nodo_de(ref: int, coord: tuple[float, float]) -> int:
        idx = id_nodo.get(ref)
        if idx is None:
            idx = len(nodos)
            id_nodo[ref] = idx
            nodos.append(coord)
        return idx

    segmentos = []
    for refs, coords, info in vias:
        if info["sentido"] == -1:
            refs, coords = refs[::-1], coords[::-1]
        inicio = 0
        for k in range(1, len(refs)):
            if uso[refs[k]] > 1 or k == len(refs) - 1:
                geom = coords[inicio:k + 1]
                if refs[inicio] != refs[k]:
                    metros = sum(haversine(*geom[i], *geom[i + 1]) for i in range(len(geom) - 1))
                    if metros > 0.5:
                        a = nodo_de(refs[inicio], coords[inicio])
                        b = nodo_de(refs[k], coords[k])
                        segmentos.append((a, b, metros, info, simplificar(geom)))
                inicio = k

    # Componentes conexas (no dirigidas) con union-find; se descartan islas pequeñas.
    padre = list(range(len(nodos)))

    def raiz(x: int) -> int:
        while padre[x] != x:
            padre[x] = padre[padre[x]]
            x = padre[x]
        return x

    for a, b, *_ in segmentos:
        ra, rb = raiz(a), raiz(b)
        if ra != rb:
            padre[ra] = rb
    tam = defaultdict(int)
    for i in range(len(nodos)):
        tam[raiz(i)] += 1
    validos = {r for r, t in tam.items() if t >= MIN_NODOS_COMPONENTE}
    remap: dict[int, int] = {}
    nodos_finales: list[tuple[float, float]] = []
    for i, p in enumerate(nodos):
        if raiz(i) in validos:
            remap[i] = len(nodos_finales)
            nodos_finales.append(p)

    # Tabla de nombres (índice 0 = sin nombre).
    tabla: dict[str, int] = {"": 0}
    nombres: list[str] = [""]

    def idx_nombre(s: str) -> int:
        i = tabla.get(s)
        if i is None:
            i = len(nombres)
            tabla[s] = i
            nombres.append(s)
        return i

    # Localidad más cercana para cada arista (distingue "Jr. Lima · Puno" de "Jr. Lima · Juliaca").
    lugares_orden = sorted(lugares, key=lambda l: l[1])
    arbol_lugares = STRtree(points([(l[3], l[2]) for l in lugares_orden])) if lugares_orden else None

    aristas = []
    medios = []
    for a, b, metros, info, geom in segmentos:
        if a not in remap:
            continue
        medio = geom[len(geom) // 2]
        medios.append((medio[1], medio[0]))
        aristas.append({"origen": remap[a], "destino": remap[b], "metros": round(metros, 1),
                        "clase": info["clase"],
                        "flags": (1 if info["sentido"] != 0 else 0) | (2 if info["clase"] == 8 else 0),
                        "nombre": idx_nombre(normalizar_nombre_via(info["nombre"])), "localidad": 0, "geom": geom})
    if arbol_lugares is not None and aristas:
        cercanos = arbol_lugares.nearest(points(medios))
        for arista, li in zip(aristas, cercanos):
            arista["localidad"] = idx_nombre(lugares_orden[int(li)][0])

    # POIs: localidades + lugares destacados enganchados al nodo más cercano.
    arbol_nodos = STRtree(points([(p[1], p[0]) for p in nodos_finales]))
    pois = []
    fuentes = [(l[0], l[1], l[2], l[3]) for l in lugares] + [(p[0], 3, p[1], p[2]) for p in poi_lugares]
    if fuentes:
        cerc = arbol_nodos.nearest(points([(f[3], f[2]) for f in fuentes]))
        for (nombre, tipo, la, lo), ni in zip(fuentes, cerc):
            pois.append({"nodo": int(ni), "tipo": tipo, "nombre": idx_nombre(nombre), "lat": la, "lon": lo})

    stats = escribir_binario(salida, nodos_finales, aristas, nombres, pois)
    stats["km_totales"] = round(sum(a["metros"] for a in aristas) / 1000.0, 1)
    stats["componentes_descartadas"] = len(tam) - len(validos)
    stats["sentido_unico"] = sum(1 for a in aristas if a["flags"] & 1)
    stats["peatonales"] = sum(1 for a in aristas if a["flags"] & 2)
    stats["por_clase"] = {str(c): sum(1 for a in aristas if a["clase"] == c) for c in range(9)}
    stats["segundos"] = round(time.time() - t0, 1)
    with open(reporte, "w", encoding="utf-8") as f:
        json.dump(stats, f, ensure_ascii=False, indent=2)
    return stats


def main() -> int:
    raiz = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pbf", default=os.path.join(raiz, "tools", "regional", "cache", "peru-latest.osm.pbf"))
    ap.add_argument("--salida", default=os.path.join(raiz, "flutter_app", "assets", "data", "puno_region_v1.bin"))
    ap.add_argument("--reporte", default=os.path.join(raiz, "tools", "regional", "reporte_red.json"))
    ap.add_argument("--fixture", help="Genera solo el grafo mini de pruebas en la ruta dada")
    args = ap.parse_args()

    if args.fixture:
        print(json.dumps(construir_fixture(args.fixture), indent=2))
        return 0
    os.makedirs(os.path.dirname(args.pbf), exist_ok=True)
    os.makedirs(os.path.dirname(args.salida), exist_ok=True)
    descargar(URL_PBF, args.pbf)
    print(json.dumps(construir_region(args.pbf, args.salida, args.reporte), indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
