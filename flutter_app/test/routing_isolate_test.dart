import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';
import 'package:flutter_app/core/storage/municipal_persistence.dart';
import 'package:flutter_app/models/calle_edge.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('Worker Isolate C++20 ejecuta mapMatch, paradas proyectadas, UTM 19S y coalescing contra DLL real',
      () async {
    final client = RoutingEngineClient();
    await client.iniciar();

    final rutaBin = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2') ??
        RoutingFfiRaw.resolverRutaArchivo('assets/data/puno_region_v2.prv2') ??
        RoutingFfiRaw.resolverRutaArchivo('test/fixtures/mini_region.bin');
    expect(rutaBin, isNotNull);

    final ok = await client.cargarBinario(rutaBin!);
    expect(ok, isTrue);

    final stats = await client.obtenerEstadisticas();
    expect(stats.baseNodes, greaterThan(0));

    // Map-matching sobre Centro de Puno o Parque Pino (en fixture mini_region)
    final snap1 = await client.mapMatch(
      lat: -15.8390,
      lon: -70.0230,
      maxMeters: 120.0,
      modeMask: 3,
    );
    expect(snap1.found, isTrue);

    final snap2 = await client.mapMatch(
      lat: -15.8380,
      lon: -70.0220,
      maxMeters: 200.0,
      modeMask: 3,
    );
    expect(snap2.found, isTrue);

    // Ruta con paradas proyectadas sin mutar el grafo
    final deltaAntes = (await client.obtenerEstadisticas()).deltaVersion;
    final ruta = await client.calcularRutaProyectada(
      origin: StopProjectionInput(
        stopId: -1,
        edgeId: snap1.edgeId,
        fractionT: snap1.fractionT,
        lat: snap1.punto.latitude,
        lon: snap1.punto.longitude,
      ),
      deliveries: [
        StopProjectionInput(
          stopId: -2,
          edgeId: snap2.edgeId,
          fractionT: snap2.fractionT,
          lat: snap2.punto.latitude,
          lon: snap2.punto.longitude,
        ),
      ],
      modeMask: 3,
    );
    expect(ruta, isNotNull);
    expect(ruta!.inalcanzables, isEmpty);
    expect(ruta.polilinea.length, greaterThanOrEqualTo(2));
    expect((await client.obtenerEstadisticas()).deltaVersion, deltaAntes);

    // Coalescing (request_id): lanzar dos consultas seguidas y verificar que la obsoleta devuelve null
    final f1 = client.calcularRutaProyectada(
      origin: StopProjectionInput(stopId: -1, edgeId: snap1.edgeId, fractionT: snap1.fractionT),
      deliveries: [StopProjectionInput(stopId: -2, edgeId: snap2.edgeId, fractionT: snap2.fractionT)],
      modeMask: 3,
    );
    final f2 = client.calcularRutaProyectada(
      origin: StopProjectionInput(stopId: -1, edgeId: snap1.edgeId, fractionT: snap1.fractionT),
      deliveries: [StopProjectionInput(stopId: -2, edgeId: snap2.edgeId, fractionT: snap2.fractionT)],
      modeMask: 3,
    );
    final resPair = await Future.wait([f1, f2]);
    expect(resPair[0], isNull);
    expect(resPair[1], isNotNull);

    // Dry-Run y Commit GeoJSON UTM 19S en C++ simdjson
    final rutaUtm = RoutingFfiRaw.resolverRutaArchivo('assets/data/catastro_puno_utm19s_sample.geojson') ??
        RoutingFfiRaw.resolverRutaArchivo('../assets/data/catastro_puno_utm19s_sample.geojson');
    if (rutaUtm != null) {
      final jsonStr = File(rutaUtm).readAsStringSync();
      final dry = await client.analizarGeoJson(jsonStr, inline: true);
      expect(dry.ok, isTrue);
      expect(dry.wasUtm19s, isTrue);
      expect(dry.intersectionsCreated, 1);

      final commit = await client.incorporarGeoJson(
        jsonStr,
        inline: true,
        layerName: 'test_utm19s',
      );
      expect(commit.ok, isTrue);
      await client.quitarCapaCatastro('test_utm19s');
    }

    await client.dispose();
  });

  test('MunicipalPersistence guarda y restaura callesManuales y bloqueos', () async {
    final tmpDir = Directory.systemTemp.createTempSync('puno_persist_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));

    final persistence = MunicipalPersistence(overrideDir: tmpDir);
    await persistence.guardar(
      jironesBloqueados: const ['Av. Simon Bolivar'],
      callesBloqueadas: const ['10-11'],
      esquinasBloqueadas: const [42],
      callesManuales: const [
        CalleEdge(
          origen: 90001,
          destino: 90002,
          metros: 125.5,
          nombreJiron: 'Jr. Nuevo Catastro',
          geometria: [LatLng(-15.838, -70.022), LatLng(-15.839, -70.021)],
          esCatastro: true,
          fuente: 'manual',
        ),
      ],
    );

    final loaded = await persistence.cargar();
    expect(loaded.jironesBloqueados, ['Av. Simon Bolivar']);
    expect(loaded.callesBloqueadas, ['10-11']);
    expect(loaded.esquinasBloqueadas, [42]);
    expect(loaded.callesManuales.length, 1);
    expect(loaded.callesManuales.first.nombreJiron, 'Jr. Nuevo Catastro');
    expect(loaded.callesManuales.first.metros, closeTo(125.5, 0.01));
  });
}
