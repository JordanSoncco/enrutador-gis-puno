<div align="center">
  <img src="docs/presentacion/assets/logos/logo_punomaps.png" alt="PunoMaps Logo" width="112" />
  <h1>PunoMaps — Offline GIS Routing &amp; Logistics Engine</h1>
  <p><strong>English</strong> | <a href="README.es.md">Español</a></p>
  <p>
    <strong>100% offline navigation, cadastral management, and logistics optimization engine for the Puno Region (Peru)</strong><br />
    Native <strong>C++20</strong> CSR graph core + cross-platform <strong>Flutter</strong> app (Windows &amp; Android) powered by GPU-accelerated <strong>MapLibre GL</strong> and <strong>PMTiles</strong> via <code>dart:ffi</code>.
  </p>

  <p>
    <a href="https://github.com/JordanSoncco/enrutador-gis-puno/actions/workflows/ci.yml">
      <img src="https://github.com/JordanSoncco/enrutador-gis-puno/actions/workflows/ci.yml/badge.svg" alt="C++20 Engine CI" />
    </a>
    <img src="https://img.shields.io/badge/C%2B%2B-20-00599C?logo=cplusplus&logoColor=white" alt="C++20" />
    <img src="https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/MapLibre%20GL-GPU%20%2B%20PMTiles-396CB2" alt="MapLibre GL" />
    <img src="https://img.shields.io/badge/Platforms-Windows%20%7C%20Android-10B981" alt="Platforms" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-F59E0B" alt="MIT License" />
    </a>
  </p>
</div>

---

## Preview

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/01_exploracion_claro.png" alt="GPU Vector Cartography Exploration" />
      <br />
      <sub><strong>GPU Vector Cartography + Offline POIs</strong> — PMTiles, light/dark/satellite styles, and HD sprites</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/03_ruta_desvio_bloqueo.png" alt="Dynamic Detour on Road Closures" />
      <br />
      <sub><strong>Live Road Closures (DeltaOverlay)</strong> — Per-block/street closures with instant rerouting</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/04_modo_repartidor_sa.png" alt="Multi-Stop Courier Mode" />
      <br />
      <sub><strong>Multi-Stop Courier Mode (TSP)</strong> — Optimal sequencing, numbered pins, and optional return to origin</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/05_ruta_regional.png" alt="Puno Regional Routing" />
      <br />
      <sub><strong>Puno Regional Coverage (58,409 nodes)</strong> — Interprovincial routing and ETA per travel mode</sub>
    </td>
  </tr>
</table>

---

## Key Capabilities

- **100% offline GPU vector mapping:** Native rendering on Windows and Android with **MapLibre GL** over `puno_base.pmtiles` and `peru_macro.pmtiles`, featuring **Light**, **Dark**, and **Satellite (Esri)** styles, `oneway` directional arrows, and in-memory HD sprites.
- **Active turn-by-turn navigation with offline TTS voice:** Step-by-step maneuver HUD, route simulator, compass, unified travel-mode ETA (Car, Motorcycle, Bike, Foot) factoring in DEM elevation slope, and offline numbered markers.
- **Instant offline search + street highlighting:** Double **Bloom Filter + B+Tree (order 32) + Damerau-Levenshtein OSA (DP)** in C++20 for street names and cadastral codes (`COD_CAT`), combined with a local **SQLite FTS5** POI index and direct geometric highlighting on the map.
- **Live municipal & cadastral management (`DeltaOverlay` + `CadastrePipeline`):**
  - Lock intersections, blocks, and entire streets in `O(1)` / `O(k)` time using 64-bit *bitsets* and an inverted index, plus safe insertion of new roads.
  - Native GeoJSON ingestion via `simdjson` with **UTM Zone 19S (`EPSG:32719`) → WGS84 (`EPSG:4326`)** reprojection, *snapping*, *planar noding*, **Dry-Run** pre-validation, and reversible layers (`layer_id`).
- **Native C++20 algorithmic engine (`routing_core`):**
  - **Microsecond spatial map-matching:** **Flat STR R-Tree** (fanout 16) with priority-queue *best-first* search and continuous `{edge_id, fraction_t}` projection without mutating the graph.
  - **Point-to-point routing:** **CSR Min-Heap Dijkstra** with `O(1)`-reset `SearchContext`, `oneway` compliance, and SRTM 30 m DEM slope weighting per segment ($w > 0$).
  - **Multi-stop optimization (TSP):** Open-path **Greedy TSP** baseline refined with **Simulated Annealing** (`5,000` iterations, α = 0.996, deterministic seed) and targeted **2-opt / Or-opt** / Swap local search, plus optional return-to-origin in the UI.
  - **Directed connectivity:** Linear-time `O(V + E)` **Kosaraju SCC** to prune isolated components from the base road graph.
- **Optional HTTP server (`enrutador_server`):** Dependency-free local C++20 REST API (`WinSock2`/POSIX + `simdjson`), enabled via `-DENRUTADOR_BUILD_SERVER=ON`.

---

## System Architecture

```mermaid
flowchart TD
    DATA["Offline Data<br/>PRV2 (SRTM 30m DEM) · GeoJSON UTM19S · PMTiles · SQLite FTS5"] --> PIPE["CadastrePipeline<br/>simdjson · Snapping · Planar Noding · Dry-Run"]
    PIPE --> CSR["GrafoVialCSR (C++20)<br/>EdgeCSR 24B · DeltaOverlay · Bitsets · StringPool"]
    CSR --> RTREE["Flat STR R-Tree<br/>Best-First Map-Matching (~7.1 µs)"]
    CSR --> SEARCH["SearchIndex<br/>Bloom Filter + B+Tree + OSA (DP)"]
    CSR --> ACCEL["IAceleradorRuteo<br/>CSR Min-Heap Dijkstra · Kosaraju SCC"]
    CSR --> TSP["TspSolver<br/>Greedy TSP · SA + 2-opt/Or-opt"]
    RTREE & SEARCH & ACCEL & TSP --> FFI["ffi_bridge (C ABI v1 + v2)<br/>Exception-free · Caller-managed buffers"]
    FFI <--> ISO["Dart Worker Isolate<br/>Async dart:ffi (60 FPS UI)"]
    ISO <--> APP["Flutter App (Windows + Android)<br/>MapLibre GL GPU · Driver Mode · Municipal Mode · TTS"]
    CSR -.-> HTTP["enrutador_server (Optional)<br/>C++20 HTTP REST API"]
```

### Core Design Decisions

1. **Zero per-edge heap allocation:** `EdgeCSR` occupies **24 contiguous bytes**, street names are deduplicated in a `StringPool`, and queries reuse buffers via a generation counter (`SearchContext`).
2. **Projected stops without mutating the graph:** Every stop is projected as `(edge_id, fraction_t)` following the OSRM/Valhalla model.
3. **Safe C ABI boundary without silent mocks:** Dart allocates output buffers and C++ returns explicit status codes and metrics; if native loading fails, the UI surfaces an explicit diagnostic.
4. **Zero external routing APIs:** All road routing, spatial queries, and logistics optimization run locally inside `routing_core`.

---

## Implemented Algorithms & Data Structures

| Module / Problem | Algorithm / Data Structure | Property / Complexity | Primary Header |
| --- | --- | --- | --- |
| Road graph + dynamic closures | **CSR** + **DeltaOverlay** + **Bitsets** | Linear memory `24 B/edge`, closure `O(1)` / street `O(k)` | [`graph_csr.hpp`](native_engine/core/include/routing_core/graph_csr.hpp) |
| Geographic map-matching | **Flat STR R-Tree** (fanout 16, *best-first*) | Avg query `O(log E)` (`7.10 µs`) with `{edge, t}` projection | [`spatial_rtree.hpp`](native_engine/core/include/routing_core/spatial_rtree.hpp) |
| Offline street & cadastre search | **Bloom Filter** + **B+Tree** + **Damerau-Levenshtein OSA** | Filter `k=7` (FP `0.7%`), prefix `O(log32 n + r)`, fallback `O(N_tok · L²)` | [`search_index.hpp`](native_engine/core/include/routing_core/search_index.hpp) |
| Point-to-point shortest path | **CSR Min-Heap Dijkstra** + DEM slope | `O((V + E) log V)` with `O(1)` `SearchContext` and weights `w > 0` | [`accelerator.hpp`](native_engine/core/include/routing_core/accelerator.hpp) |
| Directed connectivity | **Kosaraju SCC** | Linear `O(V + E)` extraction of main vehicular component | [`graph_csr.hpp`](native_engine/core/include/routing_core/graph_csr.hpp) |
| Multi-stop sequencing (TSP) | **Greedy TSP** + **SA + 2-opt / Or-opt / Swap** | `O(P · k³ + I · k)` (`P ≤ 40`, `I = 5,000`) open path | [`tsp_solver.hpp`](native_engine/core/include/routing_core/tsp_solver.hpp) |
| Cadastral ingestion + reprojection | **CadastrePipeline** (`simdjson` + UTM 19S → WGS84) | *Snapping* `<= 2 m`, *planar noding*, **Dry-Run**, and *rollback* | [`cadastre_pipeline.hpp`](native_engine/core/include/routing_core/cadastre_pipeline.hpp) |
| Compact binary persistence | **PRV2 Format** with SRTM 30 m DEM elevation | Full load of `58,409` nodes in **44.4 ms** | [`prv2_io.hpp`](native_engine/core/include/routing_core/prv2_io.hpp) |

---

## Verified Benchmarks (C++20 MSVC Release — Puno Network `58,409` nodes)

Measured on the Puno regional road network ([`puno_region_v2.prv2`](flutter_app/assets/data/puno_region_v2.prv2), `11.23 MB`, `24` SRTM 30 m DEM tiles) and vector basemap ([`puno_base.pmtiles`](flutter_app/assets/data/puno_base.pmtiles), `29.17 MB`, `z0–z14`):

| Benchmark | Observed Result | Comparison / Reference |
| --- | --- | --- |
| **PRV2 load + STR R-Tree build** (`58,409` nodes) | **44.4 ms** (`113.8 B/node`) | 100% local interactive startup |
| **Kosaraju SCC** (base vehicular graph) | **58,089 / 58,409 nodes** (`99.45%`) | `0 / 441` isolated points in Azángaro |
| **Flat STR R-Tree map-matching** (`1,000` queries) | **7.10 µs/query** | *Best-first* search with continuous `{edge_id, t}` projection |
| **CSR Min-Heap Dijkstra vs Linear** (`V = 3,000`) | **1,351 µs** | `13,990 µs` linear (**10.36x** faster) |
| **Offline search** (`28,799` entries, `h = 4`, `1,511` leaves) | OSA fallback **112 µs** PC (`1,312.4 µs` Android C++) | Double Bloom (`k = 7`, `0%` FN, `0.7%` FP) + B+Tree |
| **TSP SA + 2-opt / Or-opt** (`10 / 15 / 20 / 30` regional stops) | **1.36% / 6.31% / 4.69% / 9.61%** savings vs greedy | **1.59 ms** solver runtime for `30` stops |
| **Synthetic national scale** (`3,000,000` nodes) | CSR RAM **≈ 326 MB** (`113.8 B/node`) | Desktop memory verification (`--scale-peru`) |
| **Automated test suites** | **56 / 56** C++20 + **65 / 65** Flutter/Dart | `ALL PASS` across native core, FFI, and UI |

---

## Monorepo Structure

```text
.
├── native_engine/                # C++20 algorithmic engine & FFI shared library
│   ├── CMakeLists.txt            # Targets: routing_core, enrutador_puno, main_cli, benchmark, unit_tests, enrutador_server
│   ├── core/include/routing_core/# CSR, STR R-Tree, PRV2, CadastrePipeline, SearchIndex, Dijkstra, TSP headers
│   ├── core/src/                 # C++20 implementation
│   ├── include/                  # Facade (enrutador.hpp) & C ABI (ffi_bridge.h)
│   ├── adapters/ffi/             # Exception-free C ABI v1 + v2 bridge to Dart
│   ├── server/http_server.cpp    # Optional HTTP REST server
│   ├── tests/                    # unit_tests.cpp and benchmark.cpp (--scale-peru)
│   └── third_party/simdjson/     # Official simdjson amalgamation
├── flutter_app/                  # Flutter application (Windows Desktop + Android)
│   ├── assets/data/              # puno_region_v2.prv2, puno_base.pmtiles, peru_macro.pmtiles, puno_pois.db
│   ├── assets/styles/            # MapLibre light, dark, and satellite styles
│   ├── lib/core/engine/          # dart:ffi bindings, persistent Worker Isolate, and typed client
│   ├── lib/features/             # Active navigation + TTS, SQLite FTS5 POIs, search, and controllers
│   ├── lib/map/                  # MapLibre GL adapter, styles, offline HD sprites, and GPU layers
│   ├── lib/ui/                   # Driver, Municipal, Search, and Demo screens/panels
│   └── test/                     # Flutter/Dart test suite integrated with native FFI (65/65 PASS)
├── tools/                        # Python pipelines for offline cartography (SRTM, PRV2, PMTiles, OSM)
├── docs/presentacion/            # Offline HTML/GSAP presentation with real screenshots and PDF
├── assets/data/                  # Test subgraphs and GeoJSON/UTM19S samples
├── ESTRUCTURA_PROYECTO.md        # Detailed module and file inventory
└── proyecto_especificacion.md    # Technical specification (SSOT v2.0)
```

---

## Build & Verification

### Requirements

- **C++20 compiler** with **CMake 3.16+**: MSVC (Visual Studio 2022 on Windows) or GCC/Clang (`-std=c++20`).
- **Flutter SDK `3.50.2`** / **Dart `3.14.2`** (`sdk: ^3.13.0`).
- For Android: **JDK 17**, **Android SDK**, and **NDK `28.2.13676358`** (**16 KB** ELF alignment).

### 1. Build and test the C++20 engine (`native_engine`)

```powershell
cmake -S native_engine -B native_engine/build -DENRUTADOR_BUILD_CLI=ON -DENRUTADOR_BUILD_TESTS=ON -DENRUTADOR_BUILD_SERVER=ON
cmake --build native_engine/build --config Release

.\native_engine\build\Release\unit_tests.exe
.\native_engine\build\Release\main_cli.exe
.\native_engine\build\Release\benchmark.exe --scale-peru
```

### 2. Analyze, test, and build the Flutter app (`flutter_app`)

Both Windows (`CMakeLists.txt`) and Android (`build.gradle.kts`) builds automatically compile and bundle `native_engine` (`enrutador_puno.dll` / `libenrutador_puno.so`):

```powershell
cd flutter_app
flutter pub get
flutter analyze --no-pub --no-fatal-infos
flutter test
flutter build windows --debug
flutter build apk --release
```

---

## Related Documentation

- [Detailed Project Inventory (`ESTRUCTURA_PROYECTO.md`)](ESTRUCTURA_PROYECTO.md)
- [Technical Specification SSOT v2.0 (`proyecto_especificacion.md`)](proyecto_especificacion.md)
- [Flutter Frontend & FFI Bindings Guide (`flutter_app/README.md`)](flutter_app/README.md)
- [PunoMaps Offline Presentation (`docs/presentacion/README.md`)](docs/presentacion/README.md)
- [Regional OSM Cartography Pipeline (`tools/regional/LEEME.md`)](tools/regional/LEEME.md)

---

## Author & License

Developed by **Jordan Soncco** — Engineering project for *Algorithm Analysis and Design* (Systems Engineering, Universidad Nacional del Altiplano de Puno).

Distributed under the **MIT** License. See [LICENSE](LICENSE) for details.
