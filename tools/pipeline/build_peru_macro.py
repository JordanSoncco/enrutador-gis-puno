"""Pipeline offline de cobertura nacional del Peru:
1. Extrae `peru_macro.pmtiles` (z0..z7, ~3-5 MB) usando go-pmtiles.
2. Extrae los limites de los 25 departamentos del Peru y sus etiquetas desde `peru-latest.osm.pbf` -> `peru_departamentos.geojson`.
3. Copia el poligono real `puno_region.geojson` a `flutter_app/assets/data/puno_region.geojson`.
4. Genera el icono vectorial PNG de marca `flutter_app/assets/branding/logo_punomaps.png`.
"""

from __future__ import annotations

import json
import math
import pathlib
import shutil
import struct
import subprocess
import sys
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
CACHE_DIR = ROOT / "tools" / "regional" / "cache"
PBF_PATH = CACHE_DIR / "peru-latest.osm.pbf"
PMTILES_EXE = CACHE_DIR / "pmtiles.exe"
ASSETS_DATA = ROOT / "flutter_app" / "assets" / "data"
ASSETS_BRANDING = ROOT / "flutter_app" / "assets" / "branding"
ASSETS_ICONS = ROOT / "flutter_app" / "assets" / "icons"

PERU_BBOX = "-82.5,-19.0,-67.5,0.8"
MAX_MACRO_BYTES = 6 * 1024 * 1024

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from build_pmtiles import ensure_pmtiles_cli, get_latest_protomaps_key, verify_pmtiles


def extract_peru_macro(out_path: pathlib.Path) -> dict:
    if out_path.exists() and out_path.stat().st_size > 100_000 and out_path.stat().st_size <= MAX_MACRO_BYTES:
        print(f"[peru_macro] Reutilizando existente: {out_path} ({out_path.stat().st_size / (1024*1024):.2f} MB)")
        return {"output": str(out_path), "size_bytes": out_path.stat().st_size, "reused": True}

    cli = ensure_pmtiles_cli()
    try:
        key = get_latest_protomaps_key()
    except Exception:
        key = "20261208.pmtiles"
    source_url = f"https://build.protomaps.com/{key}"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = out_path.with_suffix(".pmtiles.part")

    chosen_zoom = 7
    for z in (7, 6, 5):
        tmp_path.unlink(missing_ok=True)
        cmd = [
            str(cli),
            "extract",
            source_url,
            str(tmp_path),
            f"--bbox={PERU_BBOX}",
            f"--maxzoom={z}",
        ]
        print(f"[peru_macro] Extrayendo {source_url} bbox={PERU_BBOX} maxzoom={z}...")
        subprocess.run(cmd, check=True)
        size = tmp_path.stat().st_size
        chosen_zoom = z
        if size <= MAX_MACRO_BYTES or z == 5:
            break
        print(f"[peru_macro] z{z} pesa {size / (1024*1024):.2f} MB (> 6 MB), bajando a maxzoom={z-1}...")

    tmp_path.replace(out_path)
    verify_pmtiles(cli, out_path)
    size = out_path.stat().st_size
    print(f"[peru_macro] OK -> {out_path} ({size / (1024*1024):.2f} MB, z{chosen_zoom})")
    return {"output": str(out_path), "size_bytes": size, "maxzoom": chosen_zoom}


def extract_peru_departments(pbf_path: pathlib.Path, out_path: pathlib.Path) -> int:
    import osmium
    import shapely
    from shapely.geometry import LineString
    from shapely.ops import polygonize, unary_union

    if not pbf_path.exists():
        raise FileNotFoundError(f"No se encontro {pbf_path}")

    print(f"[departamentos] Pase 1 (relaciones ISO3166-2 PE-*) en {pbf_path.name}...", flush=True)
    rels: list[tuple[str, str, list[int]]] = []
    needed_ways: set[int] = set()
    for obj in osmium.FileProcessor(str(pbf_path)).with_filter(osmium.filter.EntityFilter(osmium.osm.RELATION)):
        tags = obj.tags
        iso = tags.get("ISO3166-2", "")
        if not iso.startswith("PE-"):
            continue
        nombre = (tags.get("name:es") or tags.get("name") or "").strip()
        if not nombre:
            continue
        way_ids = [m.ref for m in obj.members if m.type == "w" and m.role in ("outer", "inner", "")]
        if way_ids:
            rels.append((nombre, iso, way_ids))
            needed_ways.update(way_ids)

    print(f"[departamentos] Pase 2 ({len(rels)} regiones, {len(needed_ways)} vias)...", flush=True)
    way_nodes: dict[int, list[int]] = {}
    needed_nodes: set[int] = set()
    for obj in osmium.FileProcessor(str(pbf_path)).with_filter(osmium.filter.IdFilter(needed_ways)):
        if obj.is_way():
            nids = [n.ref for n in obj.nodes]
            way_nodes[obj.id] = nids
            needed_nodes.update(nids)

    print(f"[departamentos] Pase 3 ({len(needed_nodes)} nodos de frontera)...", flush=True)
    coords: dict[int, tuple[float, float]] = {}
    for obj in osmium.FileProcessor(str(pbf_path)).with_filter(osmium.filter.IdFilter(needed_nodes)):
        if obj.is_node() and obj.location.valid():
            coords[obj.id] = (obj.location.lon, obj.location.lat)

    por_nombre: dict[str, list] = {}
    iso_por_nombre: dict[str, str] = {}
    for nombre, iso, way_ids in rels:
        lines = []
        for wid in way_ids:
            nids = way_nodes.get(wid)
            if not nids or len(nids) < 2:
                continue
            pts = [coords[nid] for nid in nids if nid in coords]
            if len(pts) >= 2:
                lines.append(LineString(pts))
        if not lines:
            continue
        polys = list(polygonize(lines))
        if polys:
            por_nombre.setdefault(nombre, []).extend(polys)
            iso_por_nombre[nombre] = iso

    features = []
    for nombre in sorted(por_nombre.keys()):
        geom = unary_union(por_nombre[nombre])
        simpl = geom.simplify(0.015, preserve_topology=True)
        if simpl.is_empty:
            continue
        iso = iso_por_nombre.get(nombre, "")
        features.append({
            "type": "Feature",
            "properties": {
                "kind": "dept_poly",
                "name": nombre,
                "iso": iso,
            },
            "geometry": json.loads(shapely.to_geojson(simpl)),
        })
        pt = simpl.representative_point()
        label_txt = nombre.replace("Región ", "").replace("Departamento de ", "")
        features.append({
            "type": "Feature",
            "properties": {
                "kind": "dept_label",
                "name": label_txt.upper(),
                "iso": iso,
            },
            "geometry": {
                "type": "Point",
                "coordinates": [round(pt.x, 4), round(pt.y, 4)],
            },
        })

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(
        json.dumps({"type": "FeatureCollection", "features": features}, ensure_ascii=False),
        encoding="utf-8",
    )
    print(f"[departamentos] OK -> {out_path} ({len(por_nombre)} entidades, {out_path.stat().st_size / 1024:.1f} KB)")
    return len(por_nombre)


def copy_puno_polygon(src: pathlib.Path, dst: pathlib.Path) -> None:
    if not src.exists():
        raise FileNotFoundError(f"No se encontro {src}")
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)
    print(f"[puno_poly] Copiado -> {dst} ({dst.stat().st_size / 1024:.1f} KB)")


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    chunk = chunk_type + data
    return struct.pack(">I", len(data)) + chunk + struct.pack(">I", zlib.crc32(chunk) & 0xFFFFFFFF)


def write_png_rgba(path: pathlib.Path, size: int, pixel_fn) -> None:
    raw = bytearray()
    for y in range(size):
        raw.append(0)
        for x in range(size):
            r, g, b, a = pixel_fn(x, y, size)
            raw.extend((r, g, b, a))
    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    png = b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", ihdr) + _png_chunk(b"IDAT", idat) + _png_chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def generate_branding_assets() -> None:
    def logo_pixel(x: int, y: int, s: int) -> tuple[int, int, int, int]:
        nx = (x + 0.5) / s * 2.0 - 1.0
        ny = (y + 0.5) / s * 2.0 - 1.0
        # Fondo cuadrado redondeado azul-esmeralda PunoMaps
        rx = max(abs(nx) - 0.72, 0.0)
        ry = max(abs(ny) - 0.72, 0.0)
        dist_rr = math.hypot(rx, ry) - 0.22
        if dist_rr > 0.02:
            return (0, 0, 0, 0)
        # Gradiente base profundo (#0B4F3A -> #1D4ED8)
        t = (nx + ny + 2.0) * 0.25
        br = int(11 + t * 18)
        bg = int(79 + t * 50)
        bb = int(58 + t * 155)
        # Pin / flecha de navegacion blanca en el centro
        px, py = nx, ny + 0.05
        d_circ = math.hypot(px, py + 0.14)
        in_pin = d_circ <= 0.36 or (py >= -0.05 and py <= 0.54 and abs(px) <= (0.54 - py) * 0.62)
        in_hole = math.hypot(px, py + 0.14) <= 0.14
        if in_pin and not in_hole:
            return (248, 250, 252, 255)
        return (br, bg, bb, 255)

    logo_path = ASSETS_BRANDING / "logo_punomaps.png"
    write_png_rgba(logo_path, 192, logo_pixel)
    ASSETS_ICONS.mkdir(parents=True, exist_ok=True)
    (ASSETS_ICONS / ".gitkeep").write_text("", encoding="utf-8")
    print(f"[branding] OK -> {logo_path} ({logo_path.stat().st_size / 1024:.1f} KB)")


def main() -> int:
    extract_peru_macro(ASSETS_DATA / "peru_macro.pmtiles")
    extract_peru_departments(PBF_PATH, ASSETS_DATA / "peru_departamentos.geojson")
    copy_puno_polygon(CACHE_DIR / "puno_region.geojson", ASSETS_DATA / "puno_region.geojson")
    generate_branding_assets()
    return 0


if __name__ == "__main__":
    sys.exit(main())
