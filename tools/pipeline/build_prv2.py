"""
Pipeline PRV2: OpenStreetMap + Elevacion DEM SRTM 30m -> formato binario PRV2 con CSR preconstruido.

Layout EdgeCSR (24 bytes, little-endian, identico a routing_core::EdgeCSR):
    <IIffIhH  (target u32, base_edge_id u32, distance_m f32, travel_time_s f32,
               name_id u32, delta_z_dm i16, flags u16)
"""

from __future__ import annotations

import argparse
import json
import math
import os
import pickle
import struct
import sys
import time
from array import array
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fetch_srtm_puno import DemSampler

MIN_NODOS_COMPONENTE = 30
R_TIERRA = 6371000.0
VEL_CLASE_KMH = [75.0, 75.0, 60.0, 50.0, 40.0, 32.0, 32.0, 22.0, 5.0]


def haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    rad = math.pi / 180.0
    dlat = (lat2 - lat1) * rad
    dlon = (lon2 - lon1) * rad
    a = math.sin(dlat / 2) ** 2 + math.cos(lat1 * rad) * math.cos(lat2 * rad) * math.sin(dlon / 2) ** 2
    return 2 * R_TIERRA * math.asin(min(1.0, math.sqrt(a)))


def simplificar(puntos: list[tuple[float, float]], tolerancia_m: float = 2.0) -> list[tuple[float, float]]:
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


def normalizar_nombre_via(nombre: str) -> str:
    s = nombre.strip()
    if not s:
        return ""
    for pref, nuevo in (
        ("Avenida ", "Av. "), ("AVENIDA ", "Av. "),
        ("Jirón Jirón ", "Jr. "), ("Jirón ", "Jr. "), ("Jiron ", "Jr. "),
        ("JIRÓN ", "Jr. "), ("JIRON ", "Jr. "),
        ("Pasaje ", "Psje. "), ("PASAJE ", "Psje. "),
    ):
        if s.startswith(pref):
            return nuevo + s[len(pref):].strip()
    return s


def e6(v: float) -> int:
    return int(round(v * 1e6))


def relleno4(n: int) -> int:
    return (4 - (n % 4)) % 4


def escribir_prv2(ruta: str,
                  nodos: list[tuple[float, float, int]],
                  aristas: list[dict],
                  nombres: list[str],
                  pois: list[dict]) -> dict:
    n = len(nodos)
    m = len(aristas)
    n_dir = 2 * m
    min_lat = min(p[0] for p in nodos)
    min_lon = min(p[1] for p in nodos)
    max_lat = max(p[0] for p in nodos)
    max_lon = max(p[1] for p in nodos)

    geom_lat, geom_lon, geom_ini = array("i"), array("i"), array("I")
    for a in aristas:
        geom_ini.append(len(geom_lat))
        for la_, lo_ in a["geom"]:
            geom_lat.append(e6(la_))
            geom_lon.append(e6(lo_))
    geom_ini.append(len(geom_lat))

    # Construir CSR saliente preordenado (EdgeCSR = 24 bytes: <IIffIhH)
    grados = [0] * n
    for a in aristas:
        grados[a["origen"]] += 1
        grados[a["destino"]] += 1
    head_out = array("I", [0])
    for g in grados:
        head_out.append(head_out[-1] + g)
    cur = list(head_out[:-1])

    edges_buf = bytearray(n_dir * 24)
    pack_edge = struct.Struct("<IIffIhH").pack_into
    for eid, a in enumerate(aristas):
        u, v = a["origen"], a["destino"]
        dist = float(a["metros"])
        tiempo = float(a["tiempo_s"])
        clase = int(a["clase"]) & 0xF
        via_f = int(a["flags"])
        nid = int(a["nombre"])
        dz = max(-32000, min(32000, (nodos[v][2] - nodos[u][2]) * 10))
        fuv = (clase << 8) | (2 if (via_f & 2) else 0)
        fvu = fuv | (1 if (via_f & 1) else 0)

        pack_edge(edges_buf, cur[u] * 24, v, eid, dist, tiempo, nid, dz, fuv)
        cur[u] += 1
        pack_edge(edges_buf, cur[v] * 24, u, eid, dist, tiempo, nid, -dz, fvu)
        cur[v] += 1

    nombres_bytes = [s.encode("utf-8") for s in nombres]
    offs = array("I", [0])
    for b in nombres_bytes:
        offs.append(offs[-1] + len(b))

    with open(ruta + ".part", "wb") as f:
        # Header 64 bytes
        f.write(b"PRV2")
        f.write(struct.pack("<HH", 2, 0b101))  # version=2, bit0=elev + bit2=prebuilt_csr
        f.write(struct.pack("<IIIIIIII", n, m, n_dir, len(geom_lat), len(nombres), 0, len(pois), 0))
        f.write(struct.pack("<iiiiII", e6(min_lat), e6(min_lon), e6(max_lat), e6(max_lon), 0, 0))

        f.write(array("i", (e6(p[0]) for p in nodos)).tobytes())
        f.write(array("i", (e6(p[1]) for p in nodos)).tobytes())
        elev_bytes = array("h", (max(-500, min(9000, p[2])) for p in nodos)).tobytes()
        f.write(elev_bytes)
        f.write(b"\0" * relleno4(len(elev_bytes)))

        f.write(array("I", (a["origen"] for a in aristas)).tobytes())
        f.write(array("I", (a["destino"] for a in aristas)).tobytes())
        f.write(array("f", (a["metros"] for a in aristas)).tobytes())
        f.write(array("f", (a["tiempo_s"] for a in aristas)).tobytes())
        f.write(bytes(a["clase"] for a in aristas))
        f.write(b"\0" * relleno4(m))
        f.write(bytes(a["flags"] for a in aristas))
        f.write(b"\0" * relleno4(m))
        f.write(array("I", (a["nombre"] for a in aristas)).tobytes())
        f.write(array("I", (a["localidad"] for a in aristas)).tobytes())
        f.write(array("I", (0 for _ in aristas)).tobytes())  # cod_cat_idx
        f.write(geom_ini.tobytes())
        f.write(geom_lat.tobytes())
        f.write(geom_lon.tobytes())

        f.write(head_out.tobytes())
        f.write(edges_buf)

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

    os.replace(ruta + ".part", ruta)
    return {
        "nodos": n,
        "aristas": m,
        "aristas_dirigidas": n_dir,
        "puntos_geom": len(geom_lat),
        "nombres": len(nombres),
        "poi": len(pois),
        "bytes": os.path.getsize(ruta),
        "elev_min_m": min(p[2] for p in nodos),
        "elev_max_m": max(p[2] for p in nodos),
    }


def construir_desde_cache(raiz: str, salida: str, reporte: str) -> dict:
    from shapely import STRtree, points

    t0 = time.time()
    cache = os.path.join(raiz, "tools", "regional", "cache", "peru-latest.osm.puno.pickle")
    if not os.path.exists(cache):
        raise FileNotFoundError(f"No se encontro {cache}; ejecuta primero tools/regional/construir_red_region.py")

    with open(cache, "rb") as f:
        vias, lugares, poi_lugares = pickle.load(f)

    dem = DemSampler(os.path.join(raiz, "tools", "regional", "cache", "srtm"))
    dem.precargar_region_puno()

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

    padre = list(range(len(nodos)))

    def raiz_dsu(x: int) -> int:
        while padre[x] != x:
            padre[x] = padre[padre[x]]
            x = padre[x]
        return x

    for a, b, *_ in segmentos:
        ra, rb = raiz_dsu(a), raiz_dsu(b)
        if ra != rb:
            padre[ra] = rb
    tam = defaultdict(int)
    for i in range(len(nodos)):
        tam[raiz_dsu(i)] += 1
    validos = {r for r, t in tam.items() if t >= MIN_NODOS_COMPONENTE}

    remap: dict[int, int] = {}
    nodos_finales: list[tuple[float, float, int]] = []
    for i, (la, lo) in enumerate(nodos):
        if raiz_dsu(i) in validos:
            remap[i] = len(nodos_finales)
            nodos_finales.append((la, lo, dem.sample(la, lo)))

    # Tabla desambiguada directamente compatible con Pool de EdgeCSR
    tabla: dict[str, int] = {"Vía Local Puno": 0}
    nombres: list[str] = ["Vía Local Puno"]

    def idx_nombre(s: str) -> int:
        i = tabla.get(s)
        if i is None:
            i = len(nombres)
            tabla[s] = i
            nombres.append(s)
        return i

    lugares_orden = sorted(lugares, key=lambda l: l[1])
    arbol_lugares = STRtree(points([(l[3], l[2]) for l in lugares_orden])) if lugares_orden else None

    medios = []
    aristas_raw = []
    for a, b, metros, info, geom in segmentos:
        if a not in remap:
            continue
        medio = geom[len(geom) // 2]
        medios.append((medio[1], medio[0]))
        aristas_raw.append((remap[a], remap[b], round(metros, 1), info, geom))

    localidades = ["Puno"] * len(aristas_raw)
    if arbol_lugares is not None and aristas_raw:
        cercanos = arbol_lugares.nearest(points(medios))
        for i, li in enumerate(cercanos):
            localidades[i] = lugares_orden[int(li)][0]

    aristas = []
    for (u, v, metros, info, geom), loc in zip(aristas_raw, localidades):
        base_nom = normalizar_nombre_via(info["nombre"])
        if base_nom:
            clave = f"{base_nom} ({loc})" if (loc and loc != "Puno") else base_nom
        else:
            clave = "Vía Local Puno"
        clase = int(info["clase"])
        vel_ms = VEL_CLASE_KMH[clase if 0 <= clase <= 8 else 6] / 3.6
        aristas.append({
            "origen": u,
            "destino": v,
            "metros": metros,
            "tiempo_s": round(metros / vel_ms, 2),
            "clase": clase,
            "flags": (1 if info["sentido"] != 0 else 0) | (2 if clase == 8 else 0),
            "nombre": idx_nombre(clave),
            "localidad": 0,
            "geom": geom,
        })

    arbol_nodos = STRtree(points([(p[1], p[0]) for p in nodos_finales]))
    pois = []
    fuentes = [(l[0], l[1], l[2], l[3]) for l in lugares] + [(p[0], 3, p[1], p[2]) for p in poi_lugares]
    if fuentes:
        cerc = arbol_nodos.nearest(points([(f[3], f[2]) for f in fuentes]))
        for (nombre, tipo, la, lo), ni in zip(fuentes, cerc):
            pois.append({"nodo": int(ni), "tipo": tipo, "nombre": idx_nombre(nombre), "lat": la, "lon": lo})

    stats = escribir_prv2(salida, nodos_finales, aristas, nombres, pois)
    stats["dem_tiles_descargados"] = dem.tiles_descargados
    stats["dem_tiles_cacheados"] = dem.tiles_cacheados
    stats["dem_tiles_fallidos"] = dem.tiles_fallidos
    stats["segundos"] = round(time.time() - t0, 2)
    os.makedirs(os.path.dirname(reporte), exist_ok=True)
    with open(reporte, "w", encoding="utf-8") as f:
        json.dump(stats, f, ensure_ascii=False, indent=2)
    return stats


def main() -> int:
    raiz = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap = argparse.ArgumentParser()
    ap.add_argument("--salida", default=os.path.join(raiz, "flutter_app", "assets", "data", "puno_region_v2.prv2"))
    ap.add_argument("--reporte", default=os.path.join(raiz, "tools", "pipeline", "reporte_prv2.json"))
    args = ap.parse_args()
    os.makedirs(os.path.dirname(args.salida), exist_ok=True)
    stats = construir_desde_cache(raiz, args.salida, args.reporte)
    print(json.dumps(stats, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
