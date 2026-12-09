"""Extrae lugares de interes (POIs) de la Region Puno desde `peru-latest.osm.pbf`
y construye una base de datos SQLite FTS5 ligera (`flutter_app/assets/data/puno_pois.db`).

Disenado sin `.with_areas()` para mantener la lectura de 250 MB < 20 segundos:
  - Pase 1: Nodos dentro de la bbox de Puno con etiquetas de POI y `name`.
            Al mismo tiempo identifica Ways con etiquetas de POI y `name` en todo el PBF.
  - Pase 2: Para los Ways POI seleccionados, colecta las coordenadas de sus nodos
            y calcula el centroide aritmetico simple.
  - Filtrado exacto por `flutter_app/assets/data/puno_region.geojson` usando Shapely.
"""

from __future__ import annotations

import json
import pathlib
import sqlite3
import sys
import time
from typing import Optional

ROOT = pathlib.Path(__file__).resolve().parents[2]
CACHE_DIR = ROOT / "tools" / "regional" / "cache"
PBF_PATH = CACHE_DIR / "peru-latest.osm.pbf"
PUNO_POLY_PATH = ROOT / "flutter_app" / "assets" / "data" / "puno_region.geojson"
OUT_DB_PATH = ROOT / "flutter_app" / "assets" / "data" / "puno_pois.db"

# BBox amplio de la Region Puno antes del recorte poligonal exacto
PUNO_MIN_LON, PUNO_MIN_LAT = -71.30, -17.35
PUNO_MAX_LON, PUNO_MAX_LAT = -68.70, -12.95


def classify_poi(tags) -> Optional[tuple[str, str, int]]:
    """Mapea etiquetas OSM a (categoria_normalizada, subcategoria, importancia 1..5)."""
    name = (tags.get("name:es") or tags.get("name") or "").strip()
    if not name:
        return None

    amenity = tags.get("amenity", "")
    shop = tags.get("shop", "")
    leisure = tags.get("leisure", "")
    place = tags.get("place", "")
    tourism = tags.get("tourism", "")
    historic = tags.get("historic", "")
    healthcare = tags.get("healthcare", "")
    railway = tags.get("railway", "")
    aeroway = tags.get("aeroway", "")

    has_wiki = bool(tags.get("wikidata") or tags.get("wikimedia_commons") or tags.get("wikipedia"))
    bonus = 2 if has_wiki else 0

    if place == "square" or (leisure in ("park", "garden", "common") and ("plaza" in name.lower() or "parque" in name.lower() or leisure == "park")):
        imp = 5 if "armas" in name.lower() or "plaza" in name.lower() else 3
        return ("plaza", leisure or place or "square", min(5, imp + bonus))

    if amenity == "marketplace" or shop in ("supermarket", "mall", "department_store"):
        imp = 5 if amenity == "marketplace" or "mercado" in name.lower() else 3
        return ("mercado", amenity or shop, min(5, imp + bonus))

    if amenity in ("hospital", "clinic") or healthcare in ("hospital", "clinic"):
        imp = 5 if amenity == "hospital" or healthcare == "hospital" else 4
        return ("hospital", amenity or healthcare, min(5, imp + bonus))

    if amenity == "pharmacy" or healthcare == "pharmacy":
        return ("farmacia", "pharmacy", min(5, 3 + bonus))

    if amenity in ("university", "college"):
        return ("universidad", amenity, min(5, 5 + bonus))

    if amenity in ("school", "kindergarten"):
        return ("colegio", amenity, min(5, 3 + bonus))

    if amenity in ("restaurant", "cafe", "fast_food"):
        return ("restaurante", amenity, min(5, 2 + bonus))

    if amenity == "fuel":
        return ("grifo", "fuel", min(5, 3 + bonus))

    if amenity in ("bus_station", "ferry_terminal") or railway == "station" or aeroway == "aerodrome":
        return ("transporte", amenity or railway or aeroway, min(5, 4 + bonus))

    if amenity in ("bank", "police", "townhall", "courthouse", "post_office"):
        imp = 4 if amenity == "townhall" else 3
        return ("servicio", amenity, min(5, imp + bonus))

    if tourism in ("attraction", "museum", "viewpoint", "hotel", "hostel", "monument") or historic:
        imp = 5 if tourism in ("attraction", "museum", "viewpoint") or historic else 3
        return ("turismo", tourism or historic, min(5, imp + bonus))

    if amenity == "place_of_worship" and (has_wiki or any(k in name.lower() for k in ("catedral", "basilica", "basílica", "iglesia", "templo", "santuario"))):
        imp = 5 if "catedral" in name.lower() or "basil" in name.lower() or has_wiki else 3
        return ("turismo", "place_of_worship", min(5, imp + bonus))

    return None


def extract_address(tags) -> str:
    parts = []
    street = tags.get("addr:street") or ""
    house = tags.get("addr:housenumber") or ""
    city = tags.get("addr:city") or tags.get("addr:district") or ""
    if street:
        parts.append(f"{street} {house}".strip())
    if city:
        parts.append(city)
    return ", ".join(parts)


def load_puno_polygon():
    from shapely.geometry import shape
    from shapely.ops import unary_union
    from shapely.prepared import prep

    data = json.loads(PUNO_POLY_PATH.read_text(encoding="utf-8"))
    geoms = []
    if data.get("type") == "FeatureCollection":
        for feat in data.get("features", []):
            geoms.append(shape(feat["geometry"]))
    elif data.get("type") == "Feature":
        geoms.append(shape(data["geometry"]))
    else:
        geoms.append(shape(data))
    poly = unary_union(geoms).buffer(0.005)
    return prep(poly)


def build_db() -> dict:
    import osmium

    if not PBF_PATH.exists():
        raise FileNotFoundError(f"No se encontro {PBF_PATH}")
    if not PUNO_POLY_PATH.exists():
        raise FileNotFoundError(f"No se encontro {PUNO_POLY_PATH}")

    t0 = time.perf_counter()
    puno_prep = load_puno_polygon()
    from shapely.geometry import Point

    raw_pois: list[dict] = []
    way_candidates: list[tuple[int, dict, list[int]]] = []
    needed_node_ids: set[int] = set()

    print(f"[build_pois_db] Pase 1 (nodos/ways con etiquetas en bbox Puno) en {PBF_PATH.name}...", flush=True)
    for obj in osmium.FileProcessor(str(PBF_PATH)).with_filter(
        osmium.filter.EmptyTagFilter()
    ).with_filter(
        osmium.filter.EntityFilter(osmium.osm.NODE | osmium.osm.WAY)
    ):
        if obj.is_node():
            loc = obj.location
            if not loc.valid():
                continue
            lon, lat = loc.lon, loc.lat
            if not (PUNO_MIN_LON <= lon <= PUNO_MAX_LON and PUNO_MIN_LAT <= lat <= PUNO_MAX_LAT):
                continue
            if not obj.tags:
                continue
            cat_info = classify_poi(obj.tags)
            if cat_info is None:
                continue
            if not puno_prep.contains(Point(lon, lat)):
                continue
            cat, sub, imp = cat_info
            name = (obj.tags.get("name:es") or obj.tags.get("name") or "").strip()
            raw_pois.append(
                {
                    "osm_id": f"n/{obj.id}",
                    "name": name,
                    "category": cat,
                    "subcategory": sub,
                    "lat": round(lat, 6),
                    "lon": round(lon, 6),
                    "address": extract_address(obj.tags),
                    "phone": (obj.tags.get("phone") or obj.tags.get("contact:phone") or "").strip(),
                    "opening_hours": (obj.tags.get("opening_hours") or "").strip(),
                    "wikidata": (obj.tags.get("wikidata") or "").strip(),
                    "wikimedia_commons": (obj.tags.get("wikimedia_commons") or "").strip(),
                    "wikipedia": (obj.tags.get("wikipedia") or "").strip(),
                    "importance": imp,
                }
            )
        elif obj.is_way():
            if not obj.tags or len(obj.nodes) < 2:
                continue
            cat_info = classify_poi(obj.tags)
            if cat_info is None:
                continue
            refs = [n.ref for n in obj.nodes]
            cat, sub, imp = cat_info
            name = (obj.tags.get("name:es") or obj.tags.get("name") or "").strip()
            meta = {
                "osm_id": f"w/{obj.id}",
                "name": name,
                "category": cat,
                "subcategory": sub,
                "address": extract_address(obj.tags),
                "phone": (obj.tags.get("phone") or obj.tags.get("contact:phone") or "").strip(),
                "opening_hours": (obj.tags.get("opening_hours") or "").strip(),
                "wikidata": (obj.tags.get("wikidata") or "").strip(),
                "wikimedia_commons": (obj.tags.get("wikimedia_commons") or "").strip(),
                "wikipedia": (obj.tags.get("wikipedia") or "").strip(),
                "importance": imp,
            }
            way_candidates.append((obj.id, meta, refs))
            needed_node_ids.update(refs)

    print(
        f"[build_pois_db] Pase 2: resolviendo centroides de {len(way_candidates)} ways ({len(needed_node_ids)} nodos)...",
        flush=True,
    )
    node_coords: dict[int, tuple[float, float]] = {}
    if needed_node_ids:
        for obj in osmium.FileProcessor(str(PBF_PATH)).with_filter(
            osmium.filter.EntityFilter(osmium.osm.NODE)
        ).with_filter(osmium.filter.IdFilter(needed_node_ids)):
            loc = obj.location
            if loc.valid():
                lon, lat = loc.lon, loc.lat
                if PUNO_MIN_LON <= lon <= PUNO_MAX_LON and PUNO_MIN_LAT <= lat <= PUNO_MAX_LAT:
                    node_coords[obj.id] = (lat, lon)

    way_kept = 0
    for _, meta, refs in way_candidates:
        pts = [node_coords[r] for r in refs if r in node_coords]
        if not pts:
            continue
        # Excluir duplicado de nodo cierre en poligonos cerrados para centroide mas preciso
        if len(pts) > 3 and refs[0] == refs[-1]:
            pts = pts[:-1]
        lat = sum(p[0] for p in pts) / len(pts)
        lon = sum(p[1] for p in pts) / len(pts)
        if not puno_prep.contains(Point(lon, lat)):
            continue
        meta["lat"] = round(lat, 6)
        meta["lon"] = round(lon, 6)
        raw_pois.append(meta)
        way_kept += 1

    # Deduplicar entradas identicas (mismo nombre normalizado + categoria dentro de ~60 m)
    dedup: list[dict] = []
    seen: dict[tuple[str, str], list[tuple[float, float, int]]] = {}
    raw_pois.sort(key=lambda r: (-r["importance"], -len(r["wikidata"]), r["name"]))
    for poi in raw_pois:
        key = (poi["name"].lower(), poi["category"])
        coords = seen.setdefault(key, [])
        dup = False
        for olat, olon, _ in coords:
            if abs(olat - poi["lat"]) < 0.0007 and abs(olon - poi["lon"]) < 0.0007:
                dup = True
                break
        if not dup:
            coords.append((poi["lat"], poi["lon"], len(dedup)))
            dedup.append(poi)

    OUT_DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp_db = OUT_DB_PATH.with_suffix(".db.part")
    tmp_db.unlink(missing_ok=True)

    conn = sqlite3.connect(str(tmp_db))
    cur = conn.cursor()
    cur.executescript(
        """
        PRAGMA journal_mode=DELETE;
        PRAGMA synchronous=OFF;
        CREATE TABLE pois (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            osm_id TEXT NOT NULL,
            name TEXT NOT NULL,
            category TEXT NOT NULL,
            subcategory TEXT NOT NULL DEFAULT '',
            lat REAL NOT NULL,
            lon REAL NOT NULL,
            address TEXT NOT NULL DEFAULT '',
            phone TEXT NOT NULL DEFAULT '',
            opening_hours TEXT NOT NULL DEFAULT '',
            wikidata TEXT NOT NULL DEFAULT '',
            wikimedia_commons TEXT NOT NULL DEFAULT '',
            wikipedia TEXT NOT NULL DEFAULT '',
            importance INTEGER NOT NULL DEFAULT 1
        );
        CREATE VIRTUAL TABLE pois_fts USING fts5(
            name,
            category,
            subcategory,
            address,
            content='pois',
            content_rowid='id',
            tokenize='unicode61 remove_diacritics 2'
        );
        """
    )

    cur.executemany(
        """
        INSERT INTO pois (
            osm_id, name, category, subcategory, lat, lon,
            address, phone, opening_hours, wikidata, wikimedia_commons, wikipedia, importance
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        [
            (
                p["osm_id"],
                p["name"],
                p["category"],
                p["subcategory"],
                p["lat"],
                p["lon"],
                p["address"],
                p["phone"],
                p["opening_hours"],
                p["wikidata"],
                p["wikimedia_commons"],
                p["wikipedia"],
                p["importance"],
            )
            for p in dedup
        ],
    )
    cur.execute("INSERT INTO pois_fts(pois_fts) VALUES('rebuild');")
    cur.execute("CREATE INDEX idx_pois_category ON pois(category, importance DESC);")
    cur.execute("CREATE INDEX idx_pois_lat_lon ON pois(lat, lon);")
    cur.execute("CREATE INDEX idx_pois_importance ON pois(importance DESC);")
    conn.commit()
    cur.execute("VACUUM;")
    conn.close()

    tmp_db.replace(OUT_DB_PATH)
    size_kb = OUT_DB_PATH.stat().st_size / 1024.0
    elapsed = time.perf_counter() - t0
    print(
        f"[build_pois_db] OK -> {OUT_DB_PATH} ({len(dedup)} POIs, {way_kept} ways, {size_kb:.1f} KB, {elapsed:.1f} s)",
        flush=True,
    )
    return {
        "total_pois": len(dedup),
        "way_pois": way_kept,
        "size_kb": round(size_kb, 1),
        "elapsed_s": round(elapsed, 2),
    }


if __name__ == "__main__":
    summary = build_db()
    print(json.dumps(summary, ensure_ascii=False))
