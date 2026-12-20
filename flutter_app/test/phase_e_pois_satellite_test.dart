import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/features/pois/poi_image_cache_service.dart';
import 'package:flutter_app/features/pois/poi_model.dart';
import 'package:flutter_app/features/pois/poi_repository.dart';
import 'package:flutter_app/map/map_style_builder.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';
import 'package:flutter_app/ui/widgets/poi_callout_card.dart';

class _FakeHttpClient extends http.BaseClient {
  final Future<http.Response> Function(http.BaseRequest request) handler;

  _FakeHttpClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final resp = await handler(request);
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable([resp.bodyBytes]),
      resp.statusCode,
      headers: resp.headers,
    );
  }
}

void main() {
  test('PoiRepository abre puno_pois.db y ejecuta busqueda FTS5, categoria y bounds', () async {
    final dbFile = File('assets/data/puno_pois.db');
    expect(dbFile.existsSync(), isTrue);
    expect(dbFile.lengthSync(), lessThan(5 * 1024 * 1024));

    final repo = PoiRepository();
    await repo.inicializar(dbPathOverride: dbFile.absolute.path);
    expect(repo.estaInicializado, isTrue);

    final plazas = await repo.buscar(query: 'armas', categoria: PoiCategoria.plaza, limit: 10);
    expect(plazas, isNotEmpty);
    expect(plazas.first.name.toLowerCase(), contains('armas'));

    final mercados = await repo.buscar(categoria: PoiCategoria.mercado, limit: 10);
    expect(mercados, isNotEmpty);
    expect(mercados.every((p) => p.category == PoiCategoria.mercado), isTrue);

    final centroPuno = await repo.consultarEnLimites(
      const GeoBounds(south: -15.86, west: -70.05, north: -15.81, east: -70.00),
      limit: 30,
    );
    expect(centroPuno, isNotEmpty);

    final capachica = await repo.buscar(query: 'Paradero Capachica', limit: 5);
    expect(capachica.any((p) => p.name == 'Paradero a Capachica'), isTrue);
    expect(capachica.any((p) => p.name == 'Bus to Capachica'), isFalse);

    await repo.cerrar();
  });

  test('PoiImageCacheService falla silencioso offline y cachea miniatura online desde Wikimedia', () async {
    final tempDir = Directory.systemTemp.createTempSync('punomaps_img_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    const poi = PoiPlace(
      id: 99,
      osmId: 'n/99',
      name: 'Plaza de Armas de Puno',
      category: PoiCategoria.plaza,
      lat: -15.8402,
      lon: -70.0279,
      wikimediaCommons: 'File:Plaza_Armas_Puno.jpg',
      importance: 5,
    );

    // Offline: devuelve null sin lanzar excepcion
    final offlineSvc = PoiImageCacheService(
      cacheDirOverride: tempDir,
      client: _FakeHttpClient((_) async => throw const SocketException('Sin internet')),
    );
    expect(await offlineSvc.obtenerMiniatura(poi), isNull);

    // Online con Wikimedia Commons mock: descarga y guarda en cache
    final fakeJpg = List<int>.filled(400, 0xAB);
    int httpCalls = 0;
    final onlineSvc = PoiImageCacheService(
      cacheDirOverride: tempDir,
      client: _FakeHttpClient((req) async {
        httpCalls++;
        if (req.url.host.contains('commons.wikimedia.org')) {
          return http.Response(
            jsonEncode({
              'query': {
                'pages': {
                  '1': {
                    'imageinfo': [
                      {'thumburl': 'https://upload.wikimedia.org/thumb/plaza.jpg'}
                    ],
                  },
                },
              },
            }),
            200,
          );
        }
        return http.Response.bytes(fakeJpg, 200);
      }),
    );

    final archivo1 = await onlineSvc.obtenerMiniatura(poi);
    expect(archivo1, isNotNull);
    expect(archivo1!.existsSync(), isTrue);
    expect(httpCalls, 2);

    // Segunda llamada usa disco sin repetir HTTP
    final archivo2 = await onlineSvc.obtenerMiniatura(poi);
    expect(archivo2?.path, archivo1.path);
    expect(httpCalls, 2);
  });

  test('Estilo satelite JSON es valido y MapStyleBuilder resuelve oscuro, claro y satelite', () async {
    final satFile = File('assets/styles/puno_vector_satellite.json');
    expect(satFile.existsSync(), isTrue);
    final decoded = jsonDecode(satFile.readAsStringSync()) as Map<String, dynamic>;
    final sources = decoded['sources'] as Map<String, dynamic>;
    expect(sources.containsKey('esri_satellite'), isTrue);
    expect(sources.containsKey('protomaps'), isTrue);
    final layers = (decoded['layers'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(layers.any((l) => l['id'] == 'esri_satellite_layer'), isTrue);
    expect((sources['esri_satellite'] as Map<String, dynamic>)['maxzoom'], 17);

    final satResolved = await MapStyleBuilder.cargarEstiloJson(
      estilo: EstiloMapa.satelite,
      rutaPmtilesLocal: 'C:/tmp/puno_base.pmtiles',
    );
    expect(satResolved, contains('esri_satellite'));
    expect(satResolved, contains('pmtiles://file:///C:/tmp/puno_base.pmtiles'));
  });

  testWidgets('PoiCalloutCard muestra datos offline y dispara Como llegar / Iniciar / Cerrar', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('punomaps_card_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final imgCache = PoiImageCacheService(
      cacheDirOverride: tempDir,
      client: _FakeHttpClient((_) async => throw const SocketException('Offline')),
    );
    final tick = ValueNotifier<int>(0);
    addTearDown(tick.dispose);

    const poi = PoiPlace(
      id: 7,
      osmId: 'n/7',
      name: 'Mercado Central de Puno',
      category: PoiCategoria.mercado,
      lat: -15.842,
      lon: -70.025,
      address: 'Jr. Tacna, Puno',
      importance: 5,
    );

    bool cerrarTocado = false;
    bool comoLlegarTocado = false;
    bool iniciarTocado = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: Scaffold(
          body: Stack(
            children: [
              PoiCalloutCard(
                poi: poi,
                imageCache: imgCache,
                repaintTick: tick,
                projectToScreen: (_) => const Offset(190, 380),
                viewportSize: const Size(400, 720),
                onCerrar: () => cerrarTocado = true,
                onComoLlegar: () => comoLlegarTocado = true,
                onIniciar: () => iniciarTocado = true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Mercado Central de Puno'), findsOneWidget);
    expect(find.text('Mercado'), findsOneWidget);

    await tester.tap(find.byKey(const Key('poi_callout_como_llegar')));
    await tester.tap(find.byKey(const Key('poi_callout_iniciar')));
    await tester.tap(find.byKey(const Key('poi_callout_close')));
    expect(comoLlegarTocado, isTrue);
    expect(iniciarTocado, isTrue);
    expect(cerrarTocado, isTrue);
  });
}
