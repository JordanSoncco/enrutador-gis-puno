import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';

void main() {
  test('Bloom Filter + B+Tree en Worker Isolate sobre puno_region_v2.prv2 y catastro UTM 19S', () async {
    final client = RoutingEngineClient();
    await client.iniciar();

    final rutaPrv2 = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2');
    expect(rutaPrv2, isNotNull);
    final ok = await client.cargarBinario(rutaPrv2!);
    expect(ok, isTrue);

    final hitsBoliv = await client.buscarPrefijo('Boliv', kindMask: 7, limit: 15);
    expect(hitsBoliv, isNotNull);
    expect(hitsBoliv!.hits, isNotEmpty);

    final stats = await client.obtenerEstadisticasBusqueda();
    expect(stats.bplusEntries, greaterThan(1000));
    expect(stats.bplusHeight, greaterThanOrEqualTo(2));

    // Incorporar catastro UTM 19S y verificar COD_CAT en Bloom O(1) + B+Tree
    final rutaUtm = RoutingFfiRaw.resolverRutaArchivo('assets/data/catastro_puno_utm19s_sample.geojson');
    expect(rutaUtm, isNotNull);
    final rep = await client.incorporarGeoJson(rutaUtm!, inline: false, layerName: 'utm_test');
    expect(rep.ok, isTrue);
    expect(rep.wasUtm19s, isTrue);

    expect(await client.existeCodigoCatastralBloom('PUN-UTM-001'), isTrue);
    expect(await client.existeCodigoCatastralBloom('NO-EXISTE-99999'), isFalse);

    final hitsCod = await client.buscarPrefijo('PUN-UTM', kindMask: 4, limit: 5);
    expect(hitsCod, isNotNull);
    expect(hitsCod!.hits.any((h) => h.kind == SearchHitKind.cadastreCode && h.nombre == 'PUN-UTM-001'), isTrue);

    final mascara = await client.exportarGeoJsonCapa(3);
    expect(mascara, contains('"Polygon"'));

    // Quitar capa y comprobar limpieza en indice
    await client.quitarCapaCatastro('utm_test');
    expect(await client.existeCodigoCatastralBloom('PUN-UTM-001'), isFalse);

    await client.dispose();
  });
}
