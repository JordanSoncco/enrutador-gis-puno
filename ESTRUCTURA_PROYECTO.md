# Estructura del Proyecto — PunoMaps

Guía completa de la organización del repositorio y la función de cada archivo en **PunoMaps** (motor de navegación y logística offline para la Región Puno: **C++20 + C ABI `dart:ffi` + Flutter + MapLibre GPU**).

---

## Arquitectura general (4 capas)

```text
PROYECTO_SEMESTRE/
├── native_engine/      # Capa 1: Motor algorítmico nativo C++20 + puente C ABI (DLL/.so)
├── flutter_app/        # Capa 2 y 3: Puente dart:ffi/Isolate + App móvil/escritorio Flutter + MapLibre GPU
├── tools/              # Capa 0: Pipelines Python para generar cartografía offline (.prv2, .pmtiles, .db)
├── assets/             # Datos fuente de red vial y catastro de ejemplo
└── docs/presentacion/  # Presentación HTML/GSAP 100% offline con capturas reales
```

---

## 1. Raíz del repositorio

| Archivo | Qué hace |
| :--- | :--- |
| `.gitignore` | Reglas de exclusión de Git (compilaciones `build/`, entornos Python, temporales y cachés locales). |
| `README.md` | Documentación principal del proyecto: descripción general, instrucciones de compilación y ejecución. |
| `proyecto_especificacion.md` | Especificación técnica y funcional original del proyecto del curso. |
| `ESTRUCTURA_PROYECTO.md` | Este documento: inventario detallado de la estructura del repositorio y función de cada archivo. |

---

## 2. `native_engine/` — Motor Algorítmico C++20

Implementa el grafo vial compacto, búsqueda espacial, enrutamiento, optimización de repartos, búsqueda offline de lugares/calles y pruebas de rendimiento.

### Configuración y terceros
| Archivo | Qué hace |
| :--- | :--- |
| `native_engine/CMakeLists.txt` | Configuración CMake (C++20) que compila `routing_core`, la librería compartida `enrutador_puno.dll/.so`, `unit_tests`, `benchmark` y `http_server`. |
| `native_engine/third_party/simdjson/simdjson.h` | Cabecera de la librería de parseo JSON de ultra alto rendimiento `simdjson` (usada para importar catastro GeoJSON). |
| `native_engine/third_party/simdjson/simdjson.cpp` | Implementación de `simdjson`. |

### Cabeceras del núcleo (`native_engine/core/include/routing_core/`)
| Archivo | Qué hace |
| :--- | :--- |
| `types.hpp` | Tipos base del motor (`NodeId`, `EdgeId`, `EdgeCSR` de 24 bytes, `ModoTransporte`, pesos con penalización de pendiente positiva, resultados de ruta). |
| `graph_csr.hpp` | Declaración de `GrafoVialCSR` (dígrafo en formato *Compressed Sparse Row*), `DeltaOverlay` para calles nuevas/cierres en `O(1)` y `Kosaraju SCC` vehicular principal. |
| `spatial_rtree.hpp` | Declaración de `FlatRTree` (STR R-Tree contiguo en memoria) para *map-matching* (proyectar un toque GPS/mapa a la calle vehicular conectada más cercana en microsegundos). |
| `search_index.hpp` | Declaración de `BloomFilter` (`k=7` hashes Kirsch-Mitzenmacher), `BPlusTree` (orden 32 con hojas enlazadas) y `SearchIndex` (con respaldo Damerau-Levenshtein PD). |
| `tsp_solver.hpp` | Declaración de los optimizadores multi-parada: **TSP Voraz** (Unidad I) y **Simulated Annealing + 2-opt** (Unidad II). |
| `accelerator.hpp` | Declaración de `EnrutadorUrbano` (fachada principal del motor) y `SearchContext` (generaciones `seen_gen_` en `O(1)` para Dijkstra Min-Heap). |
| `cadastre_pipeline.hpp` | Declaración del pipeline de ingesta de catastro municipal GeoJSON (proyección UTM 19S → WGS84, *dry-run*, validación y máscara de supresión OSM). |
| `prv2_io.hpp` | Declaración del lector/escritor del formato binario compacto `.prv2` (carga de 58,409 nodos de Puno en ~44 ms). |

### Implementaciones del núcleo (`native_engine/core/src/`)
| Archivo | Qué hace |
| :--- | :--- |
| `graph_csr.cpp` | Construcción del dígrafo CSR, bitset de bloqueos `O(1)`, superposición de calles manuales (`DeltaOverlay`) y cálculo iterativo de **Kosaraju SCC** (`58,089 / 58,409` nodos conectados). |
| `routing_engine.cpp` | Implementación de **Dijkstra con Min-Heap** (`O((V+E) log V)`), rutas alternativas, reconstrucción de geometría/instrucciones giro a giro y fachada `EnrutadorUrbano`. |
| `spatial_rtree.cpp` | Construcción bulk-loaded del **STR R-Tree** y consulta `mapMatch` priorizando aristas dentro de la componente fuertemente conexa vehicular principal. |
| `search_index.cpp` | Implementación de **Filtro de Bloom**, **Árbol B+** (26,255 entradas, altura 4), ranking regional (ciudades/POIs/jirones) y respaldo **Damerau-Levenshtein (Programación Dinámica)** para errores tipográficos. |
| `tsp_solver.cpp` | Implementación de **TSP Voraz** y **Simulated Annealing + 2-opt** (evaluación de intercambio `delta` en `O(1)` y criterio de Metropolis). |
| `cadastre_pipeline.cpp` | Parseo GeoJSON con `simdjson`, conversión de coordenadas UTM Zona 19S a lat/lon e inserción dinámica de nuevas calles al grafo. |
| `prv2_io.cpp` | Serialización y deserialización binaria rápida del grafo regional `.prv2`. |

### Adaptadores FFI, servidor y pruebas
| Archivo | Qué hace |
| :--- | :--- |
| `native_engine/include/ffi_bridge.h` | Contrato público **C ABI** (`extern "C"`) que expone el motor C++20 hacia Dart/Flutter. |
| `native_engine/adapters/ffi/ffi_bridge.cpp` | Implementación vigente del puente C ABI (enrutamiento, bloqueos, búsqueda Bloom/B+, R-Tree, TSP SA+2-opt y catastro). |
| `native_engine/src/ffi_bridge.cpp` | Implementación heredada del adaptador FFI v1 mantenida por compatibilidad. |
| `native_engine/include/enrutador.hpp` | Interfaz C++ clásica/auxiliar del enrutador para el CLI. |
| `native_engine/include/geojson_parser.hpp` | Parser auxiliar ligero de GeoJSON para herramientas CLI. |
| `native_engine/src/main_cli.cpp` | Ejecutable de línea de comandos para pruebas directas del motor sin UI. |
| `native_engine/server/http_server.cpp` | Servidor HTTP local opcional para exponer endpoints REST del motor nativo. |
| `native_engine/tests/unit_tests.cpp` | Suite de **49 aserciones unitarias C++20** (CSR, Kosaraju SCC en Azángaro, Dijkstra Min-Heap, SA+2-opt, Bloom+B+Tree, Damerau-Levenshtein PD y catastro). |
| `native_engine/tests/benchmark.cpp` | Suite de *benchmarks* empíricos (Dijkstra Min-Heap vs. Lineal, STR R-Tree, Bloom+B+Tree vs. Lineal, PD fuzzy, SA+2-opt en 30 paradas y escalabilidad a 300k–3M nodos). |

---

## 3. `flutter_app/` — Aplicación Móvil (Android) y Escritorio (Windows)

### Configuración de paquete
| Archivo | Qué hace |
| :--- | :--- |
| `flutter_app/pubspec.yaml` | Dependencias (`maplibre`, `ffi`, `sqflite`, `flutter_tts`, `geolocator`, `sensors_plus`, etc.) y registro de assets locales. |
| `flutter_app/pubspec.lock` | Versiones exactas fijadas de las dependencias Dart/Flutter. |
| `flutter_app/analysis_options.yaml` | Reglas de linter estático (`flutter_lints`). |
| `flutter_app/README.md` | Notas específicas de compilación de la app Flutter. |
| `flutter_app/.gitignore` / `flutter_app/.metadata` | Metadatos de proyecto Flutter y exclusiones locales. |

### Código Dart (`flutter_app/lib/`)

#### Entrada y núcleo (`lib/` y `lib/core/`)
| Archivo | Qué hace |
| :--- | :--- |
| `lib/main.dart` | Punto de entrada de la app (`EnrutadorPunoApp`), configura `ThemeMode` dinámico y lanza `MapaPunoScreen`. |
| `lib/core/branding/app_assets.dart` | Registro centralizado de marca (`PunoMaps`, logo `logo_punomaps.png` y rutas a assets cartográficos). |
| `lib/core/engine/routing_ffi_raw.dart` | Bindings de bajo nivel `dart:ffi` mapeando structs y funciones C de `enrutador_puno.dll` / `libenrutador_puno.so`. |
| `lib/core/engine/routing_isolate.dart` | **Worker Isolate persistente**: ejecuta todas las llamadas C++ fuera del hilo de UI para mantener 60 FPS constantes. |
| `lib/core/engine/routing_engine_client.dart` | Cliente asíncrono de alto nivel sobre `RoutingIsolate` con manejo seguro de ciclo de vida y errores. |
| `lib/core/grafo_vial_puno.dart` | Estado reactivo (`ChangeNotifier`) de la red vial, origen, entregas, bloqueos, ruta activa, **origen inicial de reparto** y **ruta más corta de regreso al origen**. |
| `lib/core/native_routing_bindings.dart` | Capa de compatibilidad y respaldo en memoria cuando se ejecutan pruebas headless sin librería nativa. |
| `lib/core/gestor_mapa_offline.dart` | Extrae y prepara en disco local los archivos `.pmtiles` y `.prv2` embebidos en el APK/EXE. |
| `lib/core/storage/municipal_persistence.dart` | Persistencia local en disco de bloqueos viales y calles nuevas trazadas durante la sesión. |
| `lib/core/servicio_ubicacion.dart` | Servicio GPS de 3 estados (inactivo, siguiendo posición, siguiendo con rumbo) usando `geolocator`. |
| `lib/core/servicio_brujula.dart` | Lectura suavizada de magnetómetro/brújula para orientar el cono de dirección. |
| `lib/core/geo_utils.dart` | Utilidades geodésicas: distancia Haversine, proyección de puntos sobre polilíneas y límites geográficos (`GeoBounds`). |
| `lib/core/texto_utils.dart` | Normalización de texto español (quita tildes/mayúsculas) para búsqueda y matching de nombres. |

#### Módulos funcionales (`lib/features/`)
| Archivo | Qué hace |
| :--- | :--- |
| `lib/features/routing/driver_controller.dart` | Controla los toques en el mapa en Modo Conductor y Modo Repartidor (fijar origen, destino único o acumular entregas). |
| `lib/features/navigation/navigation_session_controller.dart` | Controlador de navegación giro a giro (avance de maniobras, recálculo fuera de ruta > 35 m, ETA en vivo y simulador de recorrido). |
| `lib/features/navigation/voice_guidance_service.dart` | Guía por voz offline (`flutter_tts`) con normalizador fonético peruano (`Jr.` → `Jirón`, `Av.` → `Avenida`, `Psje.` → `Pasaje`, etc.). |
| `lib/features/search/search_service.dart` | Fachada de búsqueda con *debounce* que conecta el buscador con el índice C++ Bloom + Árbol B+ + PD. |
| `lib/features/pois/poi_model.dart` | Modelo `PoiPlace` y `PoiCategoria`, sprites por categoría y etiquetas visibles por subcategoría (`Hotel`, `Hostal`, `Iglesia`, `Mirador`, `Instituto`, `Universidad`, etc.). |
| `lib/features/pois/poi_repository.dart` | Repositorio offline SQLite + FTS5 sobre `puno_pois.db` con búsqueda textual, consulta por viewport y ordenamiento por proximidad geográfica. |
| `lib/features/pois/poi_image_cache_service.dart` | Caché LRU local (`poi_thumbs_v2`) y descarga bajo demanda de fotos reales desde Wikimedia/Wikipedia para lugares turísticos de las 13 provincias (con validación de nombre y coordenadas). |
| `lib/features/municipal/municipal_controller.dart` | Lógica de edición vial (bloquear cuadra/jirón/esquina, trazar nuevas calles y deshacer cambios). |
| `lib/features/diagnostics/diagnostics_widgets.dart` | Tarjetas reutilizables de métricas técnicas usadas únicamente en el panel de diagnóstico/demos. |

#### Mapa y renderizado GPU (`lib/map/`)
| Archivo | Qué hace |
| :--- | :--- |
| `lib/map/mapa_viewport_adapter.dart` | Interfaz abstracta del viewport del mapa (permite inyectar un adaptador falso en pruebas widget). |
| `lib/map/maplibre_viewport.dart` | Integración real con **MapLibre Native GPU** (`.pmtiles`, fuentes GeoJSON, capas de ruta insertadas debajo de etiquetas de calles `belowLayerId`, marcadores, POIs y flechas `oneway`). |
| `lib/map/map_style_builder.dart` | Carga y resuelve los estilos JSON (claro, oscuro, satélite), construye GeoJSON de rutas/marcadores/POIs y filtros de supresión OSM. |
| `lib/map/map_sprite_generator.dart` | Genera en tiempo de ejecución los sprites HD de íconos de POIs y flechas de sentido único (`oneway`). |

#### Modelos de datos (`lib/models/`)
| Archivo | Qué hace |
| :--- | :--- |
| `lib/models/esquina_node.dart` | Modelo de nodo/esquina en la red vial (ID, nombre, coordenada, bloqueo, indicador de POI). |
| `lib/models/calle_edge.dart` | Modelo de arista/tramo vial (origen, destino, jirón, longitud, sentido, fuente). |
| `lib/models/modo_transporte.dart` | Modos de transporte (`Auto`, `Moto`, `Bici`, `Pie`), velocidades y formateadores de distancia/duración. |
| `lib/models/ruta_resultado.dart` | Resultado estructurado de una ruta: polilínea, distancia, ETA por modo, instrucciones giro a giro, orden de entregas, inalcanzables y ruta alternativa. |

#### Interfaz de usuario (`lib/ui/`)
| Archivo | Qué hace |
| :--- | :--- |
| `lib/ui/theme/tema_organic.dart` | Paleta de colores comercial (Modo Claro por defecto y Modo Oscuro estilo Organic Maps). |
| `lib/ui/screens/mapa_puno_screen.dart` | Pantalla principal de la app: mapa GPU, controles flotantes, menú `☰`, selección precisa de POIs visibles, Modo Repartidor, navegación activa y regreso al origen. |
| `lib/ui/screens/buscador_puno_screen.dart` | Pantalla de búsqueda regional contextual por proximidad, filtros por categoría, barra de latencia (`µs`) y corrección de errores tipográficos. |
| `lib/ui/widgets/panel_conductor.dart` | Hoja inferior del conductor/repartidor (selector de vehículo, lista de paradas, botón entregar, distintivo de regreso al origen y botón `INICIO`). |
| `lib/ui/widgets/navigation_hud_overlay.dart` | HUD de navegación activa giro a giro (flecha de maniobra, distancia, siguiente calle, botón de voz, reporte rápido de cierre y `Entregada (i/N)`). |
| `lib/ui/widgets/poi_callout_card.dart` | Tarjeta flotante anclada al POI seleccionado con foto verificada (si existe), subcategoría y acciones `Cómo llegar` / `Iniciar`. |
| `lib/ui/widgets/panel_municipal.dart` | Panel de gestión vial para bloquear calles/esquinas, dibujar nuevas vías y buscar calles. |
| `lib/ui/widgets/panel_demostracion.dart` | Panel discreto de diagnóstico y escenarios de demostración para la evaluación del curso. |
| `lib/ui/widgets/boton_brujula.dart` | Botón interactivo de brújula que rota con el mapa y reorienta al Norte (`0°`) al tocarlo. |
| `lib/ui/widgets/globos_eta_ruta.dart` | Globos flotantes de tiempo estimado (ETA) sobre la ruta principal y la ruta alternativa. |

### Assets embebidos (`flutter_app/assets/`)
| Archivo | Qué hace |
| :--- | :--- |
| `assets/branding/logo_punomaps.png` | Logo oficial de PunoMaps (llama sobre red vial). |
| `assets/data/puno_region_v2.prv2` | Grafo vial binario compacto de toda la Región Puno (58,409 nodos). |
| `assets/data/puno_base.pmtiles` | Teselas vectoriales offline detalladas de la Región Puno (Protomaps v4). |
| `assets/data/peru_macro.pmtiles` | Teselas vectoriales offline macro del Perú para niveles de zoom bajos. |
| `assets/data/puno_pois.db` | Base de datos SQLite + FTS5 limpia con ~6,015 lugares de interés de toda la Región Puno. |
| `assets/data/peru_departamentos.geojson` | Contornos y etiquetas de los departamentos del Perú. |
| `assets/data/puno_region.geojson` | Polígono de límite regional de Puno. |
| `assets/data/catastro_puno.geojson` | Capa catastral de ejemplo para demostración de ingesta municipal. |
| `assets/data/red_vial_puno.geojson` / `sample_puno_mini.geojson` / `mapa.txt` | Datasets auxiliares y de pruebas unitarias. |
| `assets/styles/puno_vector_light.json` | Estilo vectorial MapLibre para **Modo Claro** (predeterminado), con filtro `Polygon` en agua y avenidas suaves. |
| `assets/styles/puno_vector_dark.json` | Estilo vectorial MapLibre para **Modo Oscuro** con paleta atenuada y filtro `Polygon` en agua. |
| `assets/styles/puno_vector_satellite.json` | Estilo híbrido **Satélite Esri** + calles y etiquetas vectoriales offline. |
| `assets/icons/.gitkeep` | Marcador de carpeta reservada para íconos personalizados. |

### Plataformas nativas (`flutter_app/android/` y `flutter_app/windows/`)
| Carpeta / Archivos | Qué hace |
| :--- | :--- |
| `android/app/build.gradle.kts`, `android/build.gradle.kts`, `settings.gradle.kts`, `gradle.properties`, `gradle-wrapper.properties` | Configuración Gradle de compilación del APK Android (incluyendo empaquetado de librerías nativas `.so`). |
| `android/app/src/main/AndroidManifest.xml` (+ `debug/` y `profile/`) | Permisos Android (`INTERNET`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`), nombre `PunoMaps` e ícono launcher. |
| `android/app/src/main/kotlin/.../MainActivity.kt` | Actividad principal de arranque Flutter en Android. |
| `android/app/src/main/res/mipmap-*/ic_launcher.png` | Íconos launcher oficiales de la llama en 5 densidades (`mdpi` a `xxxhdpi`). |
| `android/app/src/main/res/drawable*/launch_background.xml` y `values*/styles.xml` | Tema de pantalla de arranque (splash) en modo claro y oscuro para Android. |
| `windows/CMakeLists.txt`, `windows/flutter/*`, `windows/runner/*` | Runner nativo Win32/C++ de Flutter para Windows x64, incluyendo `app_icon.ico` oficial de PunoMaps. |

### Pruebas automatizadas (`flutter_app/test/`)
| Archivo | Qué hace |
| :--- | :--- |
| `widget_test.dart` | Prueba *smoke* de arranque de la app y cambio entre tema claro y oscuro. |
| `geo_utils_test.dart` | Pruebas unitarias de distancias Haversine y proyecciones geométricas. |
| `grafo_vial_test.dart` | Pruebas de carga del grafo, bloqueos y cálculo de rutas básicas. |
| `map_style_builder_test.dart` | Pruebas de construcción de estilos JSON, GeoJSON de marcadores y filtros de supresión OSM. |
| `routing_isolate_test.dart` | Pruebas de comunicación asíncrona con el Worker Isolate C++ FFI. |
| `search_bplus_test.dart` | Pruebas del índice C++ Bloom Filter + Árbol B+ y catastro UTM 19S. |
| `compass_gps_test.dart` | Pruebas de brújula y estados de seguimiento GPS. |
| `phase_b_routing_test.dart` | Pruebas de enrutamiento A→B y rutas alternativas. |
| `phase_c_delivery_mode_test.dart` | Pruebas de Modo Repartidor, mensajes honestos de ruta inalcanzable y nombres legibles sin IDs técnicos. |
| `phase_e_pois_satellite_test.dart` | Pruebas de modo satélite, repositorio SQLite de POIs y caché de imágenes. |
| `phase_f_navigation_test.dart` | Pruebas de navegación giro a giro, HUD y normalización fonética de voz TTS (`Jr.` → `Jirón`). |
| `phase_g_ux_polish_test.dart` | Pruebas de pulido UX, sprites HD por categoría y ocultamiento de callout fuera de pantalla. |
| `phase_h_improvements_test.dart` | Pruebas de buscador por cercanía, fotos regionales sin falsos positivos, retorno al origen en Modo Repartidor, filtro `Polygon` en agua, UI comercial y limpieza de `puno_pois.db`. |
| `phase3_algorithms_test.dart` | Pruebas de integración del núcleo algorítmico (Dijkstra Min-Heap y Simulated Annealing + 2-opt). |
| `fixtures/mini_region.bin` | Binario mínimo de prueba para tests rápidos sin cargar toda la región. |

---

## 4. `tools/` — Pipelines de Datos Cartográficos (Python)

Scripts reproducibles para construir los archivos offline desde OpenStreetMap y SRTM.

| Archivo | Qué hace |
| :--- | :--- |
| `tools/pipeline/fetch_srtm_puno.py` | Descarga y procesa datos de elevación SRTM de la Región Puno para calcular pendientes reales. |
| `tools/pipeline/build_prv2.py` | Compila el grafo vial regional en el binario compacto `puno_region_v2.prv2`. |
| `tools/pipeline/build_pmtiles.py` | Genera las teselas vectoriales offline `puno_base.pmtiles`. |
| `tools/pipeline/build_peru_macro.py` | Genera `peru_macro.pmtiles` para el contexto nacional a zoom bajo. |
| `tools/pipeline/build_pois_db.py` | Extrae y clasifica POIs de OpenStreetMap hacia `puno_pois.db` con índice SQLite FTS5. |
| `tools/pipeline/reporte_prv2.json` / `reporte_pmtiles.json` | Reportes de métricas generados tras compilar los archivos binarios y teselas. |
| `tools/regional/construir_red_region.py` | Script regional de extracción y limpieza de la red vial de Puno desde OSM. |
| `tools/regional/LEEME.md`, `requirements.txt`, `reporte_red.json`, `.gitignore` | Guía, dependencias Python y reporte de cobertura de la red regional. |

---

## 5. `assets/` — Datos Fuente de Referencia

| Archivo | Qué hace |
| :--- | :--- |
| `assets/data/red_vial_puno.geojson` | Red vial base de Puno en formato GeoJSON. |
| `assets/data/catastro_puno.geojson` | Dataset de calles catastrales de Puno. |
| `assets/data/catastro_puno_utm19s_sample.geojson` | Muestra de catastro proyectada en coordenadas UTM Zona 19S para validar la conversión automática. |
| `assets/data/sample_puno_mini.geojson` / `mapa.txt` | Datasets mínimos de prueba rápida y depuración. |

---

## 6. `docs/presentacion/` — Presentación Web Interactiva (100% Offline)

Presentación animada con GSAP, SVG y Canvas diseñada para proyectarse en navegador (`F11`) sin conexión a internet.

| Archivo | Qué hace |
| :--- | :--- |
| `docs/presentacion/index.html` | Documento HTML con las 14 diapositivas de exposición (problema, arquitectura, algoritmos U.I y U.II, bloques *Código en Lupa*, benchmarks y capturas reales). |
| `docs/presentacion/assets/css/styles.css` | Hoja de estilos principal de las 14 diapositivas (tipografía, cuadrículas, marcos de dispositivo y animaciones). |
| `docs/presentacion/assets/js/deck.js` | Controlador de navegación por teclado (`←`/`→`/`Espacio`), barra de progreso, contador, pantalla completa y animaciones GSAP/SVG/Canvas. |
| `docs/presentacion/assets/js/gsap.min.js` | Librería GSAP descargada localmente para animaciones 100% offline. |
| `docs/presentacion/assets/logos/*` | Logos locales reales (`Logo_UNAP.png`, `logo_punomaps.png` y SVG oficiales de Google Maps, Waze, Organic Maps, C++, Flutter, MapLibre y OpenStreetMap). |
| `docs/presentacion/assets/screenshots/*.png` | Capturas reales de la app PunoMaps funcionando (exploración en modo claro, búsqueda con PD, desvío por bloqueo, Modo Repartidor SA y ruta regional). |
| `docs/presentacion/assets/screenshots/slides-manifest.md` | Inventario de capturas y en qué diapositiva se usa cada una. |
| `docs/presentacion/README.md` | Instrucciones rápidas para abrir y controlar la presentación. |
| `docs/presentacion/app.js`, `styles.css`, `presentacion-punomaps-capturas.pdf` | Archivos auxiliares / exportación previa conservados en la carpeta de presentación. |
