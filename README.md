<div align="center">
  <img src="docs/presentacion/assets/logos/logo_punomaps.png" alt="PunoMaps Logo" width="112" />
  <h1>PunoMaps — Enrutador GIS &amp; Logístico Offline</h1>
  <p>
    <strong>Motor de navegación, gestión catastral y optimización logística 100 % offline para la Región Puno (Perú)</strong><br />
    Núcleo nativo <strong>C++20</strong> sobre grafos CSR + aplicación multiplataforma <strong>Flutter</strong> (Windows &amp; Android) con <strong>MapLibre GL</strong> GPU y teselas <strong>PMTiles</strong> vía <code>dart:ffi</code>.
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

## Vista Previa

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/01_exploracion_claro.png" alt="Exploración Cartográfica Vectorial GPU" />
      <br />
      <sub><strong>Cartografía Vectorial GPU + POIs Offline</strong> — PMTiles, estilos claro/oscuro/satélite y sprites HD</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/03_ruta_desvio_bloqueo.png" alt="Desvío Dinámico ante Bloqueos Viales" />
      <br />
      <sub><strong>Bloqueos Viales en Caliente (DeltaOverlay)</strong> — Cierre por cuadra/jirón y recálculo instantáneo</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/04_modo_repartidor_sa.png" alt="Modo Repartidor Multi-Parada" />
      <br />
      <sub><strong>Modo Repartidor Multi-Parada (TSP)</strong> — Secuenciación óptima, marcadores numerados y retorno al origen</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/presentacion/assets/screenshots/05_ruta_regional.png" alt="Enrutamiento Regional Puno" />
      <br />
      <sub><strong>Cobertura Regional Puno (58,409 nodos)</strong> — Enrutamiento interprovincial y ETA por modo de transporte</sub>
    </td>
  </tr>
</table>

---

## Capacidades Principales

- **Cartografía vectorial GPU 100 % offline:** Renderizado nativo en Windows y Android con **MapLibre GL** sobre `puno_base.pmtiles` y `peru_macro.pmtiles`, estilos **Claro**, **Oscuro** y **Satélite (Esri)**, flechas direccionales `oneway` y sprites HD generados en memoria.
- **Navegación activa giro a giro con voz TTS offline:** HUD comercial de maniobras paso a paso, simulador de recorrido, brújula, cálculo de ETA unificado por modo (Auto, Moto, Bici, Pie) con pendiente DEM y marcadores numerados 100 % offline.
- **Búsqueda instantánea offline + resaltado vial:** **Filtro de Bloom + B+Tree** en C++20 para jirones y códigos catastrales (`COD_CAT`), combinado con índice local **SQLite FTS5** de POIs y resaltado geométrico directo sobre el mapa.
- **Gestión municipal y catastral en caliente (`DeltaOverlay` + `CadastrePipeline`):**
  - Bloqueo de esquinas, cuadras y jirones completos en tiempo `O(k)` con *bitsets* e índice invertido, además de trazado seguro de vías nuevas.
  - Ingesta nativa de GeoJSON mediante `simdjson` con reproyección **UTM Zona 19S (`EPSG:32719`) → WGS84 (`EPSG:4326`)**, *snapping*, *planar noding*, verificación previa **Dry-Run** y capas reversibles (`layer_id`).
- **Motor algorítmico nativo C++20 (`routing_core`):**
  - **Map-matching espacial sub-microsegundo:** Árbol **Flat STR R-Tree** con proyección exacta `{edge_id, t}` sin subdividir el grafo.
  - **Ruteo punto a punto:** **A\* Bidireccional** consistente y **Dijkstra CSR** con colas indexadas y `SearchContext` de reinicio `O(1)`.
  - **Optimización multi-parada (TSP):** Programación Dinámica exacta **Held-Karp** (`M <= 15`) y heurística **Simulated Annealing + 2-opt / Or-opt** (`M > 15`).
  - **Conectividad dirigida:** **Kosaraju SCC** para diagnóstico de componentes fuertemente conexas y validación de accesibilidad vehicular.
- **Servidor HTTP opcional (`enrutador_server`):** API REST local C++20 sin dependencias externas (`WinSock2`/POSIX + `simdjson`), habilitable con `-DENRUTADOR_BUILD_SERVER=ON`.

---

## Arquitectura del Sistema

```mermaid
flowchart TD
    DATA["Datos Offline<br/>PRV2 (DEM SRTM 30m) · GeoJSON UTM19S · PMTiles · SQLite FTS5"] --> PIPE["CadastrePipeline<br/>simdjson · Snapping · Planar Noding · Dry-Run"]
    PIPE --> CSR["GrafoVialCSR (C++20)<br/>EdgeCSR 24B · DeltaOverlay · Bitsets · StringPool"]
    CSR --> RTREE["Flat STR R-Tree<br/>Map-Matching &lt; 4 µs"]
    CSR --> SEARCH["SearchIndex<br/>Bloom Filter + B+Tree"]
    CSR --> ACCEL["IAceleradorRuteo<br/>A* Bidireccional · Dijkstra CSR · Kosaraju SCC"]
    CSR --> TSP["TspSolver<br/>Held-Karp DP (M≤15) · SA + 2-opt/Or-opt"]
    RTREE & SEARCH & ACCEL & TSP --> FFI["ffi_bridge (C ABI v1 + v2)<br/>Cero excepciones · Buffers gestionados"]
    FFI <--> ISO["Dart Worker Isolate<br/>dart:ffi asíncrono (60 FPS UI)"]
    ISO <--> APP["Flutter App (Windows + Android)<br/>MapLibre GL GPU · Modo Conductor · Modo Municipal · TTS"]
    CSR -.-> HTTP["enrutador_server (Opcional)<br/>HTTP REST C++20"]
```

### Decisiones Clave de Diseño

1. **Cero asignación dinámica por arista:** `EdgeCSR` ocupa **24 bytes contiguos**, los nombres se deduplican en `StringPool` y las consultas reutilizan buffers con contador de generación (`SearchContext`).
2. **Paradas proyectadas sin mutar el grafo:** Cada parada se proyecta como `(edge_id, fraction_t)` al estilo OSRM/Valhalla.
3. **Frontera C ABI segura y sin mocks silenciosos:** Dart reserva los buffers de salida y C++ devuelve códigos y métricas explícitas; si falla la carga nativa, la UI muestra diagnóstico explícito.
4. **Cero APIs externas de ruteo:** Todo el cálculo vial, espacial y logístico se ejecuta localmente dentro de `routing_core`.

---

## Algoritmos y Estructuras Implementadas

| Módulo / Problema | Algoritmo / Estructura | Propiedad / Complejidad | Archivo principal |
| --- | --- | --- | --- |
| Grafo vial + cierres dinámicos | **CSR** + **DeltaOverlay** + **Bitsets** | Memoria lineal `24 B/arista`, bloqueo `O(1)` / jirón `O(k)` | [`graph_csr.hpp`](native_engine/core/include/routing_core/graph_csr.hpp) |
| Map-matching geográfico | **Flat STR R-Tree** (fanout 16) | Consulta típica `< 4 µs` con proyección continua `{edge, t}` | [`spatial_rtree.hpp`](native_engine/core/include/routing_core/spatial_rtree.hpp) |
| Búsqueda offline de calles y catastro | **Bloom Filter** + **B+Tree** | Filtro `k=7` (FP `< 1%`), búsqueda por prefijo `O(log n + r)` | [`search_index.hpp`](native_engine/core/include/routing_core/search_index.hpp) |
| Camino más corto punto a punto | **A\* Bidireccional** / **Dijkstra CSR** | Reducción del **72.5 %** de nodos expandidos vs Dijkstra | [`accelerator.hpp`](native_engine/core/include/routing_core/accelerator.hpp) |
| Conectividad dirigida | **Kosaraju SCC** | Detección lineal `O(V + E)` de islas/tramos sin salida | [`graph_csr.hpp`](native_engine/core/include/routing_core/graph_csr.hpp) |
| Secuenciación multi-parada (TSP) | **Held-Karp DP** (`M <= 15`) / **SA + 2-opt / Or-opt** | Óptimo exacto `O(M² · 2^M)` para `M <= 15` | [`tsp_solver.hpp`](native_engine/core/include/routing_core/tsp_solver.hpp) |
| Ingesta catastral + reproyección | **CadastrePipeline** (`simdjson` + UTM 19S → WGS84) | *Snapping* `<= 2 m`, *planar noding*, **Dry-Run** y *rollback* | [`cadastre_pipeline.hpp`](native_engine/core/include/routing_core/cadastre_pipeline.hpp) |
| Persistencia binaria compacta | **Formato PRV2** con elevación DEM SRTM 30 m | Carga completa de `58,409` nodos en **44.4 ms** | [`prv2_io.hpp`](native_engine/core/include/routing_core/prv2_io.hpp) |

---

## Benchmarks Verificados (C++20 MSVC Release — Red Puno `58,409` nodos)

Medidos sobre la red regional de Puno ([`puno_region_v2.prv2`](flutter_app/assets/data/puno_region_v2.prv2), `11.23 MB`, `24` tiles DEM SRTM 30 m) y el mapa base vectorial ([`puno_base.pmtiles`](flutter_app/assets/data/puno_base.pmtiles), `29.17 MB`, `z0–z14`):

| Prueba | Resultado observado | Comparativa / Referencia |
| --- | --- | --- |
| **Carga PRV2 + construcción STR R-Tree** (`58,409` nodos) | **44.44 ms** | `83.1 ms` en v1.0 |
| **Ruta regional 4 paradas** (Held-Karp + A\* Bidireccional) | **25.80 ms** (`462.10 km`) | `161.03 ms` en v1.0; `621.54 km` con TSP voraz |
| **Map-matching STR R-Tree** | **3.86 µs/query** | Reemplaza escaneo lineal cuadrático |
| **Dijkstra CSR Min-Heap vs Lineal** (`V = 3,000`) | **648.3 µs** | `6,084.6 µs` lineal (**9.39x** más rápido) |
| **Bloom + B+Tree** (`26,255` entradas, `h = 4`, FP `0.7 %`) | **12.97 µs** | `98.59 µs` escaneo lineal (**7.60x** más rápido) |
| **A\* Bidireccional vs Dijkstra CSR** (`10` pares Puno) | **1,170.6 µs** (`7,994` nodos) | `2,126.3 µs` (`29,078` nodos) — **72.5 %** menos nodos |
| **TSP Held-Karp exacto (`N = 12` / `N = 15`)** | **0.85 ms** / **10.65 ms** | Ahorro de distancia **7.95 %** / **7.12 %** vs voraz |
| **TSP SA + 2-opt / Or-opt (`N = 20` / `N = 30`)** | **0.68 ms** / **0.97 ms** | Ahorro de distancia **4.69 %** / **9.61 %** vs voraz |
| **Escala Nacional (`3,000,000` nodos, `11,993,000` aristas)** | Construcción **288.7 ms**, RAM CSR **326.0 MB** (`113.9 B/nodo`) | A\* Bidireccional extremo a extremo en **1,015.9 ms** (`--scale-peru`) |

---

## Estructura del Monorepo

```text
.
├── native_engine/                # Motor algorítmico C++20 y librería compartida FFI
│   ├── CMakeLists.txt            # Targets: routing_core, enrutador_puno, main_cli, benchmark, unit_tests, enrutador_server
│   ├── core/include/routing_core/# Headers CSR, STR R-Tree, PRV2, CadastrePipeline, SearchIndex, A*, TSP
│   ├── core/src/                 # Implementación C++20
│   ├── include/                  # Fachada (enrutador.hpp) y C ABI (ffi_bridge.h)
│   ├── adapters/ffi/             # Puente C ABI v1 + v2 sin excepciones hacia Dart
│   ├── server/http_server.cpp    # Servidor REST HTTP opcional
│   ├── tests/                    # unit_tests.cpp y benchmark.cpp (--scale-peru)
│   └── third_party/simdjson/     # Amalgamación oficial simdjson
├── flutter_app/                  # Aplicación Flutter (Windows Desktop + Android)
│   ├── assets/data/              # puno_region_v2.prv2, puno_base.pmtiles, peru_macro.pmtiles, puno_pois.db
│   ├── assets/styles/            # Estilos MapLibre claro, oscuro y satélite
│   ├── lib/core/engine/          # Bindings dart:ffi, Worker Isolate persistente y cliente tipado
│   ├── lib/features/             # Navegación activa + TTS, POIs SQLite FTS5, búsqueda y controladores
│   ├── lib/map/                  # Adaptador MapLibre GL, estilos, sprites HD offline y capas GPU
│   ├── lib/ui/                   # Pantallas y paneles Conductor, Municipal, Buscador y Demostración
│   └── test/                     # Suite de pruebas Flutter/Dart integrada con FFI nativo (65/65 PASS)
├── tools/                        # Pipelines Python para cartografía offline (SRTM, PRV2, PMTiles, OSM)
├── docs/presentacion/            # Presentación HTML/GSAP offline con capturas reales y PDF
├── assets/data/                  # Subgrafos de prueba y muestras GeoJSON/UTM19S
├── ESTRUCTURA_PROYECTO.md        # Inventario completo de módulos y archivos
└── proyecto_especificacion.md    # Especificación técnica (SSOT v2.0)
```

---

## Compilación y Verificación

### Requisitos

- **Compilador C++20** con **CMake 3.16+**: MSVC (Visual Studio 2022 en Windows) o GCC/Clang (`-std=c++20`).
- **Flutter SDK `3.50.2`** / **Dart `3.14.2`** (`sdk: ^3.13.0`).
- Para Android: **JDK 17**, **Android SDK** y **NDK `28.2.13676358`** (alineación ELF de **16 KB**).

### 1. Compilar y probar el motor C++20 (`native_engine`)

```powershell
cmake -S native_engine -B native_engine/build -DENRUTADOR_BUILD_CLI=ON -DENRUTADOR_BUILD_TESTS=ON -DENRUTADOR_BUILD_SERVER=ON
cmake --build native_engine/build --config Release

.\native_engine\build\Release\unit_tests.exe
.\native_engine\build\Release\main_cli.exe
.\native_engine\build\Release\benchmark.exe --scale-peru
```

### 2. Analizar, probar y compilar la app Flutter (`flutter_app`)

El build de Windows (`CMakeLists.txt`) y Android (`build.gradle.kts`) compila e incrusta automáticamente `native_engine` (`enrutador_puno.dll` / `libenrutador_puno.so`):

```powershell
cd flutter_app
flutter pub get
flutter analyze --no-pub --no-fatal-infos
flutter test
flutter build windows --debug
flutter build apk --release
```

---

## Documentación Relacionada

- [Inventario Detallado del Proyecto (`ESTRUCTURA_PROYECTO.md`)](ESTRUCTURA_PROYECTO.md)
- [Especificación Técnica SSOT v2.0 (`proyecto_especificacion.md`)](proyecto_especificacion.md)
- [Guía del Frontend Flutter y Bindings FFI (`flutter_app/README.md`)](flutter_app/README.md)
- [Presentación Offline de PunoMaps (`docs/presentacion/README.md`)](docs/presentacion/README.md)
- [Pipeline Cartográfico Regional OSM (`tools/regional/LEEME.md`)](tools/regional/LEEME.md)

---

## Autor y Licencia

Desarrollado por **Jordan Soncco** — Proyecto de ingeniería en *Análisis y Diseño de Algoritmos* (Ingeniería de Sistemas, Universidad Nacional del Altiplano de Puno).

Distribuido bajo licencia **MIT**. Consulta [LICENSE](LICENSE) para más detalles.
