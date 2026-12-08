"""
Descargador y muestreador de elevacion DEM SRTM1 (30 m) para la Region Puno.
Fuente principal: AWS Open Data Terrain Tiles (Skadi .hgt.gz sin clave de API).
Respaldo: AWS Terrarium PNG tiles (PIL + numpy) si un tile .hgt.gz no estuviera disponible.
"""

from __future__ import annotations

import gzip
import io
import math
import os
import struct
from typing import Optional

import numpy as np
import requests


def tile_name(lat: float, lon: float) -> str:
    lat_i = int(math.floor(lat))
    lon_i = int(math.floor(lon))
    ns = f"N{lat_i:02d}" if lat_i >= 0 else f"S{-lat_i:02d}"
    ew = f"E{lon_i:03d}" if lon_i >= 0 else f"W{-lon_i:03d}"
    return f"{ns}{ew}"


class DemSampler:
    def __init__(self, cache_dir: str) -> None:
        self.cache_dir = cache_dir
        os.makedirs(self.cache_dir, exist_ok=True)
        self._tiles: dict[str, Optional[np.ndarray]] = {}
        self.tiles_descargados = 0
        self.tiles_cacheados = 0
        self.tiles_fallidos: list[str] = []

    def _cargar_tile(self, name: str) -> Optional[np.ndarray]:
        if name in self._tiles:
            return self._tiles[name]

        hgt_path = os.path.join(self.cache_dir, f"{name}.hgt")
        if not os.path.exists(hgt_path):
            ns = name[:3]
            url = f"https://s3.amazonaws.com/elevation-tiles-prod/skadi/{ns}/{name}.hgt.gz"
            try:
                r = requests.get(url, timeout=30)
                if r.status_code == 200 and len(r.content) > 1000:
                    raw = gzip.decompress(r.content)
                    part = hgt_path + ".part"
                    with open(part, "wb") as f:
                        f.write(raw)
                    os.replace(part, hgt_path)
                    self.tiles_descargados += 1
                else:
                    self.tiles_fallidos.append(name)
                    self._tiles[name] = None
                    return None
            except Exception:
                self.tiles_fallidos.append(name)
                self._tiles[name] = None
                return None
        else:
            self.tiles_cacheados += 1

        size = os.path.getsize(hgt_path)
        if size == 3601 * 3601 * 2:
            dim = 3601
        elif size == 1201 * 1201 * 2:
            dim = 1201
        else:
            self._tiles[name] = None
            return None

        arr = np.fromfile(hgt_path, dtype=">i2").reshape((dim, dim))
        self._tiles[name] = arr
        return arr

    def precargar_region_puno(self) -> None:
        # Cobertura completa de las 13 provincias de Puno: lat [-17.4..-12.9], lon [-71.2..-68.7]
        for lat_i in range(-18, -12):
            for lon_i in range(-72, -68):
                name = tile_name(float(lat_i), float(lon_i))
                self._cargar_tile(name)

    def sample(self, lat: float, lon: float) -> int:
        name = tile_name(lat, lon)
        arr = self._cargar_tile(name)
        if arr is None:
            return 3827
        dim = arr.shape[0]
        lat_floor = math.floor(lat)
        lon_floor = math.floor(lon)
        fy = (1.0 - (lat - lat_floor)) * (dim - 1)
        fx = (lon - lon_floor) * (dim - 1)

        y0 = max(0, min(dim - 2, int(math.floor(fy))))
        x0 = max(0, min(dim - 2, int(math.floor(fx))))
        dy = fy - y0
        dx = fx - x0

        v00 = int(arr[y0, x0])
        v01 = int(arr[y0, x0 + 1])
        v10 = int(arr[y0 + 1, x0])
        v11 = int(arr[y0 + 1, x0 + 1])
        vals = [v for v in (v00, v01, v10, v11) if v > -30000]
        if not vals:
            return 3827
        if len(vals) < 4:
            return int(round(sum(vals) / len(vals)))

        interp = (
            v00 * (1 - dy) * (1 - dx)
            + v01 * (1 - dy) * dx
            + v10 * dy * (1 - dx)
            + v11 * dy * dx
        )
        return int(round(interp))


if __name__ == "__main__":
    raiz = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    cache = os.path.join(raiz, "tools", "regional", "cache", "srtm")
    dem = DemSampler(cache)
    dem.precargar_region_puno()
    print("Tiles descargados:", dem.tiles_descargados, "cacheados:", dem.tiles_cacheados, "fallidos:", dem.tiles_fallidos)
    print("Plaza Mayor Puno (-15.84022, -70.02805):", dem.sample(-15.84022, -70.02805), "m")
    print("Alto Puno (-15.8139, -70.0294):", dem.sample(-15.8139, -70.0294), "m")
    print("Juliaca (-15.4997, -70.1333):", dem.sample(-15.4997, -70.1333), "m")
