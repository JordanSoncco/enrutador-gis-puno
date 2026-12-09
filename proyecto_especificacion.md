# ESPECIFICACIÓN TÉCNICA v2.0 — ENRUTADOR GIS Y LOGÍSTICO (PUNO → PERÚ)

Este documento es la **Única Fuente de Verdad (SSOT)** del proyecto tras la reestructuración estratégica (auditoría del estado v1.0 y Plan Maestro aprobado). Reemplaza la especificación v1.0 (Dijkstra sobre `unordered_map`, `flutter_map` raster, TSP voraz).

---

## 1. OBJETIVO

Producto tipo "Google Maps actualizado" para Puno (OpenStreetMap + catastro municipal vía GeoJSON), con arquitectura que escala a todo el Perú (~3 M nodos) sin reescribir el núcleo, más un diferencial: **optimización inteligente de rutas multi-parada para repartidores**. Debe integrar de forma orgánica los algoritmos del curso (Análisis y Diseño de Algoritmos) sin degradar el rendimiento.

Capacidades clave:
1. **Vacío cartográfico:** vías, pasajes y jirones del catastro municipal que no existen en mapas comerciales.
2. **Cierres viales dinámicos:** bloqueo de esquina, cuadra o jirón completo con recálculo en milisegundos.
3. **Multi-parada sin internet:** TSP exacto/heurístico 100 % local.
4. **Ingeniería municipal:** MST (redes), Bellman-Ford (pendientes), Knapsack (presupuesto).

## 2. DECISIONES ARQUITECTÓNICAS (BLOQUEADAS)

| # | Decisión |
|---|---|
| 1 | Núcleo **C++20** modular `routing_core` (`native_engine/core/`) + fachada ligera `EnrutadorUrbano` (nombres de dominio en español, compatible con `main_cli.cpp`). |
| 2 | **Core desacoplado híbrido:** Offline-First vía `dart:ffi` en `Isolate` persistente + servidor HTTP C++ opcional (`enrutador_server`, `ENRUTADOR_BUILD_SERVER=ON`). |
| 3 | Frontend **Android + Windows Desktop**; Fase 2: paquete oficial `maplibre` + `.pmtiles` tras `MapaViewportAdapter`. |
| 4 | Ingesta catastral en C++ con **simdjson**, reproyección **UTM 19S (EPSG:32719) → EPSG:4326**, snapping/planar noding con **Dry-Run previo**; binario **PRV2** con elevación DEM 30 m. |
| 5 | Suite académica completa + `IAceleradorRuteo` listo desde Fase 1 (CCH en Fase 4). |
| 6 | Paradas virtuales **sin mutar el grafo** (proyección `{edge_id, t}` estilo OSRM/Valhalla). |
| 7 | **Cero Mock silencioso**: si falla la librería nativa se muestra diagnóstico explícito. |

## 3. ARQUITECTURA

```
Datos (PRV2 / GeoJSON UTM19S|WGS84)
   └─► CadastrePipeline (simdjson, snapping ≤2 m, noding, dangles ≤12 m)
          └─► GrafoVialCSR (CSR contiguo + DeltaOverlay + Bitsets + StringPool)
                 ├── FlatRTree (STR, map-matching)
                 ├── SearchIndex (Bloom Filter + B+Tree)
                 ├── MstSolver / BellmanFordEnergySolver / MunicipalAnalytics
                 └── IAceleradorRuteo (Dijkstra CSR → A* Bidir → CCH)
                        ├─► ffi_bridge (C ABI v2) ◄─► Isolate Dart ◄─► UI Flutter (MapLibre)
                        └─► enrutador_server (HTTP REST opcional C++20)
```

### 3.1 Estructura del monorepo
```text
native_engine/
├── CMakeLists.txt                 # C++20: routing_core(STATIC) + enrutador_puno(SHARED) + CLI/tests
├── third_party/simdjson/          # amalgamación oficial
├── core/include/routing_core/     # types, graph_csr, spatial_rtree, prv2_io, cadastre_pipeline, accelerator
├── core/src/
├── include/{enrutador.hpp, geojson_parser.hpp, ffi_bridge.h}   # fachada + ABI
├── adapters/ffi/ffi_bridge.cpp
├── src/main_cli.cpp
└── tests/{unit_tests.cpp, benchmark.cpp}
tools/pipeline/{fetch_srtm_puno.py, build_prv2.py}
flutter_app/lib/core/{engine/, storage/, grafo_vial_puno.dart, ...}
```

### 3.2 Reglas de memoria (C++)
- Cero `new`/`delete` manuales y cero grafos con `Node*`; solo `std::vector`/`std::unique_ptr`. Índices `uint32_t`.
- `EdgeCSR` de **24 bytes** exactos; nombres deduplicados en `StringPool`.
- Bloqueos con bitsets `O(1)`; bloqueo de jirón `O(k)` por índice invertido.
- Búsquedas con `SearchContext` (generation counter, reinicio `O(1)`).

### 3.3 Formato PRV2 (little-endian, alineado a 4 B)
Cabecera 64 B (`"PRV2"`, versión, flags, nNodos, nAristas, nDirEdges, nGeom, nNombres, nCodigosCat, nPoi, bbox) + secciones SoA: `lat/lon e6`, `elev_m i16`, aristas (`origen,destino,metros,tiempo_s,clase,flags,nombre,localidad,cod_cat`), geometría, `head_out` + `edges_out` (EdgeCSR) y tabla de nombres/POIs. `PRV1` sigue soportado (lectura).

## 4. REQUERIMIENTOS FUNCIONALES

### 4.1 Núcleo C++ (`native_engine`)
- RF-01 Grafo CSR dirigido con coordenadas, geometría y elevación; ids externos `idx+1` en la red base.
- RF-02 Ruta mínima con paradas proyectadas `{edge_id, t}` respetando `oneway`, modo de transporte y bloqueos; telemetría real (µs, nodos expandidos).
- RF-03 Bloqueo de calle/esquina/jirón; alta en caliente de esquinas y calles (DeltaOverlay), con capas catastrales reversibles (`layer_id`).
- RF-04 Ingesta GeoJSON: `Point`/`LineString`/`MultiLineString`, auto-detección UTM 19S, Dry-Run con reporte.
- RF-05 Map-matching por STR R-Tree (< 50 µs).
- RF-06 (Fases 2-4) A\*/CCH, Bloom+B+Tree, TSP Held-Karp (≤15) / SA+2-opt (>15), Knapsack 0/1 y fraccional, MST Kruskal/Prim, Bellman-Ford con pesos energéticos negativos.

### 4.2 Contrato C ABI
Se conservan las funciones `motor_*` v1 (`motor_crear` … `motor_fijar_modo`) y se añaden v2: `motor_map_match`, `motor_calcular_ruta_proyectada`, `motor_analizar_geojson_catastro`, `motor_incorporar_geojson_catastro`, `motor_quitar_capa_catastro`, `motor_agregar_calle_manual`, `motor_obtener_estadisticas_grafo`, `motor_buscar_prefijo`, `motor_existe_codigo_catastral_bloom`, `motor_obtener_estadisticas_busqueda`, `motor_centro_jiron`, `motor_obtener_coord_nodo`, `motor_exportar_geojson_capa`, `motor_fijar_algoritmo_ruteo` (modos 0..3), `motor_optimizar_carga_mochila`, `motor_preparar_cch`, `motor_obtener_estadisticas_cch`, `motor_calcular_mst_sector`, `motor_calcular_ruta_energetica` y `motor_optimizar_asfaltado_sector`. Dart reserva buffers con capacidad; C++ solo escribe y devuelve conteos; ninguna excepción cruza la frontera C.

### 4.3 Flutter
- Motor nativo en `Isolate` persistente con `request_id` (descarta respuestas obsoletas).
- Modo Conductor (origen + N entregas) y Modo Municipal (bloqueos, trazado de calles, catastro) conservados.
- Persistencia municipal completa (incluye calles manuales).

## 5. REGLAS DE CODIFICACIÓN
1. **Prohibidas APIs de ruteo externas** (Google Directions, Mapbox, OSRM remoto). Todo cálculo pasa por `routing_core`.
2. Identificadores de dominio en español en la fachada (`EnrutadorUrbano`, `Calle`, `Recorrido`, `calcularRutaMasCorta`, `optimizarMultiplesEntregas`, `bloquearJironCompleto`).
3. `enrutador.hpp` es fachada sobre `routing_core`; sin `using namespace std;` en headers.
4. En Windows la DLL se compila con **MSVC** (integrada en `flutter_app/windows/CMakeLists.txt`).

## 6. HOJA DE RUTA
| Fase | Contenido | Estado |
|---|---|---|
| 0 | Documentación SSOT v2.0, reglas, skills | Hecha |
| 1 | `routing_core` CSR, PRV2+DEM, simdjson/UTM19S, STR R-Tree, FFI v2, Isolate | Hecha |
| 2 | `maplibre` + `.pmtiles`, B+Tree + Bloom, retiro de `RedVialCompacta` | Hecha |
| 3 | A\* bidireccional, TSP Held-Karp / SA+2-opt, Knapsack de carga | Hecha |
| 4 | MST, Bellman-Ford, Knapsack asfaltado, CCH y escala Perú, servidor opcional | Hecha |

## 7. VERIFICACIÓN
- `main_cli`: 4/4 pruebas del subgrafo `assets/data/mapa.txt`.
- `unit_tests`: UTM19S, noding, R-Tree, bloqueos O(k), paradas proyectadas, PRV1/PRV2.
- `benchmark`: carga y ruta regional vs. línea base v1.0 (83.1 ms carga / 161.03 ms ruta 4 paradas).
- `flutter analyze --no-pub` y `flutter test` contra la DLL nativa real.
