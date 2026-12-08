# Enrutador GIS & Logístico Offline — Región Puno

Motor de enrutamiento geográfico, gestión catastral y optimización logística **100 % offline** diseñado para la **Región Puno (Perú)** con arquitectura escalable a escala nacional (~3 millones de nodos). Combina un núcleo **C++20** de alto rendimiento (`routing_core`) sobre grafos **CSR (Compressed Sparse Row)** con una aplicación multiplataforma **Flutter (Windows + Android)** sobre **MapLibre GL** y teselas vectoriales **PMTiles** vía **FFI (`dart:ffi`) en `Isolate` persistente**.

---

## Capacidades Principales

- **Cobertura cartográfica ampliada (OSM + Catastro Municipal):** Ingesta nativa de archivos GeoJSON mediante `simdjson` con autodetección y reproyección **UTM Zona 19S (`EPSG:32719`) → WGS84 (`EPSG:4326`)**, *snapping*, *planar noding* en intersecciones, reporte previo **Dry-Run** y capas reversibles (`layer_id`) sin reiniciar el grafo base.
- **Cierres viales y ediciones en caliente (`DeltaOverlay`):** Bloqueo de esquinas, tramos y jirones completos en tiempo `O(k)` mediante *bitsets* e índice invertido, además de trazado manual de vías nuevas.
- **Map-matching espacial sub-microsegundo:** Árbol **Flat STR R-Tree** y proyección continua de paradas virtuales `{edge_id, t}` sin mutar la topología base del grafo.
- **Ruteo inteligente sin internet:**
  - **A\* Bidireccional consistente** (sobre heurística geográfica Haversine/distancia mínima) y **Dijkstra CSR** con colas indexadas y `SearchContext` de reinicio `O(1)`.
  - **Optimización multi-parada (TSP):** Programación Dinámica exacta **Held-Karp** (`M <= 15` paradas) y heurística **Simulated Annealing + 2-opt / Or-opt** (`M > 15`).
  - **Optimización de carga vehicular (Mochila / Knapsack):** **Mochila 0/1 (DP)** para bultos indivisibles y **Mochila Fraccional `O(N log N)`** para carga divisible.
- **Búsqueda instantánea offline:** **Filtro de Bloom** para rechazo temprano y árbol **B+Tree** en memoria para autocompletado por prefijo de jirones, POIs y códigos catastrales.
- **Cartografía vectorial GPU:** Renderizado offline en Windows y Android a partir de `puno_base.pmtiles` con estilos diurno y nocturno personalizados.

---

## Arquitectura del Sistema

```text
Datos (PRV2 c/ DEM SRTM 30 m │ GeoJSON UTM19S / WGS84)
   └─► CadastrePipeline (simdjson, snapping ≤2 m, planar noding, dangles ≤12 m)
          └─► GrafoVialCSR (EdgeCSR contiguo de 24 B + DeltaOverlay + Bitsets + StringPool)
                 ├── FlatRTree (STR, map-matching espacial)
                 ├── SearchIndex (Bloom Filter + B+Tree)
                 └── IAceleradorRuteo
                        ├── BidirectionalAStarAccelerator
                        ├── TspSolver (Held-Karp / SA + 2-opt + Or-opt)
                        └── KnapsackSolver (DP 0/1 y Fraccional)
                               └─► ffi_bridge (C ABI v1 + v2) ◄──► Isolate Dart ◄──► Flutter + MapLibre GL
```

### Decisiones Clave de Diseño

1. **Cero asignación dinámica por arista:** `EdgeCSR` ocupa **24 bytes exactos**, los nombres se deduplican en `StringPool` y las búsquedas reutilizan buffers con contador de generación (`SearchContext`).
2. **Paradas virtuales sin mutar el grafo:** Las paradas se proyectan sobre `(edge_id, fraction_t)` al estilo OSRM/Valhalla.
3. **Frontera C ABI segura y sin mocks silenciosos:** Dart reserva los buffers de salida y C++ devuelve métricas y códigos explícitos sin propagar excepciones por FFI. Si la librería nativa no carga, la aplicación muestra un diagnóstico explícito.
4. **Cero APIs externas de ruteo:** Todo el cálculo vial y logístico se ejecuta localmente dentro de `routing_core`.

---

## Algoritmos Implementados y Complejidad

| Módulo / Problema | Algoritmo / Estructura | Complejidad / Propiedad | Archivo principal |
|---|---|---|---|
| Grafo vial + actualizaciones dinámicas | **CSR** + **DeltaOverlay** + **Bitsets** | Memoria lineal `24 B/arista`, bloqueo `O(1)` / jirón `O(k)` | [`graph_csr.hpp`](native_engine/core/include/routing_core/graph_csr.hpp) |
| Map-matching geográfico | **Flat STR R-Tree** | Consulta típica en microsegundos (`< 5 us`) | [`spatial_rtree.hpp`](native_engine/core/include/routing_core/spatial_rtree.hpp) |
| Búsqueda de jirones, POIs y catastro | **Bloom Filter** + **B+Tree** | Filtro `k=7`, FP `< 1%`, búsqueda por prefijo `O(log n + r)` | [`search_index.hpp`](native_engine/core/include/routing_core/search_index.hpp) |
| Camino más corto punto a punto | **A\* Bidireccional** / **Dijkstra CSR** | Reducción del **72.5 %** de nodos expandidos vs Dijkstra | [`astar_bidirectional.hpp`](native_engine/core/include/routing_core/astar_bidirectional.hpp) |
| Secuenciación multi-parada (TSP) | **Held-Karp (DP)** (`M <= 15`) / **SA + 2-opt / Or-opt** (`M > 15`) | Óptimo exacto `O(M^2 · 2^M)` para `M <= 15` | [`tsp_solver.hpp`](native_engine/core/include/routing_core/tsp_solver.hpp) |
| Selección óptima de carga (Mochila) | **Knapsack 0/1 DP** y **Fraccional** | DP para ítems discretos y Greedy `O(N log N)` fraccional | [`knapsack_solver.hpp`](native_engine/core/include/routing_core/knapsack_solver.hpp) |

---

## Benchmarks Verificados (Motor C++20 MSVC Release — Red Puno `58,409` nodos)

Métricas medidas sobre la red regional de Puno (`flutter_app/assets/data/puno_region_v2.prv2`, `11.23 MB`, `24` tiles DEM SRTM 30 m) y el mapa base vectorial (`puno_base.pmtiles`, `29.17 MB`, `z0–z14`):

| Prueba | Resultado observado | Referencia / Comparativa |
|---|---|---|
| **Carga PRV2 + construcción STR R-Tree** (`58,409` nodos) | **44.44 ms** | `83.1 ms` en arquitectura v1.0 |
| **Ruta regional 4 paradas** (Held-Karp + A\* Bidireccional) | **25.80 ms** (`462.10 km`) | `161.03 ms` en v1.0; `621.54 km` con TSP voraz |
| **Map-matching STR R-Tree** (`benchmark` / `unit_tests`) | **3.86 us/query** (`931/1000` hits) / **3.049 us** | Escaneo lineal cuadrático reemplazado |
| **Dijkstra CSR Min-Heap vs Lineal** (`V = 3,000`) | **648.3 us** | `6,084.6 us` lineal (**9.39x** más rápido) |
| **Bloom + B+Tree** (`26,255` entradas, `h=4`, FP `0.7 %`) | **12.97 us** | `98.59 us` escaneo lineal (**7.60x** más rápido) |
| **A\* Bidireccional vs Dijkstra CSR** (`10` pares Puno) | **1,170.6 us** (`7,994` nodos) | `2,126.3 us` (`29,078` nodos) — **72.5 %** menos nodos |
| **TSP Held-Karp exacto (`N = 12` / `N = 15`)** | **0.85 ms** (`627.24 km`) / **10.65 ms** (`636.57 km`) | Ahorro de distancia de **7.95 %** / **7.12 %** vs voraz |
| **TSP SA + 2-opt / Or-opt (`N = 20` / `N = 30`)** | **0.68 ms** (`863.36 km`) / **0.97 ms** (`1008.01 km`) | Ahorro de distancia de **4.69 %** / **9.61 %** vs voraz |
| **Mochila Vehicular (`N = 50`, `W = 500 kg`)** | **127.5 us** (`0/1 DP`, val `4097.0`) / **4.0 us** (`Fracc.`, val `4107.5`) | Empaque óptimo exacto local |

---

## Estructura del Monorepo

```text
.
├── assets/data/                  # Subgrafos de prueba y muestras GeoJSON/UTM19S
├── native_engine/                # Núcleo C++20 y librería compartida FFI
│   ├── CMakeLists.txt            # Targets: routing_core, enrutador_puno, main_cli, benchmark, unit_tests
│   ├── core/include/routing_core/# Headers del motor CSR, R-Tree, PRV2, simdjson, A*, TSP, Knapsack
│   ├── core/src/                 # Implementación C++20
│   ├── include/                  # Fachada compatible (enrutador.hpp) y C ABI (ffi_bridge.h)
│   ├── adapters/ffi/             # Puente C ABI v1 + v2 sin excepciones hacia Dart
│   ├── src/main_cli.cpp          # CLI de verificación sobre subgrafo de prueba
│   ├── tests/                    # unit_tests.cpp y benchmark.cpp
│   └── third_party/simdjson/     # Amalgamación oficial simdjson
├── flutter_app/                  # Aplicación Flutter (Windows Desktop + Android)
│   ├── assets/data/              # puno_region_v2.prv2 y puno_base.pmtiles offline
│   ├── assets/styles/            # Estilos MapLibre oscuro y claro
│   ├── lib/core/engine/          # Bindings dart:ffi, Worker Isolate persistente y cliente tipado
│   ├── lib/features/             # Controladores de rutas, municipalidad, búsqueda y mochila de carga
│   ├── lib/map/                  # Adaptador de viewport y capa MapLibre GL + PMTiles
│   ├── lib/ui/                   # Pantallas y paneles Conductor, Municipal, Buscador y Demostración
│   └── test/                     # Suite de pruebas Flutter/Dart integrada con FFI nativo
├── tools/                        # Scripts Python del pipeline cartográfico (SRTM, PRV2, PMTiles, red OSM)
└── proyecto_especificacion.md    # Especificación técnica (SSOT v2.0)
```

---

## Compilación y Verificación

### Requisitos Verificados

- **Compilador C++20** con **CMake 3.16+**: MSVC (Visual Studio 2022 / Build Tools en Windows) o GCC/Clang (`-std=c++20`).
- **Flutter SDK `3.50.2`** / **Dart `3.14.2`** (`sdk: ^3.13.0`).
- Para compilación Android: **JDK 17**, **Android SDK** y **NDK `28.2.13676358`** (configurado con Gradle `9.5.0`, AGP `9.3.1`, Kotlin `2.4.20` y alineación de páginas ELF de **16 KB**).

### 1. Compilar y probar el motor C++20 (`native_engine`)

```powershell
cmake -S native_engine -B native_engine/build -DENRUTADOR_BUILD_CLI=ON -DENRUTADOR_BUILD_TESTS=ON
cmake --build native_engine/build --config Release

# Ejecutar pruebas unitarias, CLI de verificación y benchmarks
.\native_engine\build\Release\unit_tests.exe
.\native_engine\build\Release\main_cli.exe
.\native_engine\build\Release\benchmark.exe
```

### 2. Analizar, probar y compilar la app Flutter (`flutter_app`)

El `CMakeLists.txt` de Windows y la configuración `build.gradle.kts` de Android compilan e incrustan automáticamente `native_engine` (`enrutador_puno.dll` / `libenrutador_puno.so`):

```powershell
cd flutter_app
flutter pub get
flutter analyze --no-pub --no-fatal-infos
flutter test
flutter build windows --debug
flutter build apk --release
```

Salida verificada de APK Android (`arm64-v8a`, `armeabi-v7a`, `x86_64`): `120.71 MB` en `flutter_app/build/app/outputs/flutter-apk/app-release.apk`.

---

## Hoja de Ruta del Proyecto

| Fase | Alcance técnico | Estado |
|---|---|---|
| **Fase 0** | Especificación SSOT v2.0 y reglas arquitectónicas | Completada |
| **Fase 1** | Núcleo C++20 `routing_core` CSR, formato **PRV2** + DEM SRTM, ingesta `simdjson` + UTM 19S, **STR R-Tree**, C ABI v2 e `Isolate` Dart | Completada |
| **Fase 2** | **MapLibre GL** + **PMTiles** GPU offline (Windows y Android), buscador **Bloom + B+Tree**, retiro de grafo duplicado en Dart | Completada |
| **Fase 3** | **A\* Bidireccional**, **TSP Held-Karp (`M <= 15`) / SA + 2-opt / Or-opt (`M > 15`)** y **Mochila de Carga (`0/1 DP` y Fraccional)** + UI integrada | Completada |
| **Fase 4** | MST (Kruskal/Prim), Bellman-Ford energético con pendientes, Knapsack de presupuesto municipal, CCH (Customizable Contraction Hierarchies) a escala Perú y servidor HTTP opcional | Pendiente |

---

## Documentación Relacionada

- [Especificación Técnica SSOT v2.0](proyecto_especificacion.md)
- [Guía del Frontend Flutter y Bindings FFI](flutter_app/README.md)
- [Pipeline regional OSM](tools/regional/LEEME.md)
