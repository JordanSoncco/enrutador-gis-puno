"""Pipeline offline de teselas vectoriales `.pmtiles` (Protomaps v4) para la Región Puno.

Uso:
  python tools/pipeline/build_pmtiles.py
  python tools/pipeline/build_pmtiles.py --cadastre-geojson archivo.geojson --output catastro.pmtiles
"""

from __future__ import annotations

import argparse
import json
import pathlib
import shutil
import subprocess
import sys
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
CACHE_DIR = ROOT / "tools" / "regional" / "cache"
DEFAULT_OUT = ROOT / "flutter_app" / "assets" / "data" / "puno_base.pmtiles"
REPORT_OUT = ROOT / "tools" / "pipeline" / "reporte_pmtiles.json"
PMTILES_EXE = CACHE_DIR / "pmtiles.exe"

# BBox Región Puno + margen (~ Desaguadero/Tacna a Carabaya/Sandia/Bolivia)
PUNO_BBOX = "-71.25,-17.45,-68.65,-12.85"
MAX_BUNDLE_BYTES = 35 * 1024 * 1024  # 35 MB umbral recomendado para bundle móvil


def ensure_pmtiles_cli() -> pathlib.Path:
    exe_in_path = shutil.which("pmtiles")
    if exe_in_path:
        return pathlib.Path(exe_in_path)
    if PMTILES_EXE.exists() and PMTILES_EXE.stat().st_size > 100_000:
        return PMTILES_EXE

    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(
        "https://api.github.com/repos/protomaps/go-pmtiles/releases/latest",
        headers={"User-Agent": "enrutador-puno-pipeline/1.0"},
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        release = json.loads(resp.read().decode("utf-8"))

    win_url = None
    for asset in release.get("assets", []):
        name = asset.get("name", "")
        if "Windows_x86_64.zip" in name:
            win_url = asset.get("browser_download_url")
            break
    if not win_url:
        raise RuntimeError("No se encontró el binario Windows_x86_64 de go-pmtiles.")

    zip_path = CACHE_DIR / "go-pmtiles.zip"
    print(f"Descargando go-pmtiles CLI: {win_url}")
    urllib.request.urlretrieve(win_url, zip_path)
    with zipfile.ZipFile(zip_path, "r") as zf:
        for member in zf.namelist():
            if member.endswith("pmtiles.exe"):
                with zf.open(member) as src, open(PMTILES_EXE, "wb") as dst:
                    shutil.copyfileobj(src, dst)
                break
    zip_path.unlink(missing_ok=True)
    if not PMTILES_EXE.exists():
        raise RuntimeError("No se pudo extraer pmtiles.exe desde go-pmtiles.zip.")
    return PMTILES_EXE


def get_latest_protomaps_key() -> str:
    req = urllib.request.Request(
        "https://build-metadata.protomaps.dev/builds.json",
        headers={"User-Agent": "enrutador-puno-pipeline/1.0"},
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        builds = json.loads(resp.read().decode("utf-8"))
    if not builds:
        raise RuntimeError("Lista de builds Protomaps vacía.")
    return builds[-1]["key"]


def verify_pmtiles(cli: pathlib.Path, path: pathlib.Path) -> str:
    if not path.exists() or path.stat().st_size < 1024:
        raise RuntimeError(f"Archivo .pmtiles inválido o demasiado pequeño: {path}")
    with open(path, "rb") as f:
        magic = f.read(7)
    if magic != b"PMTiles":
        raise RuntimeError(f"Magic header inválido en {path}: {magic!r}")
    res = subprocess.run([str(cli), "show", str(path)], capture_output=True, text=True, check=True)
    return res.stdout


def extract_puno_base(out_path: pathlib.Path, maxzoom: int = 14) -> dict:
    cli = ensure_pmtiles_cli()
    key = get_latest_protomaps_key()
    source_url = f"https://build.protomaps.com/{key}"
    out_path.parent.mkdir(parents=True, exist_ok=True)

    chosen_zoom = maxzoom
    tmp_path = out_path.with_suffix(".pmtiles.part")
    for z in ([maxzoom, 13] if maxzoom >= 14 else [maxzoom]):
        tmp_path.unlink(missing_ok=True)
        cmd = [
            str(cli),
            "extract",
            source_url,
            str(tmp_path),
            f"--bbox={PUNO_BBOX}",
            f"--maxzoom={z}",
        ]
        print(f"Extrayendo {source_url} bbox={PUNO_BBOX} maxzoom={z}...")
        subprocess.run(cmd, check=True)
        size = tmp_path.stat().st_size
        chosen_zoom = z
        if size <= MAX_BUNDLE_BYTES or z == 13:
            break
        print(f"Archivo z{z} pesa {size / (1024*1024):.2f} MB (> 35 MB); reintentando con maxzoom=13...")

    tmp_path.replace(out_path)
    show_out = verify_pmtiles(cli, out_path)
    size = out_path.stat().st_size
    report = {
        "source_build": key,
        "source_url": source_url,
        "bbox": PUNO_BBOX,
        "maxzoom": chosen_zoom,
        "output": str(out_path.relative_to(ROOT)).replace("\\", "/"),
        "size_bytes": size,
        "size_mb": round(size / (1024 * 1024), 2),
        "pmtiles_show": show_out.splitlines()[:25],
    }
    REPORT_OUT.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"OK -> {out_path} ({report['size_mb']} MB, z{chosen_zoom})")
    return report


def convert_large_cadastre(geojson_path: pathlib.Path, out_path: pathlib.Path) -> None:
    size_mb = geojson_path.stat().st_size / (1024 * 1024)
    print(f"Catastro GeoJSON: {geojson_path} ({size_mb:.2f} MB)")
    if size_mb <= 2.0:
        print("Tamano <= 2 MB: MapLibre GeoJsonSource directo es optimo; no requiere pre-tiling.")
        return

    print("Aviso: catastro > 2 MB. Se recomienda convertir a .pmtiles con tippecanoe.")
    tippecanoe = shutil.which("tippecanoe")
    if tippecanoe:
        cmd = [
            tippecanoe,
            "-o",
            str(out_path),
            "--force",
            "--no-feature-limit",
            "--no-tile-size-limit",
            "-Z8",
            "-z16",
            "-l",
            "catastro_municipal",
            str(geojson_path),
        ]
        subprocess.run(cmd, check=True)
        print(f"Generado: {out_path}")
        return

    wsl = shutil.which("wsl")
    if wsl:
        check_wsl = subprocess.run([wsl, "which", "tippecanoe"], capture_output=True, text=True)
        if check_wsl.returncode == 0:
            wsl_in = subprocess.run([wsl, "wslpath", str(geojson_path.resolve())], capture_output=True, text=True, check=True).stdout.strip()
            wsl_out = subprocess.run([wsl, "wslpath", str(out_path.resolve())], capture_output=True, text=True, check=True).stdout.strip()
            subprocess.run([wsl, "tippecanoe", "-o", wsl_out, "--force", "-Z8", "-z16", "-l", "catastro_municipal", wsl_in], check=True)
            print(f"Generado via WSL tippecanoe: {out_path}")
            return

    docker = shutil.which("docker")
    if docker:
        parent = str(geojson_path.resolve().parent)
        in_name = geojson_path.name
        out_name = out_path.name
        print(
            "tippecanoe no esta instalado localmente. Ejecuta con Docker cuando el daemon este activo:\n"
            f'  docker run --rm -v "{parent}:/data" felt/tippecanoe tippecanoe -o /data/{out_name} --force -Z8 -z16 -l catastro_municipal /data/{in_name}'
        )
        return

    print("Instala tippecanoe (WSL/Linux/Docker) para compilar catastros > 2 MB a .pmtiles.")


def main() -> int:
    parser = argparse.ArgumentParser(description="Genera o valida PMTiles offline para Enrutador Puno.")
    parser.add_argument("--output", type=pathlib.Path, default=DEFAULT_OUT)
    parser.add_argument("--maxzoom", type=int, default=14)
    parser.add_argument("--cadastre-geojson", type=pathlib.Path, default=None)
    args = parser.parse_args()

    if args.cadastre_geojson is not None:
        convert_large_cadastre(args.cadastre_geojson, args.output)
        return 0

    extract_puno_base(args.output, maxzoom=args.maxzoom)
    return 0


if __name__ == "__main__":
    sys.exit(main())
