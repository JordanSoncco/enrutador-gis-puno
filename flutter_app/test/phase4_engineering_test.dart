import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';
import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/core/grafo_vial_puno.dart';
import 'package:flutter_app/features/municipal/municipal_engineering_sheet.dart';

void main() {
  test('Fase 4 Isolate: CCH (solver 6/7), MST Kruskal=Prim, Bellman-Ford EV y Asfaltado Knapsack',
      () async {
    final client = RoutingEngineClient();
    await client.iniciar();

    final rutaPrv2 = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2');
    expect(rutaPrv2, isNotNull);
    expect(await client.cargarBinario(rutaPrv2!), isTrue);

    try {
      // 1. CCH: preparar + 1 parada (solver 6) + 4 paradas (solver 7)
      final cchStats = await client.prepararCch(modeMask: 3, optimizeTime: false);
      expect(cchStats.ready, isTrue);
      expect(cchStats.cchEdges, greaterThan(100000));
      expect(cchStats.elimTreeHeight, greaterThan(10));

      const origin = StopProjectionInput(stopId: 100, nodeExt: 100);
      const dest1 = StopProjectionInput(stopId: 25000, nodeExt: 25000);

      await client.fijarAlgoritmoRuteo(0);
      final rAstar = await client.calcularRutaProyectada(
        origin: origin,
        deliveries: const [dest1],
        modeMask: 3,
      );
      await client.fijarAlgoritmoRuteo(3);
      final rCch = await client.calcularRutaProyectada(
        origin: origin,
        deliveries: const [dest1],
        modeMask: 3,
      );
      expect(rCch, isNotNull);
      expect(rAstar, isNotNull);
      expect(rCch!.solverCode, equals(6));
      expect((rCch.distanciaTotal - rAstar!.distanciaTotal).abs(), lessThan(1e-2));

      final paradas4 = [
        for (final id in [5000, 15000, 25000, 35000]) StopProjectionInput(stopId: id, nodeExt: id),
      ];
      final rCch4 = await client.calcularRutaProyectada(
        origin: origin,
        deliveries: paradas4,
        modeMask: 3,
      );
      expect(rCch4, isNotNull);
      expect(rCch4!.solverCode, equals(7));
      expect(rCch4.ordenEntregas.length, equals(4));

      // 2. MST Kruskal vs Prim en sector urbano de Puno
      final mstK = await client.calcularMstSector(
        minLat: -15.86,
        minLon: -70.05,
        maxLat: -15.82,
        maxLon: -70.00,
        usePrim: false,
      );
      final mstP = await client.calcularMstSector(
        minLat: -15.86,
        minLon: -70.05,
        maxLat: -15.82,
        maxLon: -70.00,
        usePrim: true,
      );
      expect(mstK.ok, isTrue);
      expect(mstP.ok, isTrue);
      expect(mstK.algorithmCode, equals(1));
      expect(mstP.algorithmCode, equals(2));
      expect(mstK.edgesSelected, greaterThan(100));
      expect((mstK.totalLengthM - mstP.totalLengthM).abs(), lessThan(1e-2));
      expect(mstK.geoJson, contains('FeatureCollection'));

      // 3. Bellman-Ford Energetico en descenso real Alto Puno -> Lago
      final sOrig = await client.mapMatch(lat: -15.8140, lon: -70.0420, maxMeters: 500.0);
      final sDest = await client.mapMatch(lat: -15.8400, lon: -70.0190, maxMeters: 500.0);
      expect(sOrig.found, isTrue);
      expect(sDest.found, isTrue);
      final er = await client.calcularRutaEnergetica(
        origin: StopProjectionInput(
          stopId: 1,
          edgeId: sOrig.edgeId,
          fractionT: sOrig.fractionT,
          lat: sOrig.punto.latitude,
          lon: sOrig.punto.longitude,
        ),
        target: StopProjectionInput(
          stopId: 2,
          edgeId: sDest.edgeId,
          fractionT: sDest.fractionT,
          lat: sDest.punto.latitude,
          lon: sDest.punto.longitude,
        ),
      );
      expect(er.found, isTrue);
      expect(er.negativeCycleDetected, isFalse);
      expect(er.regenRecoveredWh, greaterThan(0.0));
      expect(er.negativeEdgesTraversed, greaterThan(0));
      expect(er.polilinea, isNotEmpty);

      // 4. Presupuesto municipal de asfaltado (Knapsack 0/1 DP + cota LP)
      final pav = await client.optimizarAsfaltadoSector(
        minLat: -15.86,
        minLon: -70.05,
        maxLat: -15.82,
        maxLon: -70.00,
        budgetSoles: 1500000.0,
      );
      expect(pav.ok, isTrue);
      expect(pav.selected, isNotEmpty);
      expect(pav.usedBudgetSoles, lessThanOrEqualTo(pav.budgetSoles + 1e-3));
      expect(pav.totalImpact, lessThanOrEqualTo(pav.fractionalUpperBound + 1e-3));
      expect(pav.geoJson, contains('FeatureCollection'));
    } finally {
      await client.dispose();
    }
  });

  testWidgets('MunicipalEngineeringSheet renderiza sus 3 pestañas headless', (tester) async {
    final grafo = GrafoVialPuno();
    addTearDown(grafo.dispose);

    const bounds = GeoBounds(south: -15.86, west: -70.05, north: -15.82, east: -70.00);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 640,
            child: MunicipalEngineeringSheet(
              grafo: grafo,
              boundsVisibles: bounds,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Ingeniería Municipal (Fase 4)'), findsOneWidget);
    expect(find.text('MST Red'), findsOneWidget);
    expect(find.text('Energía EV'), findsOneWidget);
    expect(find.text('Asfaltado'), findsOneWidget);
    expect(find.text('Calcular MST en sector visible'), findsOneWidget);

    await tester.tap(find.text('Energía EV'));
    await tester.pumpAndSettle();
    expect(find.text('Calcular ruta óptima en energía (Wh)'), findsOneWidget);

    await tester.tap(find.text('Asfaltado'));
    await tester.pumpAndSettle();
    expect(find.text('Optimizar plan de asfaltado (Knapsack)'), findsOneWidget);
  });
}
