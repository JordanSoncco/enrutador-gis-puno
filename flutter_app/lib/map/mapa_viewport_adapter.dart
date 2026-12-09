import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../core/geo_utils.dart';
import 'map_style_builder.dart';

/// Instantánea inmutable de todas las capas GPU a renderizar en el visor cartográfico.
class MapaCapasSnapshot {
  final Map<String, Object?> rutaGeoJson;
  final Map<String, Object?> rutaAlternativaGeoJson;
  final Map<String, Object?> marcadoresGeoJson;
  final Map<String, Object?> previewGeoJson;
  final String bloqueosGeoJson;
  final String catastroGeoJson;
  final Map<String, Object?>? mascaraCatastroPolygon;
  final String mallaDebugGeoJson;
  final String nodosDebugGeoJson;
  final String mstGeoJson;
  final String asfaltadoGeoJson;
  final String energiaGeoJson;
  final Map<String, Object?> poisGeoJson;
  final String onewayGeoJson;
  final bool mostrarMalla;
  final bool mostrarNodos;

  const MapaCapasSnapshot({
    required this.rutaGeoJson,
    this.rutaAlternativaGeoJson = const {'type': 'FeatureCollection', 'features': <Object?>[]},
    required this.marcadoresGeoJson,
    required this.previewGeoJson,
    required this.bloqueosGeoJson,
    required this.catastroGeoJson,
    required this.mascaraCatastroPolygon,
    required this.mallaDebugGeoJson,
    required this.nodosDebugGeoJson,
    this.mstGeoJson = '{"type":"FeatureCollection","features":[]}',
    this.asfaltadoGeoJson = '{"type":"FeatureCollection","features":[]}',
    this.energiaGeoJson = '{"type":"FeatureCollection","features":[]}',
    this.poisGeoJson = const {'type': 'FeatureCollection', 'features': <Object?>[]},
    this.onewayGeoJson = '{"type":"FeatureCollection","features":[]}',
    required this.mostrarMalla,
    required this.mostrarNodos,
  });
}

/// Controlador abstracto de cámara y capas del mapa (desacoplado de MapLibre para testing).
abstract interface class MapaViewportController {
  LatLng get center;
  double get zoom;
  double get bearing;
  double get pitch;
  GeoBounds get visibleBounds;

  Future<void> moveTo(LatLng center, double zoom);
  Future<void> animateTo({
    LatLng? center,
    double? zoom,
    double? bearing,
    double? pitch,
    Duration duration = const Duration(milliseconds: 350),
  });
  Offset? toScreenLocation(LatLng point);
  Future<void> fitBounds(GeoBounds bounds, {EdgeInsets padding = const EdgeInsets.all(48)});
  Future<void> zoomBy(double delta);
  Future<void> aplicarCapas(MapaCapasSnapshot snapshot);
}

typedef MapaOverlayBuilder = Widget Function(
  BuildContext context,
  Offset? Function(LatLng point) projectToScreen,
);

typedef MapaViewportBuilder = Widget Function({
  required BuildContext context,
  required bool esOscuro,
  EstiloMapa? estiloMapa,
  required LatLng centroInicial,
  required double zoomInicial,
  required double minZoom,
  required double maxZoom,
  required GeoBounds maxBounds,
  required MapaCapasSnapshot capas,
  required ValueChanged<MapaViewportController> onControllerReady,
  required ValueChanged<LatLng> onTap,
  required ValueChanged<LatLng> onSecondaryOrLongTap,
  required void Function(LatLng center, double zoom, GeoBounds bounds, bool byGesture) onCameraChanged,
  void Function(double bearing, double pitch)? onOrientationChanged,
  ValueChanged<LatLng>? onHover,
  MapaOverlayBuilder? mapOverlayBuilder,
});

class FakeMapaViewportController implements MapaViewportController {
  LatLng _center;
  double _zoom;
  double _bearing = 0.0;
  double _pitch = 0.0;
  GeoBounds _bounds;
  MapaCapasSnapshot? ultimaInstantanea;
  int actualizacionesCapas = 0;

  FakeMapaViewportController({
    required this._center,
    required this._zoom,
    required this._bounds,
  });

  @override
  LatLng get center => _center;

  @override
  double get zoom => _zoom;

  @override
  double get bearing => _bearing;

  @override
  double get pitch => _pitch;

  @override
  GeoBounds get visibleBounds => _bounds;

  @override
  Future<void> moveTo(LatLng center, double zoom) async {
    _center = center;
    _zoom = zoom;
    _bounds = GeoBounds(
      south: center.latitude - 0.02,
      west: center.longitude - 0.02,
      north: center.latitude + 0.02,
      east: center.longitude + 0.02,
    );
  }

  @override
  Future<void> animateTo({
    LatLng? center,
    double? zoom,
    double? bearing,
    double? pitch,
    Duration duration = const Duration(milliseconds: 350),
  }) async {
    if (center != null) {
      await moveTo(center, zoom ?? _zoom);
    } else if (zoom != null) {
      _zoom = zoom;
    }
    if (bearing != null) _bearing = bearing;
    if (pitch != null) _pitch = pitch;
  }

  @override
  Offset? toScreenLocation(LatLng point) => Offset(
        180.0 + (point.longitude - _center.longitude) * 10000.0,
        320.0 - (point.latitude - _center.latitude) * 10000.0,
      );

  @override
  Future<void> fitBounds(
    GeoBounds bounds, {
    EdgeInsets padding = const EdgeInsets.all(48),
  }) async {
    _bounds = bounds;
    _center = bounds.center;
  }

  @override
  Future<void> zoomBy(double delta) async {
    _zoom = (_zoom + delta).clamp(5.0, 20.0);
  }

  @override
  Future<void> aplicarCapas(MapaCapasSnapshot snapshot) async {
    ultimaInstantanea = snapshot;
    actualizacionesCapas++;
  }
}

/// Visor simulado headless para `flutter test` (cero dependencia de GPU/Vulkan).
Widget fakeMapaViewportBuilder({
  required BuildContext context,
  required bool esOscuro,
  EstiloMapa? estiloMapa,
  required LatLng centroInicial,
  required double zoomInicial,
  required double minZoom,
  required double maxZoom,
  required GeoBounds maxBounds,
  required MapaCapasSnapshot capas,
  required ValueChanged<MapaViewportController> onControllerReady,
  required ValueChanged<LatLng> onTap,
  required ValueChanged<LatLng> onSecondaryOrLongTap,
  required void Function(LatLng center, double zoom, GeoBounds bounds, bool byGesture) onCameraChanged,
  void Function(double bearing, double pitch)? onOrientationChanged,
  ValueChanged<LatLng>? onHover,
  MapaOverlayBuilder? mapOverlayBuilder,
}) {
  return _FakeMapaViewportWidget(
    esOscuro: esOscuro,
    centroInicial: centroInicial,
    zoomInicial: zoomInicial,
    maxBounds: maxBounds,
    capas: capas,
    onControllerReady: onControllerReady,
    onTap: onTap,
    onSecondaryOrLongTap: onSecondaryOrLongTap,
    mapOverlayBuilder: mapOverlayBuilder,
  );
}

class _FakeMapaViewportWidget extends StatefulWidget {
  final bool esOscuro;
  final LatLng centroInicial;
  final double zoomInicial;
  final GeoBounds maxBounds;
  final MapaCapasSnapshot capas;
  final ValueChanged<MapaViewportController> onControllerReady;
  final ValueChanged<LatLng> onTap;
  final ValueChanged<LatLng> onSecondaryOrLongTap;
  final MapaOverlayBuilder? mapOverlayBuilder;

  const _FakeMapaViewportWidget({
    required this.esOscuro,
    required this.centroInicial,
    required this.zoomInicial,
    required this.maxBounds,
    required this.capas,
    required this.onControllerReady,
    required this.onTap,
    required this.onSecondaryOrLongTap,
    this.mapOverlayBuilder,
  });

  @override
  State<_FakeMapaViewportWidget> createState() => _FakeMapaViewportWidgetState();
}

class _FakeMapaViewportWidgetState extends State<_FakeMapaViewportWidget> {
  late final FakeMapaViewportController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = FakeMapaViewportController(
      center: widget.centroInicial,
      zoom: widget.zoomInicial,
      bounds: GeoBounds(
        south: widget.centroInicial.latitude - 0.02,
        west: widget.centroInicial.longitude - 0.02,
        north: widget.centroInicial.latitude + 0.02,
        east: widget.centroInicial.longitude + 0.02,
      ),
    );
    _ctrl.aplicarCapas(widget.capas);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onControllerReady(_ctrl);
    });
  }

  @override
  void didUpdateWidget(covariant _FakeMapaViewportWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ctrl.aplicarCapas(widget.capas);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        GestureDetector(
          key: const Key('fake_map_viewport'),
          onTap: () => widget.onTap(_ctrl.center),
          onLongPress: () => widget.onSecondaryOrLongTap(_ctrl.center),
          child: ColoredBox(
            color: widget.esOscuro ? const Color(0xFF14181F) : const Color(0xFFE2E8F0),
            child: const SizedBox.expand(),
          ),
        ),
        if (widget.mapOverlayBuilder != null)
          Positioned.fill(
            child: widget.mapOverlayBuilder!(context, _ctrl.toScreenLocation),
          ),
      ],
    );
  }
}
