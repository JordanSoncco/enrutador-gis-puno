import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/core/grafo_vial_puno.dart';
import 'package:flutter_app/features/pois/poi_model.dart';
import 'package:flutter_app/features/pois/poi_repository.dart';
import 'package:flutter_app/map/map_style_builder.dart';
import 'package:flutter_app/map/mapa_viewport_adapter.dart';
import 'package:flutter_app/models/esquina_node.dart';
import 'package:flutter_app/ui/screens/mapa_puno_screen.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';

class _FakePoiRepo extends PoiRepository {
  final List<PoiPlace> items;
  _FakePoiRepo(this.items);

  @override
  bool get estaInicializado => true;

  @override
  Future<void> inicializar({String? dbPathOverride}) async {}

  @override
  Future<List<PoiPlace>> buscar({
    String query = '',
    PoiCategoria? categoria,
    int limit = 25,
    LatLng? puntoReferencia,
  }) async {
    final q = query.trim().toLowerCase();
    return items
        .where((p) {
          if (categoria != null && p.category != categoria) return false;
          if (q.isEmpty) return true;
          return p.name.toLowerCase().contains(q) || p.address.toLowerCase().contains(q);
        })
        .take(limit)
        .toList();
  }

  @override
  Future<List<PoiPlace>> consultarEnLimites(
    GeoBounds bounds, {
    PoiCategoria? categoria,
    int minImportance = 1,
    int limit = 150,
  }) async =>
      items
          .where((p) =>
              bounds.contains(p.punto) &&
              (categoria == null || p.category == categoria))
          .take(limit)
          .toList();

  @override
  Future<PoiPlace?> buscarMasCercano(
    LatLng punto, {
    double radioMetros = 45.0,
    PoiCategoria? categoria,
  }) async =>
      null;

  @override
  Future<void> cerrar() async {}
}

const String _redMultiCiudadHighlight = '''
{
  "type": "FeatureCollection",
  "features": [
    {"type":"Feature","properties":{"id":1,"nombre":"Plaza Azángaro","poi":true},"geometry":{"type":"Point","coordinates":[-70.1955,-14.9090]}},
    {"type":"Feature","properties":{"id":2,"nombre":"Cruce Vilcapaza Norte"},"geometry":{"type":"Point","coordinates":[-70.1955,-14.9100]}},
    {"type":"Feature","properties":{"id":3,"nombre":"Cruce Vilcapaza Sur"},"geometry":{"type":"Point","coordinates":[-70.1955,-14.9110]}},
    {"type":"Feature","properties":{"id":10,"nombre":"Juliaca Centro","poi":true},"geometry":{"type":"Point","coordinates":[-70.1355,-15.4930]}},
    {"type":"Feature","properties":{"id":11,"nombre":"Cruce Vilcapaza Juliaca"},"geometry":{"type":"Point","coordinates":[-70.1355,-15.4940]}},
    {"type":"Feature","properties":{"id":20,"nombre":"Parque Pino","poi":true},"geometry":{"type":"Point","coordinates":[-70.0219,-15.8385]}},
    {"type":"Feature","properties":{"id":21,"nombre":"Jr. Lima Cuadra 2"},"geometry":{"type":"Point","coordinates":[-70.0205,-15.8385]}},
    {"type":"Feature","properties":{"id":22,"nombre":"Jr. Lima Cuadra 3"},"geometry":{"type":"Point","coordinates":[-70.0191,-15.8385]}},
    {"type":"Feature","properties":{"origen":1,"destino":2,"jiron":"Jr. Vilcapaza","metros":112},"geometry":{"type":"LineString","coordinates":[[-70.1955,-14.9090],[-70.1955,-14.9100]]}},
    {"type":"Feature","properties":{"origen":2,"destino":3,"jiron":"Jr. Vilcapaza","metros":115},"geometry":{"type":"LineString","coordinates":[[-70.1955,-14.9100],[-70.1955,-14.9110]]}},
    {"type":"Feature","properties":{"origen":10,"destino":11,"jiron":"Jr. Vilcapaza","metros":120},"geometry":{"type":"LineString","coordinates":[[-70.1355,-15.4930],[-70.1355,-15.4940]]}},
    {"type":"Feature","properties":{"origen":20,"destino":21,"jiron":"Jr. Lima","metros":150},"geometry":{"type":"LineString","coordinates":[[-70.0219,-15.8385],[-70.0205,-15.8385]]}},
    {"type":"Feature","properties":{"origen":21,"destino":22,"jiron":"Jr. Lima","metros":155},"geometry":{"type":"LineString","coordinates":[[-70.0205,-15.8385],[-70.0191,-15.8385]]}}
  ]
}
''';

void main() {
  test('obtenerResaltadoJironAsync separa cluster de Azángaro vs Juliaca y reporta cuadras/límites', () async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_redMultiCiudadHighlight, esCatastro: false);
    addTearDown(grafo.dispose);

    final resAz = await grafo.obtenerResaltadoJironAsync(
      'Jr. Vilcapaza',
      puntoReferencia: const LatLng(-14.9095, -70.1955),
    );
    expect(resAz, isNotNull);
    expect(resAz!.cuadras, 2);
    expect(resAz.tieneGeometriaLineal, isTrue);
    expect(resAz.limites, isNotNull);
    expect(resAz.puntoAncla.latitude, closeTo(-14.910, 0.005));
    expect(resAz.geoJsonLineas, contains('-14.9'));
    expect(resAz.geoJsonLineas, isNot(contains('-15.4')));
    expect(resAz.subtitulo, contains('2 cuadras'));
    expect(resAz.subtitulo, contains('Habilitada'));

    final resJu = await grafo.obtenerResaltadoJironAsync(
      'Jr. Vilcapaza',
      puntoReferencia: const LatLng(-15.4932, -70.1355),
    );
    expect(resJu, isNotNull);
    expect(resJu!.cuadras, 1);
    expect(resJu.puntoAncla.latitude, closeTo(-15.4935, 0.005));
    expect(resJu.geoJsonLineas, contains('-15.4'));
    expect(resJu.geoJsonLineas, isNot(contains('-14.9')));

    grafo.alternarBloqueoJiron('Jr. Vilcapaza', true);
    final resBloq = await grafo.obtenerResaltadoJironAsync(
      'Jr. Vilcapaza',
      puntoReferencia: const LatLng(-14.9095, -70.1955),
    );
    expect(resBloq!.tieneBloqueos, isTrue);
    expect(resBloq.subtitulo, contains('Cerrada al tránsito'));
  });

  test('MapStyleBuilder.construirMarcadoresGeoJson emite search_pin solo cuando puntoResaltado != null', () {
    const esquinas = <int, EsquinaNode>{};
    final sinPin = MapStyleBuilder.construirMarcadoresGeoJson(
      esquinas: esquinas,
      origenSeleccionado: null,
      entregasSeleccionadas: const [],
      ordenEntregas: const [],
      inalcanzables: const [],
      esquinasBloqueadas: const {},
    );
    expect((sinPin['features'] as List), isEmpty);

    final conPin = MapStyleBuilder.construirMarcadoresGeoJson(
      esquinas: esquinas,
      origenSeleccionado: null,
      entregasSeleccionadas: const [],
      ordenEntregas: const [],
      inalcanzables: const [],
      esquinasBloqueadas: const {},
      puntoResaltado: const LatLng(-15.8385, -70.0205),
    );
    final feats = conPin['features'] as List;
    expect(feats.length, 1);
    final props = (feats.first as Map)['properties'] as Map;
    expect(props['kind'], 'search_pin');
    expect(props['color'], '#f59e0b');
  });

  testWidgets('Buscar y seleccionar un jirón resalta la vía en GeoJSON, hace fitBounds, abre PoiCalloutCard y limpia al cerrar', (tester) async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_redMultiCiudadHighlight, esCatastro: false);
    addTearDown(grafo.dispose);
    final repo = _FakePoiRepo(const []);

    FakeMapaViewportController? fakeCtrl;

    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: MapaPunoScreen(
          mostrarTeselas: false,
          grafoExterno: grafo,
          poiRepository: repo,
          viewportBuilder: ({
            required context,
            required esOscuro,
            estiloMapa,
            required centroInicial,
            required zoomInicial,
            required minZoom,
            required maxZoom,
            required maxBounds,
            required capas,
            required onControllerReady,
            required onTap,
            required onSecondaryOrLongTap,
            required onCameraChanged,
            onOrientationChanged,
            onHover,
            mapOverlayBuilder,
          }) {
            return fakeMapaViewportBuilder(
              context: context,
              esOscuro: esOscuro,
              estiloMapa: estiloMapa,
              centroInicial: centroInicial,
              zoomInicial: zoomInicial,
              minZoom: minZoom,
              maxZoom: maxZoom,
              maxBounds: maxBounds,
              capas: capas,
              onControllerReady: (c) {
                fakeCtrl = c as FakeMapaViewportController;
                onControllerReady(c);
              },
              onTap: onTap,
              onSecondaryOrLongTap: onSecondaryOrLongTap,
              onCameraChanged: onCameraChanged,
              onOrientationChanged: onOrientationChanged,
              onHover: onHover,
              mapOverlayBuilder: mapOverlayBuilder,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(fakeCtrl, isNotNull);

    // Abrir buscador y escribir "Jr. Lima"
    await tester.tap(find.byKey(const Key('btn_buscar_exploracion')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Lima');
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();

    expect(find.text('Jr. Lima'), findsOneWidget);
    await tester.tap(find.text('Jr. Lima'));
    await tester.pumpAndSettle();

    // Verifica resaltado lineal GeoJSON + search_pin + fitBounds + PoiCalloutCard
    final snap = fakeCtrl!.ultimaInstantanea!;
    final hlDecoded = jsonDecode(snap.resaltadoBusquedaGeoJson) as Map<String, dynamic>;
    final hlFeats = hlDecoded['features'] as List;
    expect(hlFeats.length, 2);
    expect(fakeCtrl!.fitBoundsCalls, greaterThanOrEqualTo(1));
    expect(fakeCtrl!.ultimoFitBounds, isNotNull);

    final mFeats = (snap.marcadoresGeoJson['features'] as List).cast<Map>();
    expect(mFeats.any((f) => (f['properties'] as Map)['kind'] == 'search_pin'), isTrue);

    expect(find.text('Jr. Lima'), findsOneWidget);
    expect(find.text('Jirón / Avenida'), findsOneWidget);
    expect(find.byKey(const Key('poi_callout_como_llegar')), findsOneWidget);
    expect(find.byKey(const Key('poi_callout_iniciar')), findsOneWidget);

    // Cerrar con × limpia tanto el resaltado lineal como el search_pin
    await tester.tap(find.byKey(const Key('poi_callout_close')));
    await tester.pumpAndSettle();

    final snapAfter = fakeCtrl!.ultimaInstantanea!;
    final hlAfter = jsonDecode(snapAfter.resaltadoBusquedaGeoJson) as Map<String, dynamic>;
    expect((hlAfter['features'] as List), isEmpty);
    final mAfter = (snapAfter.marcadoresGeoJson['features'] as List).cast<Map>();
    expect(mAfter.any((f) => (f['properties'] as Map)['kind'] == 'search_pin'), isFalse);
    expect(find.text('Jirón / Avenida'), findsNothing);
  });

  testWidgets('Tocar una calle directamente en modo Exploración la resalta en ámbar y abre PoiCalloutCard', (tester) async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_redMultiCiudadHighlight, esCatastro: false);
    addTearDown(grafo.dispose);
    final repo = _FakePoiRepo(const []);

    FakeMapaViewportController? fakeCtrl;

    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: MapaPunoScreen(
          mostrarTeselas: false,
          grafoExterno: grafo,
          poiRepository: repo,
          viewportBuilder: ({
            required context,
            required esOscuro,
            estiloMapa,
            required centroInicial,
            required zoomInicial,
            required minZoom,
            required maxZoom,
            required maxBounds,
            required capas,
            required onControllerReady,
            required onTap,
            required onSecondaryOrLongTap,
            required onCameraChanged,
            onOrientationChanged,
            onHover,
            mapOverlayBuilder,
          }) {
            return fakeMapaViewportBuilder(
              context: context,
              esOscuro: esOscuro,
              estiloMapa: estiloMapa,
              centroInicial: centroInicial,
              zoomInicial: zoomInicial,
              minZoom: minZoom,
              maxZoom: maxZoom,
              maxBounds: maxBounds,
              capas: capas,
              onControllerReady: (c) {
                fakeCtrl = c as FakeMapaViewportController;
                onControllerReady(c);
              },
              onTap: onTap,
              onSecondaryOrLongTap: onSecondaryOrLongTap,
              onCameraChanged: onCameraChanged,
              onOrientationChanged: onOrientationChanged,
              onHover: onHover,
              mapOverlayBuilder: mapOverlayBuilder,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // El centro inicial (-15.8385, -70.0219) está sobre Jr. Lima
    await tester.tap(find.byKey(const Key('fake_map_viewport')));
    await tester.pumpAndSettle();

    final snap = fakeCtrl!.ultimaInstantanea!;
    final hlDecoded = jsonDecode(snap.resaltadoBusquedaGeoJson) as Map<String, dynamic>;
    expect((hlDecoded['features'] as List).length, 2);
    expect(find.text('Jr. Lima'), findsOneWidget);
    expect(find.text('Jirón / Avenida'), findsOneWidget);

    // Un segundo toque en mapa limpia el resaltado y cierra el callout
    await tester.tap(find.byKey(const Key('fake_map_viewport')));
    await tester.pumpAndSettle();

    final snapClear = fakeCtrl!.ultimaInstantanea!;
    final hlClear = jsonDecode(snapClear.resaltadoBusquedaGeoJson) as Map<String, dynamic>;
    expect((hlClear['features'] as List), isEmpty);
    expect(find.text('Jr. Lima'), findsNothing);
  });

  testWidgets('Buscar y seleccionar una ciudad/lugar coloca search_pin y abre PoiCalloutCard', (tester) async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_redMultiCiudadHighlight, esCatastro: false);
    addTearDown(grafo.dispose);
    final repo = _FakePoiRepo(const []);

    FakeMapaViewportController? fakeCtrl;

    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: MapaPunoScreen(
          mostrarTeselas: false,
          grafoExterno: grafo,
          poiRepository: repo,
          viewportBuilder: ({
            required context,
            required esOscuro,
            estiloMapa,
            required centroInicial,
            required zoomInicial,
            required minZoom,
            required maxZoom,
            required maxBounds,
            required capas,
            required onControllerReady,
            required onTap,
            required onSecondaryOrLongTap,
            required onCameraChanged,
            onOrientationChanged,
            onHover,
            mapOverlayBuilder,
          }) {
            return fakeMapaViewportBuilder(
              context: context,
              esOscuro: esOscuro,
              estiloMapa: estiloMapa,
              centroInicial: centroInicial,
              zoomInicial: zoomInicial,
              minZoom: minZoom,
              maxZoom: maxZoom,
              maxBounds: maxBounds,
              capas: capas,
              onControllerReady: (c) {
                fakeCtrl = c as FakeMapaViewportController;
                onControllerReady(c);
              },
              onTap: onTap,
              onSecondaryOrLongTap: onSecondaryOrLongTap,
              onCameraChanged: onCameraChanged,
              onOrientationChanged: onOrientationChanged,
              onHover: onHover,
              mapOverlayBuilder: mapOverlayBuilder,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('btn_buscar_exploracion')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Azángaro');
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();

    expect(find.text('Plaza Azángaro'), findsOneWidget);
    await tester.tap(find.text('Plaza Azángaro'));
    await tester.pumpAndSettle();

    final snap = fakeCtrl!.ultimaInstantanea!;
    final mFeats = (snap.marcadoresGeoJson['features'] as List).cast<Map>();
    expect(mFeats.any((f) => (f['properties'] as Map)['kind'] == 'search_pin'), isTrue);
    expect(find.text('Plaza Azángaro'), findsOneWidget);
    expect(find.text('Ciudad / Lugar'), findsOneWidget);
  });
}
