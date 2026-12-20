import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';

void main() {
  test('Fase 1 Isolate: Dijkstra Min-Heap (solver 1), SA+2-opt (solver 2) y TSP Voraz (solver 3)',
      () async {
    final client = RoutingEngineClient();
    await client.iniciar();

    final rutaPrv2 = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2');
    expect(rutaPrv2, isNotNull);
    expect(await client.cargarBinario(rutaPrv2!), isTrue);

    try {
      // 1. 1-a-1: Dijkstra Min-Heap CSR en mode 0 y mode 1
      const origin = StopProjectionInput(stopId: 100, nodeExt: 100);
      const dest1 = StopProjectionInput(stopId: 25000, nodeExt: 25000);

      await client.fijarAlgoritmoRuteo(0);
      final rMode0 = await client.calcularRutaProyectada(
        origin: origin,
        deliveries: const [dest1],
        modeMask: 3,
      );
      await client.fijarAlgoritmoRuteo(1);
      final rMode1 = await client.calcularRutaProyectada(
        origin: origin,
        deliveries: const [dest1],
        modeMask: 3,
      );
      expect(rMode0, isNotNull);
      expect(rMode1, isNotNull);
      expect(rMode0!.solverCode, equals(1));
      expect(rMode1!.solverCode, equals(1));
      expect(rMode0.distanciaTotal, greaterThan(0.0));
      expect((rMode0.distanciaTotal - rMode1.distanciaTotal).abs(), lessThan(1e-2));

      // 2. Multi-parada (N=4): SA+2-opt (solverCode == 2) vs TSP Voraz (solverCode == 3)
      final paradas4 = [
        for (final id in [5000, 15000, 25000, 35000]) StopProjectionInput(stopId: id, nodeExt: id),
      ];
      await client.fijarAlgoritmoRuteo(0);
      final rSa4 = await client.calcularRutaProyectada(origin: origin, deliveries: paradas4, modeMask: 3);
      await client.fijarAlgoritmoRuteo(1);
      final rVoraz = await client.calcularRutaProyectada(origin: origin, deliveries: paradas4, modeMask: 3);
      expect(rSa4, isNotNull);
      expect(rVoraz, isNotNull);
      expect(rSa4!.solverCode, equals(2));
      expect(rVoraz!.solverCode, equals(3));
      expect(rSa4.distanciaTotal, lessThanOrEqualTo(rVoraz.distanciaTotal + 1e-2));

      // 3. Multi-parada (N=18): Simulated Annealing + 2-opt (solverCode == 2)
      final paradas18 = [
        for (int i = 0; i < 18; i++) StopProjectionInput(stopId: 1200 + i * 700, nodeExt: 1200 + i * 700),
      ];
      await client.fijarAlgoritmoRuteo(0);
      final rSa18 = await client.calcularRutaProyectada(origin: origin, deliveries: paradas18, modeMask: 3);
      expect(rSa18, isNotNull);
      expect(rSa18!.solverCode, equals(2));
      expect(rSa18.ordenEntregas.length + rSa18.inalcanzables.length, equals(18));
    } finally {
      await client.dispose();
    }
  });
}
