# `flutter_app` — Cliente Multiplataforma (Windows Desktop + Android)

Aplicación Flutter encargada de la interfaz gráfica, la renderización vectorial offline (**MapLibre GL + PMTiles**) y la orquestación asíncrona contra el motor nativo C++20 (`enrutador_puno.dll` / `libenrutador_puno.so`) mediante `dart:ffi`.

## Arquitectura en Capas

- **`lib/core/engine/`**: Bindings generados manualmente sobre el contrato C ABI v1 + v2 (`routing_ffi_raw.dart`), worker en **`Isolate` persistente** con descartes por `request_id` (`routing_isolate.dart`) y cliente de alto nivel (`routing_engine_client.dart`).
- **`lib/map/`**: Adaptador de cámara y geometrías (`mapa_viewport_adapter.dart`), constructor de estilos (`map_style_builder.dart`) y visor **`maplibre` `^0.4.1`** conectado al archivo `assets/data/puno_base.pmtiles` (`maplibre_viewport.dart`).
- **`lib/features/`**:
  - `routing/driver_controller.dart`: Cálculo de rutas multi-parada en el `Isolate` nativo con selección de modo de algoritmo (`Auto Fase 3`, `CCH Fase 4`, `Legacy Dijkstra + Voraz`, `A* + Voraz`).
  - `cargo/cargo_optimizer_sheet.dart`: Modal interactivo de **Mochila Vehicular** (0/1 DP y Fraccional) conectado a `motor_optimizar_carga_mochila`.
  - `municipal/municipal_controller.dart` y `municipal/municipal_engineering_sheet.dart`: Bloqueos dinámicos, trazado de vías, ingesta GeoJSON Dry-Run e **Ingeniería Municipal** (**MST Kruskal/Prim**, **Bellman-Ford EV** y **Presupuesto de Asfaltado** con visualización directa en capas GPU de MapLibre).
  - `search/search_service.dart`: Búsqueda instantánea por prefijo respaldada por **Bloom Filter + B+Tree** nativo.
- **`lib/ui/`**: Pantallas (`mapa_puno_screen.dart`, `buscador_puno_screen.dart`) y paneles (`panel_conductor.dart`, `panel_municipal.dart`, `panel_demostracion.dart`).

## Assets Offline Incorporados

Declarados en [`pubspec.yaml`](pubspec.yaml):

- `assets/data/puno_region_v2.prv2` (`11.23 MB`): Grafo vial regional con elevación SRTM.
- `assets/data/puno_base.pmtiles` (`29.17 MB`): Teselas vectoriales offline `z0–z14`.
- `assets/styles/puno_vector_dark.json` y `assets/styles/puno_vector_light.json`.
- `assets/data/catastro_puno.geojson`, `sample_puno_mini.geojson`, `mapa.txt`.

## Verificación y Compilación

```powershell
flutter pub get
flutter analyze --no-pub --no-fatal-infos
flutter test
flutter build windows --debug
flutter build apk --release
```

> [!NOTE]
> El entorno Android está configurado en [`android/gradle/wrapper/gradle-wrapper.properties`](android/gradle/wrapper/gradle-wrapper.properties) y [`android/settings.gradle.kts`](android/settings.gradle.kts) para Flutter `3.50.2` (Gradle `9.5.0`, AGP `9.3.1`, Kotlin `2.4.20`), compilando `libenrutador_puno.so` para `arm64-v8a`, `armeabi-v7a` y `x86_64` con alineación de 16 KB.
