import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre/maplibre.dart';

import '../core/branding/app_assets.dart';
import '../core/geo_utils.dart';
import 'map_sprite_generator.dart';
import 'map_style_builder.dart';
import 'mapa_viewport_adapter.dart';

/// Adaptador nativo GPU (60 FPS) sobre `maplibre ^0.4.1` con `.pmtiles` y fuentes GeoJSON.
class MapLibreViewportWidget extends StatefulWidget {
  final bool esOscuro;
  final EstiloMapa? estiloMapa;
  final LatLng centroInicial;
  final double zoomInicial;
  final double minZoom;
  final double maxZoom;
  final GeoBounds maxBounds;
  final MapaCapasSnapshot capas;
  final ValueChanged<MapaViewportController> onControllerReady;
  final ValueChanged<LatLng> onTap;
  final ValueChanged<LatLng> onSecondaryOrLongTap;
  final void Function(LatLng center, double zoom, GeoBounds bounds, bool byGesture) onCameraChanged;
  final void Function(double bearing, double pitch)? onOrientationChanged;
  final ValueChanged<LatLng>? onHover;
  final MapaOverlayBuilder? mapOverlayBuilder;

  const MapLibreViewportWidget({
    super.key,
    required this.esOscuro,
    this.estiloMapa,
    required this.centroInicial,
    required this.zoomInicial,
    required this.minZoom,
    required this.maxZoom,
    required this.maxBounds,
    required this.capas,
    required this.onControllerReady,
    required this.onTap,
    required this.onSecondaryOrLongTap,
    required this.onCameraChanged,
    this.onOrientationChanged,
    this.onHover,
    this.mapOverlayBuilder,
  });

  @override
  State<MapLibreViewportWidget> createState() => _MapLibreViewportWidgetState();
}

class _MapLibreViewportWidgetState extends State<MapLibreViewportWidget> {
  static const String _srcDebugMesh = 'puno_debug_mesh_src';
  static const String _srcDebugNodes = 'puno_debug_nodes_src';
  static const String _srcCadastre = 'puno_cadastre_src';
  static const String _srcBlocked = 'puno_blocked_src';
  static const String _srcAltRoute = 'puno_alt_route_src';
  static const String _srcRoute = 'puno_route_src';
  static const String _srcPreview = 'puno_preview_src';
  static const String _srcSearchHighlight = 'puno_search_highlight_src';
  static const String _srcStops = 'puno_stops_src';
  static const String _srcPois = 'puno_pois_src';
  static const String _srcOneway = 'puno_oneway_src';

  static const String _lyrDebugMesh = 'debug_mesh_layer';
  static const String _lyrDebugNodes = 'debug_nodes_layer';
  static const String _lyrCadastreCasing = 'cadastre_streets_casing';
  static const String _lyrCadastre = 'cadastre_streets_layer';
  static const String _lyrCadastreLabel = 'cadastre_streets_label';
  static const String _lyrBlockedCasing = 'blocked_streets_casing';
  static const String _lyrBlocked = 'blocked_streets_layer';
  static const String _lyrAltRouteCasing = 'alt_route_casing_layer';
  static const String _lyrAltRoute = 'alt_route_line_layer';
  static const String _lyrRouteCasing = 'route_casing_layer';
  static const String _lyrRoute = 'route_line_layer';
  static const String _lyrPreview = 'preview_draw_layer';
  static const String _lyrSearchHighlightGlow = 'search_highlight_glow_layer';
  static const String _lyrSearchHighlightCasing = 'search_highlight_casing_layer';
  static const String _lyrSearchHighlightLine = 'search_highlight_line_layer';
  static const String _lyrSearchHighlightLabel = 'search_highlight_label_layer';
  static const String _lyrStopsHalo = 'stops_halo_layer';
  static const String _lyrSearchPinHalo = 'search_pin_halo_layer';
  static const String _lyrStopsCircle = 'stops_circle_layer';
  static const String _lyrStopsLabel = 'stops_label_layer';
  static const String _lyrStopsBadgeSprite = 'stops_badge_sprite_layer';
  static const String _lyrGpsHeading = 'gps_heading_layer';
  static const String _lyrOnewayArrows = 'oneway_arrows_layer';
  static const String _lyrPoisSymbol = 'pois_symbol_layer';

  MapController? _mapCtrl;
  StyleController? _styleCtrl;
  _MapLibreControllerAdapter? _adapter;
  String? _styleJson;
  bool _overlaysInicializados = false;
  late MapaCapasSnapshot _pendingCapas;

  EstiloMapa get _estiloEfectivo =>
      widget.estiloMapa ?? (widget.esOscuro ? EstiloMapa.oscuro : EstiloMapa.claro);

  @override
  void initState() {
    super.initState();
    _pendingCapas = widget.capas;
    _cargarEstilo(_estiloEfectivo);
  }

  @override
  void didUpdateWidget(covariant MapLibreViewportWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pendingCapas = widget.capas;
    final oldEstilo =
        oldWidget.estiloMapa ?? (oldWidget.esOscuro ? EstiloMapa.oscuro : EstiloMapa.claro);
    if (oldEstilo != _estiloEfectivo) {
      _overlaysInicializados = false;
      _styleCtrl = null;
      _cargarEstilo(_estiloEfectivo);
    } else if (_overlaysInicializados && _styleCtrl != null) {
      unawaited(_aplicarCapasEnEstilo(widget.capas));
    }
  }

  Future<void> _cargarEstilo(EstiloMapa estilo) async {
    final jsonStr = await MapStyleBuilder.cargarEstiloJson(
      esOscuro: widget.esOscuro,
      estilo: estilo,
    );
    if (!mounted) return;
    setState(() => _styleJson = jsonStr);
  }

  Future<void> _onStyleLoaded(StyleController style) async {
    _styleCtrl = style;
    _overlaysInicializados = false;

    try {
      await _registrarFuentesYCapas(style, _pendingCapas);
      if (!mounted || _styleCtrl != style) return;
      _overlaysInicializados = true;
      await _aplicarFiltroSupresionOsm(style, _pendingCapas.mascaraCatastroPolygon);
    } catch (_) {}
  }

  Future<void> _registrarFuentesYCapas(StyleController style, MapaCapasSnapshot c) async {
    await MapSpriteGenerator.registrarTodosEnEstilo(style);
    if (!mounted || _styleCtrl != style) return;

    await style.sources.add(GeoJsonSource.data(
      id: _srcDebugMesh,
      data: GeoJsonData.text(c.mallaDebugGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcDebugNodes,
      data: GeoJsonData.text(c.nodosDebugGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcCadastre,
      data: GeoJsonData.text(c.catastroGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcBlocked,
      data: GeoJsonData.text(c.bloqueosGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcAltRoute,
      data: GeoJsonData.json(c.rutaAlternativaGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcRoute,
      data: GeoJsonData.json(c.rutaGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcPreview,
      data: GeoJsonData.json(c.previewGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcSearchHighlight,
      data: GeoJsonData.text(c.resaltadoBusquedaGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcStops,
      data: GeoJsonData.json(c.marcadoresGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcPois,
      data: GeoJsonData.json(c.poisGeoJson),
    ));
    await style.sources.add(GeoJsonSource.data(
      id: _srcOneway,
      data: GeoJsonData.text(c.onewayGeoJson),
    ));

    final belowLabels =
        style.layers['osm_road_minor_label'] != null ? 'osm_road_minor_label' : null;

    await style.layers.add(
      LineStyleLayer(
        id: _lyrDebugMesh,
        sourceId: _srcDebugMesh,
        visible: c.mostrarMalla,
        color: const Literal(Color(0xFF3B82F6)),
        opacity: const Literal(0.45),
        width: const Literal(1.8),
      ),
      belowLayerId: belowLabels,
    );

    await style.layers.add(
      CircleStyleLayer(
        id: _lyrDebugNodes,
        sourceId: _srcDebugNodes,
        visible: c.mostrarNodos,
        radius: const Literal(3.2),
        color: const Literal(Color(0xFF059669)),
        strokeColor: const Literal(Colors.white),
        strokeWidth: const Literal(1.0),
      ),
      belowLayerId: belowLabels,
    );

    await style.layers.add(
      LineStyleLayer(
        id: _lyrCadastreCasing,
        sourceId: _srcCadastre,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: const Literal(Color(0xFFFFFFFF)),
        opacity: const Literal(0.75),
        width: const Literal(7.2),
      ),
      belowLayerId: belowLabels,
    );
    await style.layers.add(
      LineStyleLayer(
        id: _lyrCadastre,
        sourceId: _srcCadastre,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: const Literal(Color(0xFF9333EA)),
        width: const Literal(4.8),
      ),
      belowLayerId: belowLabels,
    );
    await style.layers.add(SymbolStyleLayer(
      id: _lyrCadastreLabel,
      sourceId: _srcCadastre,
      minZoom: 14,
      placement: const Literal(SymbolPlacement.line),
      spacing: const Literal(200.0),
      textField: Expression.get('jiron').asString([const Literal('')]),
      textFont: const Literal(<String>['Noto Sans Regular']),
      textSize: const Literal(11.5),
      textRotationAlignment: const Literal(TextRotationAlignment.map),
      textMaxAngle: const Literal(30.0),
      textColor: Literal(widget.esOscuro ? const Color(0xFFF3E8FF) : const Color(0xFF4C1D95)),
      textHaloColor: Literal(widget.esOscuro ? const Color(0xFF0F172A) : Colors.white),
      textHaloWidth: const Literal(1.5),
    ));

    await style.layers.add(
      LineStyleLayer(
        id: _lyrBlockedCasing,
        sourceId: _srcBlocked,
        cap: const Literal(LineCap.round),
        color: const Literal(Color(0x66000000)),
        width: const Literal(8.5),
      ),
      belowLayerId: belowLabels,
    );
    await style.layers.add(
      LineStyleLayer(
        id: _lyrBlocked,
        sourceId: _srcBlocked,
        cap: const Literal(LineCap.round),
        color: const Literal(Color(0xFFFF1744)),
        width: const Literal(5.4),
      ),
      belowLayerId: belowLabels,
    );

    await style.layers.add(
      LineStyleLayer(
        id: _lyrAltRouteCasing,
        sourceId: _srcAltRoute,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: const Literal(Color(0xFF334155)),
        opacity: const Literal(0.75),
        width: const Literal(8.0),
      ),
      belowLayerId: belowLabels,
    );
    await style.layers.add(
      LineStyleLayer(
        id: _lyrAltRoute,
        sourceId: _srcAltRoute,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: const Literal(Color(0xFF94A3B8)),
        opacity: const Literal(0.88),
        width: const Literal(4.8),
      ),
      belowLayerId: belowLabels,
    );

    await style.layers.add(
      LineStyleLayer(
        id: _lyrRouteCasing,
        sourceId: _srcRoute,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: const Literal(Color(0xFF065F46)),
        width: const Literal(9.5),
      ),
      belowLayerId: belowLabels,
    );
    await style.layers.add(
      LineStyleLayer(
        id: _lyrRoute,
        sourceId: _srcRoute,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: const Literal(Color(0xFF10B981)),
        width: const Literal(6.0),
      ),
      belowLayerId: belowLabels,
    );

    await style.layers.add(
      LineStyleLayer(
        id: _lyrPreview,
        sourceId: _srcPreview,
        cap: const Literal(LineCap.round),
        color: const Literal(Color(0xFFF59E0B)),
        width: const Literal(5.0),
      ),
      belowLayerId: belowLabels,
    );

    final modoClaroOverlay = _estiloEfectivo == EstiloMapa.claro;
    await style.layers.add(
      LineStyleLayer(
        id: _lyrSearchHighlightGlow,
        sourceId: _srcSearchHighlight,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: const Literal(Color(0xFFF59E0B)),
        opacity: const Literal(0.30),
        width: const Literal(17.5),
      ),
    );
    await style.layers.add(
      LineStyleLayer(
        id: _lyrSearchHighlightCasing,
        sourceId: _srcSearchHighlight,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: Literal(modoClaroOverlay ? Colors.white : const Color(0xFF181A1F)),
        opacity: const Literal(0.94),
        width: const Literal(10.5),
      ),
    );
    await style.layers.add(
      LineStyleLayer(
        id: _lyrSearchHighlightLine,
        sourceId: _srcSearchHighlight,
        cap: const Literal(LineCap.round),
        join: const Literal(LineJoin.round),
        color: Literal(modoClaroOverlay ? const Color(0xFFD97706) : const Color(0xFFFBBF24)),
        width: const Literal(6.2),
      ),
    );
    await style.layers.add(
      SymbolStyleLayer(
        id: _lyrSearchHighlightLabel,
        sourceId: _srcSearchHighlight,
        placement: const Literal(SymbolPlacement.line),
        spacing: const Literal(165.0),
        textField: Expression.get('jiron').asString([const Literal('')]),
        textFont: const Literal(<String>['Noto Sans Regular']),
        textSize: const Literal(12.5),
        textRotationAlignment: const Literal(TextRotationAlignment.map),
        textMaxAngle: const Literal(30.0),
        textColor: Literal(modoClaroOverlay ? const Color(0xFF78350F) : const Color(0xFFFEF3C7)),
        textHaloColor: Literal(modoClaroOverlay ? Colors.white : const Color(0xFF451A03)),
        textHaloWidth: const Literal(2.2),
      ),
    );

    await style.layers.add(
      SymbolStyleLayer(
        id: _lyrOnewayArrows,
        sourceId: _srcOneway,
        minZoom: 15.8,
        placement: const Literal(SymbolPlacement.line),
        spacing: const Literal(115.0),
        iconImage: const Literal(MapSpriteGenerator.arrowSpriteId),
        iconSize: const Literal(0.82),
        iconRotationAlignment: const Literal(IconRotationAlignment.map),
        iconKeepUpright: const Literal(false),
        iconAllowOverlap: const Literal(false),
        iconIgnorePlacement: const Literal(false),
      ),
      belowLayerId: belowLabels,
    );
    await style.layers.add(SymbolStyleLayer(
      id: _lyrPoisSymbol,
      sourceId: _srcPois,
      minZoom: 13.0,
      iconImage: Expression.get('icon_id').asString([const Literal('poi_default')]),
      iconSize: Expression.get('icon_scale').asNumber([const Literal(1.0)]),
      iconAllowOverlap: const Literal(false),
      textOptional: const Literal(true),
      textField: Expression.get('name').asString([const Literal('')]),
      textSize: const Literal(10.5),
      textMaxWidth: const Literal(8.5),
      textFont: const Literal(<String>['Noto Sans Regular']),
      textAnchor: const Literal(TextAnchor.top),
      textOffset: const Literal(Offset(0.0, 0.9)),
      textColor: Literal(modoClaroOverlay ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC)),
      textHaloColor: Literal(modoClaroOverlay ? Colors.white : const Color(0xFF0F1115)),
      textHaloWidth: const Literal(1.6),
    ));

    await style.layers.add(CircleStyleLayer(
      id: _lyrStopsHalo,
      sourceId: _srcStops,
      filter: Expression.equal(Expression.get('kind'), const Literal('gps')),
      radius: const Literal(19.0),
      color: const Literal(Color(0xFF2E7DF6)),
      opacity: const Literal(0.22),
      strokeColor: const Literal(Color(0x7A2E7DF6)),
      strokeWidth: const Literal(1.2),
    ));
    await style.layers.add(CircleStyleLayer(
      id: _lyrSearchPinHalo,
      sourceId: _srcStops,
      filter: Expression.equal(Expression.get('kind'), const Literal('search_pin')),
      radius: const Literal(22.0),
      color: const Literal(Color(0xFFF59E0B)),
      opacity: const Literal(0.26),
      strokeColor: const Literal(Color(0xCCF59E0B)),
      strokeWidth: const Literal(2.0),
    ));
    await style.layers.add(CircleStyleLayer(
      id: _lyrStopsCircle,
      sourceId: _srcStops,
      filter: const Expression.raw([
        'all',
        ['!=', ['get', 'kind'], 'gps_heading'],
        ['!', ['has', 'icon_id']],
      ]),
      radius: Expression.get('radius').asNumber([const Literal(10.0)]),
      color: Expression.get('color').convertToColor([const Literal(Color(0xFF2E7DF6))]),
      strokeColor: const Literal(Colors.white),
      strokeWidth: const Literal(2.4),
    ));
    await style.layers.add(SymbolStyleLayer(
      id: _lyrStopsLabel,
      sourceId: _srcStops,
      filter: const Expression.raw([
        'all',
        ['!=', ['get', 'kind'], 'gps_heading'],
        ['!', ['has', 'icon_id']],
      ]),
      textField: Expression.get('label').asString([const Literal('')]),
      textSize: const Literal(11.5),
      textFont: const Literal(<String>['Noto Sans Regular']),
      textColor: const Literal(Colors.white),
      textAllowOverlap: const Literal(true),
      textIgnorePlacement: const Literal(true),
    ));
    await style.layers.add(SymbolStyleLayer(
      id: _lyrStopsBadgeSprite,
      sourceId: _srcStops,
      filter: const Expression.raw(['has', 'icon_id']),
      iconImage: Expression.get('icon_id')
          .asString([const Literal(MapSpriteGenerator.stopOriginSpriteId)]),
      iconSize: const Literal(1.0),
      iconAllowOverlap: const Literal(true),
      iconIgnorePlacement: const Literal(true),
    ));
    await style.layers.add(SymbolStyleLayer(
      id: _lyrGpsHeading,
      sourceId: _srcStops,
      filter: Expression.equal(Expression.get('kind'), const Literal('gps_heading')),
      textField: const Literal('▲'),
      textSize: const Literal(13.5),
      textFont: const Literal(<String>['Noto Sans Regular']),
      textColor: const Literal(Color(0xFF1D4ED8)),
      textHaloColor: const Literal(Colors.white),
      textHaloWidth: const Literal(1.6),
      textOffset: const Literal(Offset(0.0, -1.1)),
      textRotate: Expression.get('heading').asNumber([const Literal(0.0)]),
      textRotationAlignment: const Literal(TextRotationAlignment.map),
      textAllowOverlap: const Literal(true),
      textIgnorePlacement: const Literal(true),
    ));
  }

  Future<void> _aplicarCapasEnEstilo(MapaCapasSnapshot c) async {
    final style = _styleCtrl;
    if (style == null || !_overlaysInicializados) return;
    try {
      await style.sources.updateGeoJsonData(_srcRoute, GeoJsonData.json(c.rutaGeoJson));
      await style.sources.updateGeoJsonData(_srcAltRoute, GeoJsonData.json(c.rutaAlternativaGeoJson));
      await style.sources.updateGeoJsonData(_srcStops, GeoJsonData.json(c.marcadoresGeoJson));
      await style.sources.updateGeoJsonData(_srcPois, GeoJsonData.json(c.poisGeoJson));
      await style.sources.updateGeoJsonData(_srcOneway, GeoJsonData.text(c.onewayGeoJson));
      await style.sources.updateGeoJsonData(_srcPreview, GeoJsonData.json(c.previewGeoJson));
      await style.sources.updateGeoJsonData(
        _srcSearchHighlight,
        GeoJsonData.text(c.resaltadoBusquedaGeoJson),
      );
      await style.sources.updateGeoJsonData(_srcBlocked, GeoJsonData.text(c.bloqueosGeoJson));
      await style.sources.updateGeoJsonData(_srcCadastre, GeoJsonData.text(c.catastroGeoJson));
      await style.sources.updateGeoJsonData(
        _srcDebugMesh,
        GeoJsonData.text(c.mostrarMalla ? c.mallaDebugGeoJson : MapStyleBuilder.vacioFeatureCollectionJson),
      );
      await style.sources.updateGeoJsonData(
        _srcDebugNodes,
        GeoJsonData.text(c.mostrarNodos ? c.nodosDebugGeoJson : MapStyleBuilder.vacioFeatureCollectionJson),
      );

      final meshLyr = style.layers[_lyrDebugMesh];
      if (meshLyr != null) meshLyr.visible = c.mostrarMalla;
      final nodesLyr = style.layers[_lyrDebugNodes];
      if (nodesLyr != null) nodesLyr.visible = c.mostrarNodos;

      await _aplicarFiltroSupresionOsm(style, c.mascaraCatastroPolygon);
    } catch (_) {}
  }

  Future<void> _aplicarFiltroSupresionOsm(
    StyleController style,
    Map<String, Object?>? mascaraPolygon,
  ) async {
    for (final layerId in MapStyleBuilder.capasOsmUrbanasASuprimir) {
      final layer = style.layers[layerId];
      final kind = MapStyleBuilder.kindParaCapaOsm(layerId);
      if (layer != null && kind != null) {
        final jsonFilter = MapStyleBuilder.construirFiltroSupresionOsm(kind, mascaraPolygon);
        layer.filter = Expression.raw(jsonFilter);
      }
    }
  }

  static LatLng _toLatLng(Geographic g) => LatLng(g.lat, g.lon);

  static GeoBounds _toGeoBounds(GeoBox box) => GeoBounds(
        south: box.south,
        west: box.west,
        north: box.north,
        east: box.east,
      );

  @override
  Widget build(BuildContext context) {
    final jsonStr = _styleJson;
    if (jsonStr == null) {
      return ColoredBox(
        color: widget.esOscuro ? const Color(0xFF14181F) : const Color(0xFFF1F5F9),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBranding.buildLogo(size: 56),
              const SizedBox(height: 12),
              Text(
                AppBranding.appName,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: widget.esOscuro ? const Color(0xFFE8EAED) : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 12),
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ],
          ),
        ),
      );
    }

    return MapLibreMap(
      options: MapOptions(
        style: MapStyle.json(jsonStr),
        initCamera: CameraUpdate.position(
          center: Geographic(
            lon: widget.centroInicial.longitude,
            lat: widget.centroInicial.latitude,
          ),
          zoom: widget.zoomInicial,
        ),
        minZoom: widget.minZoom,
        maxZoom: widget.maxZoom,
        maxBounds: GeoBox(
          west: widget.maxBounds.west,
          south: widget.maxBounds.south,
          east: widget.maxBounds.east,
          north: widget.maxBounds.north,
        ),
      ),
      onMapCreated: (ctrl) {
        _mapCtrl = ctrl;
        _adapter = _MapLibreControllerAdapter(
          controller: ctrl,
          minZoom: widget.minZoom,
          maxZoom: widget.maxZoom,
          onApplyLayers: (snap) async {
            _pendingCapas = snap;
            await _aplicarCapasEnEstilo(snap);
          },
        );
        widget.onControllerReady(_adapter!);
      },
      onStyleLoaded: _onStyleLoaded,
      onClick: (ev) => widget.onTap(_toLatLng(ev.point)),
      onSecondaryClick: (ev) => widget.onSecondaryOrLongTap(_toLatLng(ev.point)),
      onLongClick: (ev) => widget.onSecondaryOrLongTap(_toLatLng(ev.point)),
      onPointerMove: widget.onHover == null ? null : (ev) => widget.onHover!(_toLatLng(ev.point)),
      onCameraMove: (ev) {
        final ctrl = _mapCtrl;
        if (ctrl == null) return;
        widget.onOrientationChanged?.call(ev.camera.bearing, ev.camera.pitch);
        widget.onCameraChanged(
          _toLatLng(ev.camera.center),
          ev.camera.zoom,
          _toGeoBounds(ctrl.getVisibleBounds()),
          ev.reason == CameraChangeReason.gesture,
        );
      },
      onCameraMoveEnd: (ev) {
        final ctrl = _mapCtrl;
        if (ctrl == null) return;
        widget.onOrientationChanged?.call(ev.camera.bearing, ev.camera.pitch);
        widget.onCameraChanged(
          _toLatLng(ev.camera.center),
          ev.camera.zoom,
          _toGeoBounds(ctrl.getVisibleBounds()),
          ev.reason == CameraChangeReason.gesture,
        );
      },
      children: [
        if (widget.mapOverlayBuilder != null)
          Builder(
            builder: (ctx) {
              final ctrl = MapController.maybeOf(ctx);
              CameraPosition.maybeOf(ctx);
              return widget.mapOverlayBuilder!(
                ctx,
                (pt) {
                  if (ctrl == null) return null;
                  try {
                    return ctrl.toScreenLocation(
                      Geographic(lon: pt.longitude, lat: pt.latitude),
                    );
                  } catch (_) {
                    return null;
                  }
                },
              );
            },
          ),
      ],
    );
  }
}

class _MapLibreControllerAdapter implements MapaViewportController {
  final MapController controller;
  final double minZoom;
  final double maxZoom;
  final Future<void> Function(MapaCapasSnapshot) onApplyLayers;

  _MapLibreControllerAdapter({
    required this.controller,
    required this.minZoom,
    required this.maxZoom,
    required this.onApplyLayers,
  });

  @override
  LatLng get center {
    final c = controller.getCamera().center;
    return LatLng(c.lat, c.lon);
  }

  @override
  double get zoom => controller.getCamera().zoom;

  @override
  double get bearing => controller.getCamera().bearing;

  @override
  double get pitch => controller.getCamera().pitch;

  @override
  GeoBounds get visibleBounds {
    final b = controller.getVisibleBounds();
    return GeoBounds(south: b.south, west: b.west, north: b.north, east: b.east);
  }

  @override
  Future<void> moveTo(LatLng center, double zoom) {
    return controller.moveCamera(
      CameraUpdate.position(
        center: Geographic(lon: center.longitude, lat: center.latitude),
        zoom: zoom.clamp(minZoom, maxZoom),
      ),
    );
  }

  @override
  Future<void> animateTo({
    LatLng? center,
    double? zoom,
    double? bearing,
    double? pitch,
    Duration duration = const Duration(milliseconds: 350),
  }) {
    return controller.animateCamera(
      CameraUpdate.position(
        center: center == null ? null : Geographic(lon: center.longitude, lat: center.latitude),
        zoom: zoom?.clamp(minZoom, maxZoom),
        bearing: bearing,
        pitch: pitch,
      ),
      animation: CameraAnimation.ease(duration: duration),
    );
  }

  @override
  Offset? toScreenLocation(LatLng point) {
    try {
      return controller.toScreenLocation(
        Geographic(lon: point.longitude, lat: point.latitude),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> fitBounds(
    GeoBounds bounds, {
    EdgeInsets padding = const EdgeInsets.all(48),
    double maxZoom = 16.5,
  }) {
    return controller.animateCamera(
      CameraUpdate.bounds(
        GeoBox(
          west: bounds.west,
          south: bounds.south,
          east: bounds.east,
          north: bounds.north,
        ),
        padding: padding,
        maxZoom: maxZoom,
      ),
    );
  }

  @override
  Future<void> zoomBy(double delta) => moveTo(center, zoom + delta);

  @override
  Future<void> aplicarCapas(MapaCapasSnapshot snapshot) => onApplyLayers(snapshot);
}
