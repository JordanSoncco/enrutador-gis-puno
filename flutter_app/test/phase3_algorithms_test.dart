import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';

void main() {
  test('Fase 3 Isolate: A* Bidireccional, Held-Karp (solver 3), SA+2-opt (solver 4) y Mochila C++20',
      () async {
    final client = RoutingEngineClient();
    await client.iniciar();

    final rutaPrv2 = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2');
    expect(rutaPrv2, isNotNull);
    expect(await client.cargarBinario(rutaPrv2!), isTrue);

    try {
      // 1. 1-a-1: A* Bidireccional (mode 0) vs Dijkstra CSR (mode 1)
      const origin = StopProjectionInput(stopId: 100, nodeExt: 100);
      const dest1 = StopProjectionInput(stopId: 25000, nodeExt: 25000);

      await client.fijarAlgoritmoRuteo(0);
      final rAstar = await client.calcularRutaProyectada(
        origin: origin,
        deliveries: const [dest1],
        modeMask: 3,
      );
      await client.fijarAlgoritmoRuteo(1);
      final rDijk = await client.calcularRutaProyectada(
        origin: origin,
        deliveries: const [dest1],
        modeMask: 3,
      );
      expect(rAstar, isNotNull);
      expect(rDijk, isNotNull);
      expect(rAstar!.solverCode, equals(2));
      expect(rDijk!.solverCode, equals(1));
      expect((rAstar.distanciaTotal - rDijk.distanciaTotal).abs(), lessThan(1e-2));
      expect(rAstar.nodosExpandidos, lessThan(rDijk.nodosExpandidos));

      // 2. Multi-parada <= 15: Held-Karp (solverCode == 3)
      final paradas4 = [
        for (final id in [5000, 15000, 25000, 35000]) StopProjectionInput(stopId: id, nodeExt: id),
      ];
      await client.fijarAlgoritmoRuteo(0);
      final rHk = await client.calcularRutaProyectada(origin: origin, deliveries: paradas4, modeMask: 3);
      await client.fijarAlgoritmoRuteo(1);
      final rVoraz = await client.calcularRutaProyectada(origin: origin, deliveries: paradas4, modeMask: 3);
      expect(rHk!.solverCode, equals(3));
      expect(rVoraz!.solverCode, equals(5));
      expect(rHk.distanciaTotal, lessThanOrEqualTo(rVoraz.distanciaTotal + 1e-2));

      // 3. Multi-parada > 15 (N=18): Simulated Annealing + 2-opt (solverCode == 4)
      final paradas18 = [
        for (int i = 0; i < 18; i++) StopProjectionInput(stopId: 1200 + i * 700, nodeExt: 1200 + i * 700),
      ];
      await client.fijarAlgoritmoRuteo(0);
      final rSa = await client.calcularRutaProyectada(origin: origin, deliveries: paradas18, modeMask: 3);
      expect(rSa, isNotNull);
      expect(rSa!.solverCode, equals(4));
      expect(rSa.ordenEntregas.length + rSa.inalcanzables.length, equals(18));

      // 4. Mochila 0/1 DP vs Fraccional
      const items = [
        CargoItemInput(itemId: 1, weightKg: 10.0, value: 60.0),
        CargoItemInput(itemId: 2, weightKg: 20.0, value: 100.0),
        CargoItemInput(itemId: 3, weightKg: 30.0, value: 120.0),
      ];
      final k01 = await client.optimizarCargaMochila(items: items, capacityKg: 50.0, fractional: false);
      final kFrac = await client.optimizarCargaMochila(items: items, capacityKg: 50.0, fractional: true);
      expect(k01.algorithmCode, equals(1));
      expect(k01.totalWeightKg, lessThanOrEqualTo(50.0 + 1e-6));
      expect(k01.totalValue, closeTo(220.0, 1e-6));
      expect(kFrac.algorithmCode, equals(2));
      expect(kFrac.totalValue, closeTo(240.0, 1e-6));
    } finally {
      await client.dispose();
    }
  });
}
