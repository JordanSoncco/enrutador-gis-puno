import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';
import 'package:flutter_app/models/ruta_resultado.dart';

void main() {
  test('Fase B Isolate FFI v3: ruta alternativa, maniobras TBT y ETAs reales en 4 modos', () async {
    final client = RoutingEngineClient();
    await client.iniciar();

    final rutaPrv2 = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2');
    expect(rutaPrv2, isNotNull);
    expect(await client.cargarBinario(rutaPrv2!), isTrue);

    try {
      // Dos puntos en Puno urbano con malla paralela (Parque Pino -> Av. Costanera / Terminal)
      final snapO = await client.mapMatch(lat: -15.8402, lon: -70.0219, maxMeters: 250, modeMask: 3);
      final snapD = await client.mapMatch(lat: -15.8475, lon: -70.0125, maxMeters: 250, modeMask: 3);
      expect(snapO.found, isTrue);
      expect(snapD.found, isTrue);

      final origin = StopProjectionInput(
        stopId: 1,
        edgeId: snapO.edgeId,
        fractionT: snapO.fractionT,
        lat: snapO.punto.latitude,
        lon: snapO.punto.longitude,
      );
      final target = StopProjectionInput(
        stopId: 2,
        edgeId: snapD.edgeId,
        fractionT: snapD.fractionT,
        lat: snapD.punto.latitude,
        lon: snapD.punto.longitude,
      );

      final alt = await client.calcularRutaAlternativa(
        origin: origin,
        target: target,
        modeMask: 3,
        optimizeTime: true,
      );
      final maniobras = await client.extraerManiobrasUltimaRuta(routeIndex: 0);
      expect(maniobras, isNotEmpty);
      expect(TipoManiobra.fromCode(maniobras.first.type), TipoManiobra.salir);
      expect(TipoManiobra.fromCode(maniobras.last.type), TipoManiobra.llegar);

      if (alt.found) {
        expect(alt.polilinea.length, greaterThanOrEqualTo(2));
        expect(alt.distanciaTotal, greaterThan(0.0));
      }

      final etas = await client.calcularEtasModos(origin: origin, deliveries: [target]);
      expect(etas.autoS, greaterThan(0.0));
      expect(etas.motoS, greaterThan(0.0));
      expect(etas.biciS, greaterThan(etas.autoS));
      expect(etas.caminandoS, greaterThan(etas.biciS));

      if (alt.found) {
        expect(alt.tiempoTotalS, greaterThanOrEqualTo(etas.autoS - 0.5));
      }

      final altBici = await client.calcularRutaAlternativa(
        origin: origin,
        target: target,
        modeMask: 2,
        optimizeTime: true,
        transportMode: 2,
      );
      if (altBici.found) {
        expect(altBici.tiempoTotalS, greaterThanOrEqualTo(etas.biciS - 0.5));
        expect(altBici.tiempoTotalS, greaterThan(etas.autoS));
      }

      final altPie = await client.calcularRutaAlternativa(
        origin: origin,
        target: target,
        modeMask: 0,
        optimizeTime: true,
        transportMode: 3,
      );
      if (altPie.found) {
        expect(altPie.tiempoTotalS, greaterThanOrEqualTo(etas.caminandoS - 0.5));
        expect(altPie.tiempoTotalS, greaterThan(etas.biciS));
      }
    } finally {
      await client.dispose();
    }
  });
}
