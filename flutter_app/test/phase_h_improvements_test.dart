import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';
import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/core/grafo_vial_puno.dart';
import 'package:flutter_app/core/texto_utils.dart';
import 'package:flutter_app/features/pois/poi_image_cache_service.dart';
import 'package:flutter_app/features/pois/poi_model.dart';
import 'package:flutter_app/features/pois/poi_repository.dart';
import 'package:flutter_app/map/map_style_builder.dart';
import 'package:flutter_app/map/mapa_viewport_adapter.dart';
import 'package:flutter_app/ui/screens/buscador_puno_screen.dart';
import 'package:flutter_app/ui/screens/mapa_puno_screen.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';
import 'package:flutter_app/ui/widgets/panel_municipal.dart';

class _MockHttpClient extends http.BaseClient {
  final Future<http.Response> Function(http.BaseRequest req) onSend;

  _MockHttpClient(this.onSend);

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

class _FakePoiRepository extends PoiRepository {
  final List<PoiPlace> items;

  _FakePoiRepository(this.items);

  @override
  bool get estaInicializado => true;

  @override
  Future<void> inicializar({String? dbPathOverride}) async {}

  @override
  Future<List<PoiPlace>> buscar({
    String query = '',
    PoiCategoria? categoria,
    int limit = 40,
    LatLng? puntoReferencia,
  }) async {
    final cleanQ = normalizarTexto(query);
    var filtered = items.where((p) {
      if (categoria != null && p.category != categoria) return false;
      if (cleanQ.isEmpty) return true;
      return normalizarTexto(p.name).contains(cleanQ) ||
          normalizarTexto(p.address).contains(cleanQ) ||
          normalizarTexto(p.category.etiqueta).contains(cleanQ);
    }).toList();

    if (puntoReferencia != null) {
      if (cleanQ.isEmpty) {
        filtered.sort(
          (a, b) => distanciaHaversine(puntoReferencia, a.punto)
              .compareTo(distanciaHaversine(puntoReferencia, b.punto)),
        );
      } else {
        filtered = PoiRepository.ordenarPorRelevanciaYProximidad(
          filtered,
          query: query,
          puntoReferencia: puntoReferencia,
          limit: limit,
        );
      }
    }
    return filtered.take(limit).toList();
  }

  @override
  Future<List<PoiPlace>> consultarEnLimites(
    GeoBounds bounds, {
    PoiCategoria? categoria,
    int minImportance = 1,
    int limit = 140,
  }) async =>
      const [];

  @override
  Future<void> cerrar() async {}
}

const LatLng _azangaroRef = LatLng(-14.9096, -70.1956);
const LatLng _juliacaRef = LatLng(-15.4932, -70.1356);

const String _miniRedMultiCiudad = '''
{
  "type": "FeatureCollection",
  "features": [
    {"type": "Feature", "properties": {"id": 1, "nombre": "Plaza Azángaro", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.1956, -14.9096]}},
    {"type": "Feature", "properties": {"id": 2, "nombre": "Mercado Azángaro", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.1960, -14.9115]}},
    {"type": "Feature", "properties": {"id": 3, "nombre": "Plaza Juliaca", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.1356, -15.4932]}},
    {"type": "Feature", "properties": {"id": 4, "nombre": "Terminal Juliaca", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.1340, -15.4945]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 2, "jiron": "Jirón Vilcapaza", "metros": 210.0}, "geometry": {"type": "LineString", "coordinates": [[-70.1956, -14.9096], [-70.1960, -14.9115]]}},
    {"type": "Feature", "properties": {"origen": 3, "destino": 4, "jiron": "Jirón Vilcapaza", "metros": 240.0}, "geometry": {"type": "LineString", "coordinates": [[-70.1356, -15.4932], [-70.1340, -15.4945]]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 2, "jiron": "Av. Próceres", "metros": 250.0}, "geometry": {"type": "LineString", "coordinates": [[-70.1956, -14.9096], [-70.1960, -14.9115]]}}
  ]
}
''';

const String _miniRedReparto = '''
{
  "type": "FeatureCollection",
  "features": [
    {"type": "Feature", "properties": {"id": 1, "nombre": "Base Central", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0220, -15.8400]}},
    {"type": "Feature", "properties": {"id": 2, "nombre": "Entrega Uno", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0200, -15.8400]}},
    {"type": "Feature", "properties": {"id": 3, "nombre": "Entrega Dos", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0180, -15.8400]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 2, "jiron": "Jr. Uno", "metros": 220.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0220, -15.8400], [-70.0200, -15.8400]]}},
    {"type": "Feature", "properties": {"origen": 2, "destino": 3, "jiron": "Jr. Dos", "metros": 230.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0200, -15.8400], [-70.0180, -15.8400]]}},
    {"type": "Feature", "properties": {"origen": 3, "destino": 1, "jiron": "Av. Retorno Directo", "metros": 390.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0180, -15.8400], [-70.0220, -15.8400]]}}
  ]
}
''';

void main() {
  group('1. Buscador contextual por cercanía y jirones ocultos en vacío', () {
    test('PoiRepository.buscar re-rankea Vilcapaza priorizando Azángaro vs Juliaca según puntoReferencia', () async {
      final dbFile = File('assets/data/puno_pois.db');
      expect(dbFile.existsSync(), isTrue);

      final repo = PoiRepository();
      await repo.inicializar(dbPathOverride: dbFile.absolute.path);
      addTearDown(repo.cerrar);

      final enAzangaro = await repo.buscar(
        query: 'Vilcapaza',
        limit: 15,
        puntoReferencia: _azangaroRef,
      );
      expect(enAzangaro, isNotEmpty);
      // Los primeros resultados deben estar en Azángaro (< 2 km) y antes que Juliaca (~64 km) e Ilave (~147 km)
      final idxMercadoAz = enAzangaro.indexWhere(
        (p) => p.name.toLowerCase().contains('mercado') && p.address.toLowerCase().contains('azángaro'),
      );
      final idxMercadoJu = enAzangaro.indexWhere(
        (p) => p.name.toLowerCase().contains('mercado') && p.address.toLowerCase().contains('juliaca'),
      );
      expect(idxMercadoAz, greaterThanOrEqualTo(0));
      expect(idxMercadoAz, lessThan(3));
      if (idxMercadoJu >= 0) {
        expect(idxMercadoAz, lessThan(idxMercadoJu));
      }

      // Al buscar "Mercado Vilcapaza" desde Azángaro vs Juliaca se invierte el #1
      final mAz = await repo.buscar(
        query: 'Mercado Vilcapaza',
        limit: 5,
        puntoReferencia: _azangaroRef,
      );
      final mJu = await repo.buscar(
        query: 'Mercado Vilcapaza',
        limit: 5,
        puntoReferencia: _juliacaRef,
      );
      expect(mAz.first.address.toLowerCase(), contains('azángaro'));
      expect(mJu.first.address.toLowerCase(), contains('juliaca'));
    });

    test('GrafoVialPuno y SearchIndex C++20 priorizan el clúster más cercano para jirones multi-ciudad', () async {
      // A) Modo en memoria (mismo nombre "Jirón Vilcapaza" en Azángaro y Juliaca)
      final grafo = GrafoVialPuno();
      grafo.parsearGeoJsonEnMemoria(_miniRedMultiCiudad, esCatastro: false);

      final hitsAz = await grafo.buscarEnPunoAsync(
        'Vilcapaza',
        kindMask: 1,
        limit: 10,
        puntoReferencia: _azangaroRef,
      );
      expect(hitsAz.hits.length, 2);
      expect(hitsAz.hits.first.punto.latitude, closeTo(-14.9105, 0.01));

      final hitsJu = await grafo.buscarEnPunoAsync(
        'Vilcapaza',
        kindMask: 1,
        limit: 10,
        puntoReferencia: _juliacaRef,
      );
      expect(hitsJu.hits.length, 2);
      expect(hitsJu.hits.first.punto.latitude, closeTo(-15.4938, 0.01));

      final centroAz = await grafo.centroDeJironAsync('Jirón Vilcapaza', puntoReferencia: _azangaroRef);
      final centroJu = await grafo.centroDeJironAsync('Jirón Vilcapaza', puntoReferencia: _juliacaRef);
      expect(centroAz?.latitude, closeTo(-14.9105, 0.01));
      expect(centroJu?.latitude, closeTo(-15.4938, 0.01));
      grafo.dispose();

      // B) Motor C++20 nativo en Worker Isolate sobre puno_region_v2.prv2
      final client = RoutingEngineClient();
      await client.iniciar();
      addTearDown(client.dispose);
      final rutaPrv2 = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2') ??
          RoutingFfiRaw.resolverRutaArchivo('assets/data/puno_region_v2.prv2');
      expect(rutaPrv2, isNotNull);
      expect(await client.cargarBinario(rutaPrv2!), isTrue);

      final nativeAz = await client.buscarPrefijo(
        'Jirón Vilcapaza',
        kindMask: 1,
        limit: 8,
        puntoReferencia: _azangaroRef,
      );
      final nativeJu = await client.buscarPrefijo(
        'Jirón Vilcapaza',
        kindMask: 1,
        limit: 8,
        puntoReferencia: _juliacaRef,
      );
      expect(nativeAz?.hits, isNotEmpty);
      expect(nativeJu?.hits, isNotEmpty);
      expect(nativeAz!.hits.first.nombre.toLowerCase(), contains('azángaro'));
      expect(nativeJu!.hits.first.nombre.toLowerCase(), contains('juliaca'));
    });

    testWidgets('BuscadorPunoScreen oculta JIRONES Y AVENIDAS con query vacío y los muestra al buscar con distancia',
        (tester) async {
      final grafo = GrafoVialPuno();
      grafo.parsearGeoJsonEnMemoria(_miniRedMultiCiudad, esCatastro: false);
      final repo = _FakePoiRepository(const [
        PoiPlace(
          id: 101,
          osmId: 'n/101',
          name: 'Plaza de Armas',
          category: PoiCategoria.plaza,
          lat: -14.9096,
          lon: -70.1956,
          address: 'Azángaro',
          importance: 5,
        ),
        PoiPlace(
          id: 102,
          osmId: 'n/102',
          name: 'Mercado Municipal PEDRO VILCAPAZA',
          category: PoiCategoria.mercado,
          lat: -14.9118,
          lon: -70.1960,
          address: 'Azángaro',
          importance: 5,
        ),
        PoiPlace(
          id: 103,
          osmId: 'n/103',
          name: 'Mercado Pedro Vilcapaza',
          category: PoiCategoria.mercado,
          lat: -15.4849,
          lon: -70.1251,
          address: 'Juliaca',
          importance: 5,
        ),
      ]);
      addTearDown(grafo.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: PaletaOrganic.construirTemaOscuro(),
          home: BuscadorPunoScreen(
            grafo: grafo,
            poiRepository: repo,
            puntoReferencia: _azangaroRef,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Query vacío: NO muestra sección JIRONES Y AVENIDAS ni vuelca jirones
      expect(find.textContaining('JIRONES Y AVENIDAS'), findsNothing);
      expect(find.text('Av. Próceres'), findsNothing);
      expect(find.textContaining('LUGARES CERCANOS'), findsOneWidget);

      // Al escribir "Vilcapaza": aparecen los jirones ordenados por proximidad y distancias en subtítulo
      await tester.enterText(find.byType(TextField), 'Vilcapaza');
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();

      expect(find.textContaining('JIRONES Y AVENIDAS'), findsOneWidget);
      expect(find.text('Jirón Vilcapaza'), findsWidgets);
      expect(find.textContaining('Mercado • Azángaro •'), findsOneWidget);
      expect(find.textContaining('km'), findsWidgets);
    });

    testWidgets('PanelMunicipal oculta lista larga de jirones con filtro vacío y muestra solo bloqueados + guía',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: PaletaOrganic.construirTemaOscuro(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PanelMunicipal(
                esquinas: const {},
                calles: const [],
                jirones: const {'Jr. Lima', 'Jr. Puno', 'Jr. Tacna'},
                jironesBloqueados: const {'Jr. Lima'},
                esquinasBloqueadas: const {},
                callesBloqueadas: const {},
                herramientaActiva: HerramientaMunicipal.ninguna,
                onHerramientaChanged: (_) {},
                onToggleBloqueoCalle: (_, _, _) {},
                onToggleBloqueoEsquina: (_, _) {},
                onToggleBloqueoJiron: (_, _) {},
                onRestablecerBloqueos: () {},
                onCentrarJiron: (_) {},
                onBuscarJironesAsync: (q, _) async => const SearchBatchResult(
                  hits: [
                    SearchHit(
                      kind: SearchHitKind.jiron,
                      id: 10,
                      punto: LatLng(-15.84, -70.02),
                      aux: 4,
                      nombre: 'Jr. Tacna',
                      subtitulo: 'Jirón / Avenida',
                    ),
                  ],
                  queryUs: 12.0,
                ),
                actualizacionCatastroDisponible: false,
                versionCatastroLocal: 1,
                onAplicarActualizacionCatastro: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Con filtro vacío: solo muestra el bloqueado activo (Jr. Lima) + guía breve; NO Jr. Tacna ni Jr. Puno
      expect(find.text('Jr. Lima'), findsOneWidget);
      expect(find.text('Jr. Tacna'), findsNothing);
      expect(find.textContaining('Escribe el nombre de un jirón'), findsOneWidget);

      // Al escribir "Tacna": muestra resultados del B+Tree
      await tester.enterText(find.byType(TextField), 'Tacna');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.text('Jr. Tacna'), findsOneWidget);
    });
  });

  group('2. Imágenes en lugares turísticos de toda la Región Puno (fallback Wikipedia)', () {
    test('puedeTenerFoto habilita cualquier turismo/plaza regional y resuelve vía geosearch y search mock', () async {
      final tmpDir = Directory.systemTemp.createTempSync('punomaps_h_img_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final fakeJpg = List<int>.filled(420, 0xD8);
      final urlsSolicitadas = <Uri>[];
      final svc = PoiImageCacheService(
        cacheDirOverride: tmpDir,
        client: _MockHttpClient((req) async {
          urlsSolicitadas.add(req.url);
          if (req.url.host == 'es.wikipedia.org' && req.url.path == '/w/api.php') {
            final listParam = req.url.queryParameters['list'];
            if (listParam == 'geosearch') {
              final coord = req.url.queryParameters['gscoord'] ?? '';
              if (coord.startsWith('-15.99')) {
                return http.Response(
                  jsonEncode({
                    'query': {
                      'geosearch': [
                        {'title': 'Cutimbo', 'dist': 180.0, 'lat': -15.991, 'lon': -70.011},
                      ],
                    },
                  }),
                  200,
                );
              }
              return http.Response(jsonEncode({'query': {'geosearch': []}}), 200);
            }
            if (listParam == 'search') {
              final sr = req.url.queryParameters['srsearch'] ?? '';
              if (sr.toLowerCase().contains('molloco')) {
                return http.Response(
                  jsonEncode({
                    'query': {
                      'search': [
                        {'title': 'Chullpas de Molloco'},
                      ],
                    },
                  }),
                  200,
                );
              }
              // Resultado sin coincidencia de tokens -> debe ser rechazado
              return http.Response(
                jsonEncode({
                  'query': {
                    'search': [
                      {'title': 'Departamento de Lima'},
                    ],
                  },
                }),
                200,
              );
            }
          }
          if (req.url.host == 'es.wikipedia.org' && req.url.path.contains('/api/rest_v1/page/summary/')) {
            return http.Response(
              jsonEncode({
                'thumbnail': {'source': 'https://upload.wikimedia.org/thumb/regional.jpg'},
              }),
              200,
            );
          }
          if (req.url.host == 'upload.wikimedia.org') {
            return http.Response.bytes(fakeJpg, 200);
          }
          return http.Response('Not found', 404);
        }),
      );

      // 1) Cualquier turismo/plaza sin tags en SQLite puede tener foto; mercado común NO
      const poiGeosearch = PoiPlace(
        id: 8001,
        osmId: 'n/8001',
        name: 'Mirador Arqueológico Cutimbo',
        category: PoiCategoria.turismo,
        lat: -15.9910,
        lon: -70.0110,
        importance: 4,
      );
      const poiTextSearch = PoiPlace(
        id: 8002,
        osmId: 'n/8002',
        name: 'Chullpas de Molloco',
        category: PoiCategoria.turismo,
        lat: -16.0100,
        lon: -69.7200,
        importance: 4,
      );
      const poiSinMatch = PoiPlace(
        id: 8003,
        osmId: 'n/8003',
        name: 'Mirador Qeskapa Desconocido',
        category: PoiCategoria.turismo,
        lat: -15.7220,
        lon: -69.7870,
        importance: 3,
      );
      const tiendaComun = PoiPlace(
        id: 8004,
        osmId: 'n/8004',
        name: 'Abarrotes Don Pepe',
        category: PoiCategoria.mercado,
        lat: -14.9100,
        lon: -70.1950,
      );

      expect(svc.puedeTenerFoto(poiGeosearch), isTrue);
      expect(svc.puedeTenerFoto(poiTextSearch), isTrue);
      expect(svc.puedeTenerFoto(tiendaComun), isFalse);

      // Geosearch (< 400 m) -> summary -> descarga y cachea en disco
      final f1 = await svc.obtenerMiniatura(poiGeosearch);
      expect(f1, isNotNull);
      expect(f1!.existsSync(), isTrue);
      expect(urlsSolicitadas.any((u) => u.queryParameters['list'] == 'geosearch'), isTrue);

      // Fallback search ("Chullpas de Molloco Puno") -> alta coincidencia -> summary -> descarga
      final f2 = await svc.obtenerMiniatura(poiTextSearch);
      expect(f2, isNotNull);
      expect(f2!.existsSync(), isTrue);
      expect(urlsSolicitadas.any((u) => u.queryParameters['list'] == 'search'), isTrue);

      // Sin coincidencia válida de tokens -> devuelve null limpiamente
      final f3 = await svc.obtenerMiniatura(poiSinMatch);
      expect(f3, isNull);

      // Catálogo curado provincial (Tinajani en Melgar) resuelve directo sin geosearch
      const tinajani = PoiPlace(
        id: 8005,
        osmId: 'n/8005',
        name: 'Cañón de Tinajani',
        category: PoiCategoria.turismo,
        lat: -15.0202,
        lon: -70.5812,
      );
      final callsAntes = urlsSolicitadas.length;
      final f4 = await svc.obtenerMiniatura(tinajani);
      expect(f4, isNotNull);
      final nuevas = urlsSolicitadas.sublist(callsAntes);
      expect(nuevas.any((u) => u.path.contains('page/summary')), isTrue);
      expect(nuevas.any((u) => u.queryParameters['list'] == 'geosearch'), isFalse);

      // Manejo silencioso offline
      final offlineSvc = PoiImageCacheService(
        cacheDirOverride: tmpDir,
        client: _MockHttpClient((_) async => throw const SocketException('Sin internet')),
      );
      const sandiaPlaza = PoiPlace(
        id: 8006,
        osmId: 'n/8006',
        name: 'Plaza de Armas',
        category: PoiCategoria.plaza,
        lat: -14.3225,
        lon: -69.4658,
      );
      expect(offlineSvc.puedeTenerFoto(sandiaPlaza), isTrue);
      expect(await offlineSvc.obtenerMiniatura(sandiaPlaza), isNull);
    });
  });

  group('3. Modo Repartidor: ruta más corta de regreso al origen al entregar última parada', () {
    test('GrafoVialPuno guarda _origenInicialReparto, traza regreso con Dijkstra y MapStyleBuilder diferencia marcador O',
        () {
      final grafo = GrafoVialPuno();
      addTearDown(grafo.dispose);
      grafo.parsearGeoJsonEnMemoria(_miniRedReparto, esCatastro: false);
      grafo.cargarPreset(1, [2, 3]);

      expect(grafo.modoRepartidor, isTrue);
      expect(grafo.origenInicialReparto, 1);
      expect(grafo.enRutaRegresoOrigen, isFalse);

      // Entregar parada 2: origen actual se mueve a 2, pero origen inicial sigue siendo 1
      grafo.marcarParadaEntregada(2);
      expect(grafo.origenSeleccionado, 2);
      expect(grafo.origenInicialReparto, 1);
      expect(grafo.entregasSeleccionadas, [3]);
      expect(grafo.activarRutaRegresoAlOrigen(), isFalse); // todavía queda la parada 3

      // Entregar última parada (3): entregas queda vacía y activarRutaRegresoAlOrigen traza 3 -> 1
      grafo.marcarParadaEntregada(3);
      expect(grafo.origenSeleccionado, 3);
      expect(grafo.entregasSeleccionadas, isEmpty);

      final activado = grafo.activarRutaRegresoAlOrigen();
      expect(activado, isTrue);
      expect(grafo.enRutaRegresoOrigen, isTrue);
      expect(grafo.entregasSeleccionadas, [1]);
      expect(grafo.rutaResultado.camino, [3, 1]);
      expect(grafo.rutaResultado.distanciaTotal, closeTo(390.0, 1.0));

      // Marcador de regreso al origen inicial claramente diferenciado (return_origin / 'O')
      final geo = MapStyleBuilder.construirMarcadoresGeoJson(
        esquinas: grafo.esquinas,
        origenSeleccionado: grafo.origenSeleccionado,
        entregasSeleccionadas: grafo.entregasSeleccionadas,
        ordenEntregas: grafo.rutaResultado.ordenEntregas,
        inalcanzables: grafo.rutaResultado.inalcanzables,
        esquinasBloqueadas: grafo.esquinasBloqueadas,
        modoRepartidor: grafo.modoRepartidor,
        entregasCompletadas: grafo.entregasCompletadas,
        enRutaRegresoOrigen: grafo.enRutaRegresoOrigen,
        origenInicialReparto: grafo.origenInicialReparto,
      );
      final feats = (geo['features'] as List).cast<Map<String, dynamic>>();
      expect(
        feats.any((f) =>
            f['properties']['kind'] == 'return_origin' &&
            f['properties']['label'] == 'O' &&
            f['properties']['node_id'] == 1),
        isTrue,
      );

      // limpiarRuta limpia origenInicialReparto y enRutaRegresoOrigen
      grafo.limpiarRuta();
      expect(grafo.origenInicialReparto, isNull);
      expect(grafo.enRutaRegresoOrigen, isFalse);
    });

    testWidgets('MapaPunoScreen activa regreso al origen con distintivo e INICIO listo (desde Panel y desde HUD)',
        (tester) async {
      tester.view.physicalSize = const Size(420, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Caso A: completar última parada desde PanelConductor / NavigationHudOverlay
      final grafo = GrafoVialPuno();
      grafo.parsearGeoJsonEnMemoria(_miniRedReparto, esCatastro: false);
      grafo.cargarPreset(1, [2, 3]);
      final repo = _FakePoiRepository(const []);
      addTearDown(grafo.dispose);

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

      // Entregar primera parada desde PanelConductor
      await tester.tap(find.byTooltip('Marcar como entregada').first);
      await tester.pumpAndSettle();
      expect(grafo.enRutaRegresoOrigen, isFalse);

      // Limpiar SnackBar flotante para que no tape el botón INICIO en el test
      ScaffoldMessenger.of(tester.element(find.byType(MapaPunoScreen))).clearSnackBars();
      await tester.pumpAndSettle();

      // Iniciar navegación activa y entregar última parada desde NavigationHudOverlay
      await tester.tap(find.byKey(const Key('btn_iniciar_navegacion')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav_btn_entregada')), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav_btn_entregada')));
      await tester.pumpAndSettle();

      // Sale de navegación activa, traza ruta de regreso al origen 1, muestra distintivo y habilita INICIO
      expect(find.byKey(const Key('nav_btn_entregada')), findsNothing);
      expect(grafo.enRutaRegresoOrigen, isTrue);
      expect(grafo.entregasSeleccionadas, [1]);
      expect(find.byKey(const Key('badge_regreso_origen')), findsOneWidget);
      expect(find.text('Regreso al punto de partida'), findsOneWidget);
      expect(
        find.text('Todas las entregas completadas ✓ · Ruta más corta de regreso al origen'),
        findsOneWidget,
      );

      final btnInicio = tester.widget<ElevatedButton>(
        find.byKey(const Key('btn_iniciar_navegacion')),
      );
      expect(btnInicio.onPressed, isNotNull);
    });
  });

  group('4. Regresión: etiquetas por subcategoría, fotos Wikipedia sin falsos positivos, agua Polygon y UI comercial', () {
    test('PoiPlace.etiquetaVisible diferencia hoteles, iglesias, miradores y monumentos', () {
      const hotel = PoiPlace(
        id: 1008,
        osmId: 'n/1008',
        name: 'Hotel Tikas',
        category: PoiCategoria.turismo,
        subcategory: 'hotel',
        lat: -14.909,
        lon: -70.195,
      );
      const iglesia = PoiPlace(
        id: 1070,
        osmId: 'n/1070',
        name: 'Iglesia Virgen de Copacabana',
        category: PoiCategoria.turismo,
        subcategory: 'place_of_worship',
        lat: -14.915,
        lon: -70.196,
      );
      const mirador = PoiPlace(
        id: 165,
        osmId: 'n/165',
        name: 'Mirador Turistico de Azángaro',
        category: PoiCategoria.turismo,
        subcategory: 'viewpoint',
        lat: -14.916,
        lon: -70.197,
      );
      const monumento = PoiPlace(
        id: 49,
        osmId: 'n/49',
        name: 'Condor',
        category: PoiCategoria.turismo,
        subcategory: 'memorial',
        lat: -14.910,
        lon: -70.196,
      );

      expect(hotel.esAlojamiento, isTrue);
      expect(hotel.etiquetaVisible, 'Hotel');
      expect(iglesia.etiquetaVisible, 'Iglesia');
      expect(mirador.etiquetaVisible, 'Mirador');
      expect(monumento.etiquetaVisible, 'Monumento');
    });

    test('PoiImageCacheService rechaza alojamientos, artículos genéricos de ciudad y coordenadas lejanas', () async {
      final tmpDir = Directory.systemTemp.createTempSync('punomaps_reg_img_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      int httpCalls = 0;
      final svc = PoiImageCacheService(
        cacheDirOverride: tmpDir,
        client: _MockHttpClient((req) async {
          httpCalls++;
          final listParam = req.url.queryParameters['list'];
          if (listParam == 'geosearch') {
            return http.Response(
              jsonEncode({
                'query': {
                  'geosearch': [
                    {'title': 'Azángaro', 'dist': 60.0, 'lat': -14.9096, 'lon': -70.1956},
                  ],
                },
              }),
              200,
            );
          }
          if (listParam == 'search') {
            final sr = (req.url.queryParameters['srsearch'] ?? '').toLowerCase();
            if (sr.contains('copacabana')) {
              return http.Response(
                jsonEncode({
                  'query': {
                    'search': [
                      {'title': 'Copacabana (Bolivia)'},
                    ],
                  },
                }),
                200,
              );
            }
            if (sr.contains('mirador')) {
              return http.Response(
                jsonEncode({
                  'query': {
                    'search': [
                      {'title': 'Departamento de Puno'},
                    ],
                  },
                }),
                200,
              );
            }
            return http.Response(jsonEncode({'query': {'search': []}}), 200);
          }
          if (req.url.path.contains('/api/rest_v1/page/summary/')) {
            return http.Response(
              jsonEncode({
                'coordinates': {'lat': -16.1667, 'lon': -69.0833},
                'thumbnail': {'source': 'https://upload.wikimedia.org/thumb/wrong.jpg'},
              }),
              200,
            );
          }
          return http.Response('Not found', 404);
        }),
      );

      const hotelTikas = PoiPlace(
        id: 1008,
        osmId: 'n/1008',
        name: 'Hotel Tikas',
        category: PoiCategoria.turismo,
        subcategory: 'hotel',
        lat: -14.9092,
        lon: -70.1951,
      );
      const condor = PoiPlace(
        id: 49,
        osmId: 'n/49',
        name: 'Condor',
        category: PoiCategoria.turismo,
        subcategory: 'memorial',
        lat: -14.9099,
        lon: -70.1957,
      );
      const iglesiaCopacabana = PoiPlace(
        id: 1070,
        osmId: 'n/1070',
        name: 'Iglesia Virgen de Copacabana',
        category: PoiCategoria.turismo,
        subcategory: 'place_of_worship',
        lat: -14.9150,
        lon: -70.1960,
      );
      const miradorAzangaro = PoiPlace(
        id: 165,
        osmId: 'n/165',
        name: 'Mirador Turistico de Azángaro',
        category: PoiCategoria.turismo,
        subcategory: 'attraction',
        lat: -14.9165,
        lon: -70.1965,
      );

      expect(svc.puedeTenerFoto(hotelTikas), isFalse);
      expect(await svc.obtenerMiniatura(hotelTikas), isNull);
      expect(httpCalls, 0);

      expect(await svc.obtenerMiniatura(condor), isNull);
      expect(await svc.obtenerMiniatura(iglesiaCopacabana), isNull);
      expect(await svc.obtenerMiniatura(miradorAzangaro), isNull);
    });

    test('Estilos vectoriales claro y oscuro filtran water y peru_macro_water a Polygon', () {
      for (final path in [
        'assets/styles/puno_vector_light.json',
        'assets/styles/puno_vector_dark.json',
      ]) {
        final jsonMap = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
        final layers = (jsonMap['layers'] as List<dynamic>).cast<Map<String, dynamic>>();
        final water = layers.firstWhere((l) => l['id'] == 'water');
        final macroWater = layers.firstWhere((l) => l['id'] == 'peru_macro_water');
        final macroWaterLine = layers.firstWhere((l) => l['id'] == 'peru_macro_water_line');

        expect(water['filter'], ['==', ['geometry-type'], 'Polygon']);
        expect(macroWater['filter'], ['==', ['geometry-type'], 'Polygon']);
        expect(macroWaterLine['type'], 'line');
        expect(macroWaterLine['filter'], ['==', ['geometry-type'], 'LineString']);
      }
    });

    testWidgets('Modo Repartidor sin entregas muestra texto comercial sin SA + 2-opt ni 2..N', (tester) async {
      tester.view.physicalSize = const Size(420, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final grafo = GrafoVialPuno();
      grafo.parsearGeoJsonEnMemoria(_miniRedReparto, esCatastro: false);
      grafo.fijarModoRepartidor(true);
      final repo = _FakePoiRepository(const []);
      addTearDown(grafo.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: PaletaOrganic.construirTemaClaro(),
          home: MapaPunoScreen(
            mostrarTeselas: false,
            grafoExterno: grafo,
            poiRepository: repo,
            viewportBuilder: fakeMapaViewportBuilder,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Agrega varias paradas para ordenar tu ruta automáticamente'), findsOneWidget);
      expect(find.textContaining('SA + 2-opt'), findsNothing);
      expect(find.textContaining('2..N'), findsNothing);
    });

    test('puno_pois.db no etiqueta Laykakota ni 32 como universidad y diferencia Instituto vs Universidad', () async {
      const cetpro = PoiPlace(
        id: 43,
        osmId: 'w/635115305',
        name: 'Cetpro Azangaro',
        category: PoiCategoria.universidad,
        subcategory: 'college',
        lat: -14.9104,
        lon: -70.1990,
      );
      const unap = PoiPlace(
        id: 20,
        osmId: 'w/335293216',
        name: 'Universidad Nacional del Altiplano de Puno',
        category: PoiCategoria.universidad,
        subcategory: 'university',
        lat: -15.8258,
        lon: -70.0161,
      );
      expect(cetpro.etiquetaVisible, 'Instituto');
      expect(unap.etiquetaVisible, 'Universidad');

      final repo = PoiRepository();
      await repo.inicializar(dbPathOverride: 'assets/data/puno_pois.db');
      addTearDown(repo.cerrar);

      final laykakota = await repo.buscar(query: 'Laykakota', limit: 20);
      expect(laykakota.any((p) => p.category == PoiCategoria.universidad), isFalse);
      expect(laykakota.any((p) => p.name.contains('Mercado Laykakota')), isTrue);

      final cetproRes = await repo.buscar(query: 'Cetpro Azangaro', limit: 10);
      expect(cetproRes.isNotEmpty, isTrue);
      expect(cetproRes.first.etiquetaVisible, 'Instituto');
    });
  });
}
