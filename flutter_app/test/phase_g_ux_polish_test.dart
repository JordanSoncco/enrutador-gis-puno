import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/core/grafo_vial_puno.dart';
import 'package:flutter_app/features/pois/poi_image_cache_service.dart';
import 'package:flutter_app/features/pois/poi_model.dart';
import 'package:flutter_app/features/pois/poi_repository.dart';
import 'package:flutter_app/map/map_sprite_generator.dart';
import 'package:flutter_app/map/map_style_builder.dart';
import 'package:flutter_app/map/mapa_viewport_adapter.dart';
import 'package:flutter_app/ui/screens/mapa_puno_screen.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';
import 'package:flutter_app/ui/widgets/poi_callout_card.dart';

class _HttpMockClient extends http.BaseClient {
  final Future<http.Response> Function(http.BaseRequest req) onSend;

  _HttpMockClient(this.onSend);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final resp = await onSend(request);
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable([resp.bodyBytes]),
      resp.statusCode,
      headers: resp.headers,
    );
  }
}

void main() {
  test('PoiPlace mapea las 14 categorias de sprite HD declaradas en MapSpriteGenerator sin colisiones', () {
    const casos = <(PoiPlace, String)>[
      (PoiPlace(id: 1, osmId: '1', name: 'H', category: PoiCategoria.hospital, lat: -15.8, lon: -70.0), 'poi_hospital'),
      (PoiPlace(id: 2, osmId: '2', name: 'F', category: PoiCategoria.farmacia, lat: -15.8, lon: -70.0), 'poi_farmacia'),
      (PoiPlace(id: 3, osmId: '3', name: 'R', category: PoiCategoria.restaurante, lat: -15.8, lon: -70.0), 'poi_restaurante'),
      (PoiPlace(id: 4, osmId: '4', name: 'M', category: PoiCategoria.mercado, lat: -15.8, lon: -70.0), 'poi_mercado'),
      (PoiPlace(id: 5, osmId: '5', name: 'U', category: PoiCategoria.universidad, lat: -15.8, lon: -70.0), 'poi_universidad'),
      (PoiPlace(id: 14, osmId: '14', name: 'C', category: PoiCategoria.colegio, lat: -15.8, lon: -70.0), 'poi_colegio'),
      (PoiPlace(id: 6, osmId: '6', name: 'B', category: PoiCategoria.servicio, subcategory: 'bank', lat: -15.8, lon: -70.0), 'poi_banco'),
      (PoiPlace(id: 7, osmId: '7', name: 'G', category: PoiCategoria.grifo, lat: -15.8, lon: -70.0), 'poi_grifo'),
      (PoiPlace(id: 8, osmId: '8', name: 'Ho', category: PoiCategoria.turismo, subcategory: 'hotel', lat: -15.8, lon: -70.0), 'poi_hotel'),
      (PoiPlace(id: 9, osmId: '9', name: 'T', category: PoiCategoria.transporte, lat: -15.8, lon: -70.0), 'poi_transporte'),
      (PoiPlace(id: 10, osmId: '10', name: 'P', category: PoiCategoria.plaza, lat: -15.8, lon: -70.0), 'poi_parque'),
      (PoiPlace(id: 11, osmId: '11', name: 'Po', category: PoiCategoria.servicio, subcategory: 'police', lat: -15.8, lon: -70.0), 'poi_policia'),
      (PoiPlace(id: 12, osmId: '12', name: 'Tu', category: PoiCategoria.turismo, subcategory: 'museum', lat: -15.8, lon: -70.0), 'poi_turismo'),
      (PoiPlace(id: 13, osmId: '13', name: 'S', category: PoiCategoria.servicio, lat: -15.8, lon: -70.0), 'poi_default'),
    ];
    for (final (poi, expected) in casos) {
      expect(poi.spriteIconId, expected);
      expect(MapSpriteGenerator.categoriasPoi.containsKey(expected), isTrue);
    }

    // Verificar diferenciación explícita entre mercado, universidad y colegio
    final sprMercado = MapSpriteGenerator.categoriasPoi['poi_mercado']!;
    final sprUni = MapSpriteGenerator.categoriasPoi['poi_universidad']!;
    final sprColegio = MapSpriteGenerator.categoriasPoi['poi_colegio']!;
    expect(sprMercado.color, isNot(equals(sprColegio.color)));
    expect(sprMercado.icon, isNot(equals(sprColegio.icon)));
    expect(sprUni.color, isNot(equals(sprColegio.color)));
    expect(sprUni.icon, isNot(equals(sprColegio.icon)));

    // Verificar formateo legible sin exponer nombres técnicos internos
    expect(GrafoVialPuno.formatearNombreParada(preferido: 'Esquina 7065', nombreCalle: 'Jr. Puno'), 'Jr. Puno');
    expect(GrafoVialPuno.formatearNombreParada(preferido: 'Intersección #200000', nombreCalle: 'Vía Local Puno'), 'Ubicación en el mapa');
    expect(GrafoVialPuno.formatearNombreParada(preferido: 'Intersección #200000', nombreCalle: 'Vía local'), 'Ubicación en el mapa');
    expect(GrafoVialPuno.sanitizarNombreVia('Vía Local Puno'), 'Vía local');
    expect(GrafoVialPuno.formatearNombreParada(preferido: 'Cetpro Azangaro', nombreCalle: 'Jr. Puno'), 'Cetpro Azangaro');

    final gj = MapStyleBuilder.construirPoisGeoJson([casos.first.$1]);
    final feats = gj['features'] as List;
    final props = (feats.first as Map)['properties'] as Map;
    expect(props['icon_id'], 'poi_hospital');
  });

  test('Estilos Organic Maps: satelite maxzoom=17 y oscuro alto contraste validos', () {
    final sat = jsonDecode(File('assets/styles/puno_vector_satellite.json').readAsStringSync()) as Map<String, dynamic>;
    final esri = (sat['sources'] as Map)['esri_satellite'] as Map;
    expect(esri['maxzoom'], 17);
    expect(esri['tileSize'], 256);

    final darkText = File('assets/styles/puno_vector_dark.json').readAsStringSync();
    final dark = jsonDecode(darkText) as Map<String, dynamic>;
    final layers = (dark['layers'] as List).cast<Map<String, dynamic>>();
    expect(layers.any((l) => l['id'] == 'background' && (l['paint'] as Map)['background-color'] == '#181A1F'), isTrue);
    expect(layers.any((l) => l['id'] == 'osm_road_major' && (l['paint'] as Map)['line-color'] == '#7D654A'), isTrue);
    expect(layers.any((l) => l['id'] == 'osm_road_highway' && (l['paint'] as Map)['line-color'] == '#9B7B52'), isTrue);
    expect(layers.any((l) => l['id'] == 'osm_road_oneway_arrows'), isFalse);
  });

  test('PoiImageCacheService evita HTTP en negocios sin wiki/curado y envia User-Agent obligatorio en emblematicos', () async {
    final tmp = Directory.systemTemp.createTempSync('punomaps_g_img_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    int calls = 0;
    String? capturedUa;
    final svc = PoiImageCacheService(
      cacheDirOverride: tmp,
      client: _HttpMockClient((req) async {
        calls++;
        capturedUa = req.headers['User-Agent'];
        if (req.url.host.contains('wikipedia.org')) {
          return http.Response(
            jsonEncode({
              'thumbnail': {'source': 'https://upload.wikimedia.org/thumb/unap.jpg'},
            }),
            200,
          );
        }
        return http.Response.bytes(List<int>.filled(400, 0xCC), 200);
      }),
    );

    const bodegaComun = PoiPlace(
      id: 5001,
      osmId: 'n/5001',
      name: 'Bodega Doña Maria',
      category: PoiCategoria.mercado,
      lat: -15.841,
      lon: -70.025,
      importance: 5,
    );
    expect(svc.puedeTenerFoto(bodegaComun), isFalse);
    expect(await svc.obtenerMiniatura(bodegaComun), isNull);
    expect(calls, 0);

    const plazaPuno = PoiPlace(
      id: 5002,
      osmId: 'w/5002',
      name: 'Plaza de Armas',
      category: PoiCategoria.plaza,
      lat: -15.8402,
      lon: -70.0280,
      importance: 5,
    );
    expect(svc.puedeTenerFoto(plazaPuno), isTrue);
    final foto = await svc.obtenerMiniatura(plazaPuno);
    expect(foto, isNotNull);
    expect(calls, 2);
    expect(capturedUa, contains('EnrutadorPunoApp/1.0'));
  });

  testWidgets('Inicio en Exploracion oculta selectores/Modo Repartidor, los aloja en Menu (☰) y Callout se oculta fuera de pantalla', (tester) async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(
      '{"type":"FeatureCollection","features":['
      '{"type":"Feature","properties":{"id":1,"nombre":"Parque Pino"},"geometry":{"type":"Point","coordinates":[-70.0219,-15.8385]}},'
      '{"type":"Feature","properties":{"id":2,"nombre":"Cruce Lima"},"geometry":{"type":"Point","coordinates":[-70.0200,-15.8385]}},'
      '{"type":"Feature","properties":{"origen":1,"destino":2,"jiron":"Jr. Lima","oneway":"yes"},"geometry":{"type":"LineString","coordinates":[[-70.0219,-15.8385],[-70.0200,-15.8385]]}}'
      ']}',
      esCatastro: false,
    );
    await grafo.refrescarOnewayBboxAsync(GeoBounds.punoRegion, habilitar: true);
    expect(grafo.onewayGeoJson, contains('Jr. Lima'));

    final repo = PoiRepository();
    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: MapaPunoScreen(
          mostrarTeselas: false,
          grafoExterno: grafo,
          poiRepository: repo,
          viewportBuilder: fakeMapaViewportBuilder,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Pantalla de inicio ultra-limpia
    expect(find.byKey(const Key('btn_buscar_exploracion')), findsOneWidget);
    expect(find.byKey(const Key('btn_modo_repartidor')), findsOneWidget);
    expect(find.byKey(const Key('btn_menu_principal')), findsOneWidget);
    expect(find.text('Elige tu destino'), findsNothing);
    expect(find.text('Modo Repartidor (Múltiples Paradas)'), findsNothing);
    expect(find.text('Auto'), findsNothing);

    // Tocar boton dedicado Reparto abre Modo Repartidor
    await tester.tap(find.byKey(const Key('btn_modo_repartidor')));
    await tester.pumpAndSettle();
    expect(find.text('Modo Repartidor (Múltiples Paradas)'), findsOneWidget);

    grafo.dispose();
  });

  testWidgets('Menu (☰) tambien permite alternar Modo Repartidor', (tester) async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(
      '{"type":"FeatureCollection","features":['
      '{"type":"Feature","properties":{"id":1,"nombre":"Parque Pino"},"geometry":{"type":"Point","coordinates":[-70.0219,-15.8385]}},'
      '{"type":"Feature","properties":{"id":2,"nombre":"Cruce Lima"},"geometry":{"type":"Point","coordinates":[-70.0200,-15.8385]}},'
      '{"type":"Feature","properties":{"origen":1,"destino":2,"jiron":"Jr. Lima","oneway":"yes"},"geometry":{"type":"LineString","coordinates":[[-70.0219,-15.8385],[-70.0200,-15.8385]]}}'
      ']}',
      esCatastro: false,
    );

    final repo = PoiRepository();
    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: MapaPunoScreen(
          mostrarTeselas: false,
          grafoExterno: grafo,
          poiRepository: repo,
          viewportBuilder: fakeMapaViewportBuilder,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Abrir Menu (☰) revela Modo Repartidor
    await tester.tap(find.byKey(const Key('btn_menu_principal')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('menu_switch_repartidor')), findsOneWidget);
    await tester.tap(find.byKey(const Key('menu_switch_repartidor')));
    await tester.pumpAndSettle();
    expect(find.text('Modo Repartidor (Múltiples Paradas)'), findsOneWidget);

    grafo.dispose();
  });

  testWidgets('PoiCalloutCard es compacto sin caja vacia y se oculta si sale fuera del viewport', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('punomaps_g_card_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final img = PoiImageCacheService(cacheDirOverride: tmp);
    const poi = PoiPlace(
      id: 601,
      osmId: 'n/601',
      name: 'Farmacia Central',
      category: PoiCategoria.farmacia,
      lat: -15.84,
      lon: -70.02,
      address: 'Jr. Tacna 120',
    );

    Offset proyectado = const Offset(200, 300);
    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: Scaffold(
          body: Stack(
            children: [
              PoiCalloutCard(
                poi: poi,
                imageCache: img,
                projectToScreen: (_) => proyectado,
                viewportSize: const Size(400, 760),
                onCerrar: () {},
                onComoLlegar: () {},
                onIniciar: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Farmacia Central'), findsOneWidget);
    expect(find.byKey(const Key('poi_callout_como_llegar')), findsOneWidget);

    // Al mover el mapa de modo que el lugar salga hacia el borde/fuera del viewport, no flota pegado en pantalla
    proyectado = const Offset(200, 820);
    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: Scaffold(
          body: Stack(
            children: [
              PoiCalloutCard(
                poi: poi,
                imageCache: img,
                projectToScreen: (_) => proyectado,
                viewportSize: const Size(400, 760),
                onCerrar: () {},
                onComoLlegar: () {},
                onIniciar: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Farmacia Central'), findsNothing);
  });
}
