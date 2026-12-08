# Pipeline de Datos Regionales — Región Puno (`PRV1`)

Este directorio contiene el generador determinista del paquete binario compacto de la red vial de las 13 provincias de la Región Puno (`puno_region_v1.bin`).

## Requisitos

```bash
pip install -r tools/regional/requirements.txt
```

## Generación del binario regional (`puno_region_v1.bin`)

```bash
python tools/regional/construir_red_region.py
```

- Descarga `peru-latest.osm.pbf` de Geofabrik en `tools/regional/cache/`.
- Extrae el polígono oficial `ISO3166-2=PE-PUN` con margen de 2 km.
- Filtra vías vehiculares y peatonales urbanas (excluyendo trochas rurales `track`/`path`), contrae nodos de grado 2 preservando la geometría simplificada (Douglas-Peucker 2 m) y calcula longitudes con la **Fórmula de Haversine** (`R = 6,371,000 m`).
- Genera `flutter_app/assets/data/puno_region_v1.bin` (~7.2 MB, 58,409 intersecciones y 83,035 tramos viales) y `tools/regional/reporte_red.json`.

## Generación del fixture de pruebas

```bash
python tools/regional/construir_red_region.py --fixture flutter_app/test/fixtures/mini_region.bin
```
