import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/grafo_vial_puno.dart';
import 'package:flutter_app/features/routing/driver_controller.dart';
import 'package:flutter_app/map/map_style_builder.dart';
import 'package:flutter_app/models/esquina_node.dart';
import 'package:flutter_app/models/modo_transporte.dart';
import 'package:flutter_app/models/ruta_resultado.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';
import 'package:flutter_app/ui/widgets/panel_conductor.dart';

const String _miniRedC = '''
{
  "type": "FeatureCollection",
  "features": [
    {"type": "Feature", "properties": {"id": 1, "nombre": "Inicio"}, "geometry": {"type": "Point", "coordinates": [-70.0220, -15.8400]}},
    {"type": "Feature", "properties": {"id": 2, "nombre": "Parada A"}, "geometry": {"type": "Point", "coordinates": [-70.0200, -15.8400]}},
    {"type": "Feature", "properties": {"id": 3, "nombre": "Parada B"}, "geometry": {"type": "Point", "coordinates": [-70.0180, -15.8400]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 2, "jiron": "Jr. Uno", "metros": 220.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0220, -15.8400], [-70.0200, -15.8400]]}},
    {"type": "Feature", "properties": {"origen": 2, "destino": 3, "jiron": "Jr. Dos", "metros": 220.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0200, -15.8400], [-70.0180, -15.8400]]}}
  ]
}
''';

void main() {
  test('construirMarcadoresGeoJson evita círculos numerados en A->B simple y los muestra en multiparada/Repartidor', () {
    final esquinas = {
      1: const EsquinaNode(id: 1, nombre: 'O', posicion: LatLng(-15.840, -70.022)),
      2: const EsquinaNode(id: 2, nombre: 'A', posicion: LatLng(-15.840, -70.020)),
      3: const EsquinaNode(id: 3, nombre: 'B', posicion: LatLng(-15.840, -70.018)),
    };

    // Ruta A -> B con 1 solo destino: destino limpio sin números ni sprite numerado
    final normal = MapStyleBuilder.construirMarcadoresGeoJson(
      esquinas: esquinas,
      origenSeleccionado: 1,
      entregasSeleccionadas: const [2],
      ordenEntregas: const [2],
      inalcanzables: const [],
      esquinasBloqueadas: const {},
      modoRepartidor: false,
    );
    final normFeats = (normal['features'] as List).cast<Map<String, dynamic>>();
    expect(normFeats.length, 2);
    expect(normFeats[0]['properties']['label'], '');
    expect(normFeats[1]['properties']['label'], '');
    expect(normFeats[1]['properties']['kind'], 'destination');
    expect(normFeats[1]['properties']['icon_id'], isNull);

    // Con 2+ paradas siempre se emiten marcadores numerados en orden TSP (incluso si modoRepartidor llega false)
    final multi = MapStyleBuilder.construirMarcadoresGeoJson(
      esquinas: esquinas,
      origenSeleccionado: 1,
      entregasSeleccionadas: const [2, 3],
      ordenEntregas: const [3, 2],
      inalcanzables: const [],
      esquinasBloqueadas: const {},
      modoRepartidor: false,
    );
    final multiFeats = (multi['features'] as List).cast<Map<String, dynamic>>();
    expect(multiFeats.length, 3);
    expect(
      multiFeats.any((f) =>
          f['properties']['kind'] == 'origin' &&
          f['properties']['label'] == 'O' &&
          f['properties']['icon_id'] == 'stop_badge_origin'),
      isTrue,
    );
    expect(
      multiFeats.any((f) =>
          f['properties']['node_id'] == 3 &&
          f['properties']['label'] == '1' &&
          f['properties']['icon_id'] == 'stop_badge_1'),
      isTrue,
    );
    expect(
      multiFeats.any((f) =>
          f['properties']['node_id'] == 2 &&
          f['properties']['label'] == '2' &&
          f['properties']['icon_id'] == 'stop_badge_2'),
      isTrue,
    );

    final rep = MapStyleBuilder.construirMarcadoresGeoJson(
      esquinas: esquinas,
      origenSeleccionado: 1,
      entregasSeleccionadas: const [3],
      ordenEntregas: const [3],
      inalcanzables: const [],
      esquinasBloqueadas: const {},
      modoRepartidor: true,
      entregasCompletadas: const [2],
    );
    final repFeats = (rep['features'] as List).cast<Map<String, dynamic>>();
    expect(
      repFeats.any((f) =>
          f['properties']['kind'] == 'delivered' &&
          f['properties']['label'] == '✓' &&
          f['properties']['icon_id'] == 'stop_badge_done'),
      isTrue,
    );
    expect(
      repFeats.any((f) =>
          f['properties']['kind'] == 'delivery' &&
          f['properties']['label'] == '1' &&
          f['properties']['icon_id'] == 'stop_badge_1'),
      isTrue,
    );
  });

  test('agregarEntrega desde ruta A->B activa modoRepartidor automáticamente y numera según ordenEntregas', () {
    final grafo = GrafoVialPuno();
    addTearDown(grafo.dispose);
    grafo.parsearGeoJsonEnMemoria(_miniRedC, esCatastro: false);

    grafo.fijarOrigen(1);
    grafo.fijarDestinoUnico(2);
    expect(grafo.modoRepartidor, isFalse);

    grafo.agregarEntrega(3);
    expect(grafo.modoRepartidor, isTrue);
    expect(grafo.origenInicialReparto, 1);
    expect(grafo.entregasSeleccionadas, [2, 3]);

    final geo = MapStyleBuilder.construirMarcadoresGeoJson(
      esquinas: grafo.esquinas,
      origenSeleccionado: grafo.origenSeleccionado,
      entregasSeleccionadas: grafo.entregasSeleccionadas,
      ordenEntregas: grafo.rutaResultado.ordenEntregas,
      inalcanzables: grafo.rutaResultado.inalcanzables,
      esquinasBloqueadas: grafo.esquinasBloqueadas,
      modoRepartidor: grafo.modoRepartidor,
    );
    final feats = (geo['features'] as List).cast<Map<String, dynamic>>();
    expect(feats.any((f) => f['properties']['label'] == '1' && f['properties']['icon_id'] == 'stop_badge_1'), isTrue);
    expect(feats.any((f) => f['properties']['label'] == '2' && f['properties']['icon_id'] == 'stop_badge_2'), isTrue);
  });

  test('DriverController reemplaza destino en normal y avanza entregas en Modo Repartidor', () async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_miniRedC, esCatastro: false);
    final ctrl = DriverController(grafo);

    grafo.fijarOrigen(1);
    await ctrl.manejarToqueMapa(
      const LatLng(-15.8400, -70.0200),
      modoClic: ModoClicConductor.agregarEntrega,
      tolEsquinaM: 40.0,
      tolCalleM: 60.0,
    );
    expect(grafo.entregasSeleccionadas, [2]);

    await ctrl.manejarToqueMapa(
      const LatLng(-15.8400, -70.0180),
      modoClic: ModoClicConductor.agregarEntrega,
      tolEsquinaM: 40.0,
      tolCalleM: 60.0,
    );
    // Modo normal reemplaza destino único en vez de acumular
    expect(grafo.entregasSeleccionadas, [3]);

    // Modo Repartidor acumula múltiples paradas y permite marcar entregada
    grafo.fijarModoRepartidor(true);
    grafo.agregarEntrega(2);
    expect(grafo.entregasSeleccionadas.length, 2);

    final primera = grafo.entregasSeleccionadas.first;
    grafo.marcarParadaEntregada(primera);
    expect(grafo.entregasCompletadas, [primera]);
    expect(grafo.origenSeleccionado, primera);
    expect(grafo.entregasSeleccionadas.length, 1);

    grafo.dispose();
  });

  testWidgets('PanelConductor muestra switch Modo Repartidor y botón Entregada', (tester) async {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_miniRedC, esCatastro: false);
    grafo.fijarModoRepartidor(true);
    grafo.cargarPreset(1, [2, 3]);

    int? entregadaId;
    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PanelConductor(
              esquinas: grafo.esquinas,
              origenSeleccionado: grafo.origenSeleccionado,
              entregasSeleccionadas: grafo.entregasSeleccionadas,
              rutaResultado: grafo.rutaResultado,
              modoTransporte: grafo.modoTransporte,
              onModoTransporteChanged: (_) {},
              modoClic: ModoClicConductor.agregarEntrega,
              onModoClicChanged: (_) {},
              onEliminarEntrega: (_) {},
              onLimpiarRuta: () {},
              onAbrirAgregarParada: () {},
              onAbrirMenuDemostracion: () {},
              onCentrarEnNodo: (_) {},
              onReordenarParadas: (_, _) {},
              modoRepartidor: true,
              onModoRepartidorChanged: (_) {},
              onMarcarEntregada: (id) => entregadaId = id,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Modo Repartidor (Múltiples Paradas)'), findsOneWidget);
    expect(find.byTooltip('Marcar como entregada'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Marcar como entregada').first);
    expect(entregadaId, isNotNull);

    grafo.dispose();
  });

  testWidgets('PanelConductor distingue error por bloqueos vs vía sin acceso y oculta IDs técnicos', (tester) async {
    const rutaInalc = RutaResultado(
      camino: [],
      ordenEntregas: [],
      inalcanzables: [200000],
      distanciaTotal: 0.0,
      puntosPolilinea: [],
      instrucciones: [],
    );
    final esquinas = {
      7065: const EsquinaNode(id: 7065, nombre: 'Esquina 7065', posicion: LatLng(-14.91, -70.19)),
    };

    // Caso 1: sin bloqueos manuales activos -> mensaje honesto de acceso vehicular, sin "Intersección #200000"
    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PanelConductor(
              esquinas: esquinas,
              origenSeleccionado: 7065,
              entregasSeleccionadas: const [200000],
              rutaResultado: rutaInalc,
              modoTransporte: ModoTransporte.auto,
              onModoTransporteChanged: (_) {},
              modoClic: ModoClicConductor.agregarEntrega,
              onModoClicChanged: (_) {},
              onEliminarEntrega: (_) {},
              onLimpiarRuta: () {},
              onAbrirAgregarParada: () {},
              onAbrirMenuDemostracion: () {},
              onCentrarEnNodo: (_) {},
              onReordenarParadas: (_, _) {},
              bloqueosActivos: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Vía sin acceso vehicular directo'), findsOneWidget);
    expect(find.text('Destino inalcanzable por bloqueos viales'), findsNothing);
    expect(find.textContaining('Intersección #200000'), findsNothing);
    expect(find.textContaining('Esquina 7065'), findsNothing);

    // Caso 2: con bloqueos manuales activos -> mensaje de bloqueos viales
    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PanelConductor(
              esquinas: esquinas,
              origenSeleccionado: 7065,
              entregasSeleccionadas: const [200000],
              rutaResultado: rutaInalc,
              modoTransporte: ModoTransporte.auto,
              onModoTransporteChanged: (_) {},
              modoClic: ModoClicConductor.agregarEntrega,
              onModoClicChanged: (_) {},
              onEliminarEntrega: (_) {},
              onLimpiarRuta: () {},
              onAbrirAgregarParada: () {},
              onAbrirMenuDemostracion: () {},
              onCentrarEnNodo: (_) {},
              onReordenarParadas: (_, _) {},
              bloqueosActivos: 2,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Destino inalcanzable por bloqueos viales'), findsOneWidget);
  });
}
