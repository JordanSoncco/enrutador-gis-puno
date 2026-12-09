import 'dart:async';

import 'package:latlong2/latlong.dart';

import 'routing_isolate.dart';

export 'routing_isolate.dart'
    show
        AlternativeRouteOutput,
        CadastreAnalyzeOutput,
        CargoItemInput,
        CargoSelectionOutput,
        CchStatsOutput,
        EnergyRouteOutput,
        GraphStatsOutput,
        KnapsackOutput,
        ManeuverStepOutput,
        ModeEtasOutput,
        MstSectorOutput,
        PavingBudgetOutput,
        PavingSelectionOutput,
        ProjectedRouteOutput,
        SearchBatchResult,
        SearchHit,
        SearchHitKind,
        SearchIndexStats,
        SnapMatchResult,
        StopProjectionInput;

/// Cliente tipado de alto nivel para el motor C++ (modo asincrono con Isolate + coalescing).
class RoutingEngineClient {
  final RoutingEngineIsolate _isolate = RoutingEngineIsolate();
  int _routeEpoch = 0;
  int _searchEpoch = 0;
  bool _iniciado = false;

  bool get estaIniciado => _iniciado;

  Future<void> iniciar() async {
    if (_iniciado) return;
    await _isolate.start();
    _iniciado = true;
  }

  Future<bool> cargarBinario(String ruta) =>
      _isolate.call<bool>('cargarBinario', {'ruta': ruta});

  Future<bool> cargarArchivo(String ruta) =>
      _isolate.call<bool>('cargarArchivo', {'ruta': ruta});

  Future<void> reiniciar() => _isolate.call<void>('reset', const {});

  Future<void> fijarModo(int mascara) =>
      _isolate.call<void>('fijarModo', {'mascara': mascara});

  Future<void> bloquearCalle(int a, int b, bool estado) =>
      _isolate.call<void>('bloquearCalle', {'a': a, 'b': b, 'estado': estado});

  Future<void> bloquearEsquina(int id, bool estado) =>
      _isolate.call<void>('bloquearEsquina', {'id': id, 'estado': estado});

  Future<void> bloquearJiron(String jiron, bool estado) =>
      _isolate.call<void>('bloquearJiron', {'jiron': jiron, 'estado': estado});

  Future<({int edgeId, int uExt, int vExt})> agregarCalleManual({
    required int uExt,
    required int vExt,
    required double latU,
    required double lonU,
    required double latV,
    required double lonV,
    required double metros,
    required String nombreJiron,
    int flagsVia = 0,
    String layerName = 'manual',
  }) async {
    final m = (await _isolate.call<Map>('agregarCalleManual', {
      'uExt': uExt,
      'vExt': vExt,
      'latU': latU,
      'lonU': lonU,
      'latV': latV,
      'lonV': lonV,
      'metros': metros,
      'jiron': nombreJiron,
      'flags': flagsVia,
      'layer': layerName,
    }))
        .cast<String, int>();
    return (edgeId: m['edgeId']!, uExt: m['uExt']!, vExt: m['vExt']!);
  }

  Future<void> eliminarCalle(int a, int b) =>
      _isolate.call<void>('eliminarCalle', {'a': a, 'b': b});

  Future<SnapMatchResult> mapMatch({
    required double lat,
    required double lon,
    double headingDeg = -1.0,
    double maxMeters = 45.0,
    int modeMask = 0,
  }) async {
    final m = (await _isolate.call<Map>('mapMatch', {
      'lat': lat,
      'lon': lon,
      'heading': headingDeg,
      'maxM': maxMeters,
      'mask': modeMask,
    }))
        .cast<String, Object?>();
    if (m['found'] != true) return const SnapMatchResult(found: false);
    return SnapMatchResult(
      found: true,
      edgeId: m['edgeId'] as int,
      uExt: m['uExt'] as int,
      vExt: m['vExt'] as int,
      fractionT: m['fractionT'] as double,
      punto: LatLng(m['lat'] as double, m['lon'] as double),
      distM: m['distM'] as double,
      flags: m['flags'] as int,
      isBlocked: m['isBlocked'] as bool,
      nombreJiron: m['jiron'] as String,
      metrosArista: m['metros'] as double,
    );
  }

  /// Ejecuta calculo de ruta con proteccion anti-race-condition (request_id monotono).
  /// Devuelve `null` si llego una solicitud posterior antes de completarse esta.
  Future<ProjectedRouteOutput?> calcularRutaProyectada({
    required StopProjectionInput origin,
    required List<StopProjectionInput> deliveries,
    int modeMask = 0,
    bool optimizeTime = false,
  }) async {
    final int myEpoch = ++_routeEpoch;
    final m = (await _isolate.call<Map>('calcularRutaProyectada', {
      'origin': {
        'stopId': origin.stopId,
        'nodeExt': origin.nodeExt,
        'edgeId': origin.edgeId,
        'fractionT': origin.fractionT,
        'lat': origin.lat,
        'lon': origin.lon,
      },
      'deliveries': deliveries
          .map((d) => {
                'stopId': d.stopId,
                'nodeExt': d.nodeExt,
                'edgeId': d.edgeId,
                'fractionT': d.fractionT,
                'lat': d.lat,
                'lon': d.lon,
              })
          .toList(),
      'mask': modeMask,
      'optimizeTime': optimizeTime,
    }))
        .cast<String, Object?>();

    if (myEpoch != _routeEpoch) return null;

    final flatPoly = (m['poly'] as List).cast<double>();
    final poly = <LatLng>[];
    for (int i = 0; i + 1 < flatPoly.length; i += 2) {
      poly.add(LatLng(flatPoly[i], flatPoly[i + 1]));
    }
    return ProjectedRouteOutput(
      camino: (m['camino'] as List).cast<int>(),
      polilinea: poly,
      ordenEntregas: (m['orden'] as List).cast<int>(),
      inalcanzables: (m['inalc'] as List).cast<int>(),
      distanciaTotal: m['dist'] as double,
      tiempoTotalS: m['timeS'] as double,
      tiempoCalculoUs: m['us'] as double,
      nodosExpandidos: m['exp'] as int,
      solverCode: (m['solverCode'] as int?) ?? 1,
    );
  }

  Future<void> fijarAlgoritmoRuteo(int mode) =>
      _isolate.call<void>('fijarAlgoritmo', {'mode': mode});

  Future<AlternativeRouteOutput> calcularRutaAlternativa({
    required StopProjectionInput origin,
    required StopProjectionInput target,
    int modeMask = 3,
    bool optimizeTime = true,
  }) async {
    final m = (await _isolate.call<Map>('rutaAlternativa', {
      'origin': {
        'stopId': origin.stopId,
        'nodeExt': origin.nodeExt,
        'edgeId': origin.edgeId,
        'fractionT': origin.fractionT,
        'lat': origin.lat,
        'lon': origin.lon,
      },
      'target': {
        'stopId': target.stopId,
        'nodeExt': target.nodeExt,
        'edgeId': target.edgeId,
        'fractionT': target.fractionT,
        'lat': target.lat,
        'lon': target.lon,
      },
      'mask': modeMask,
      'optimizeTime': optimizeTime,
    }))
        .cast<String, Object?>();
    final flatPoly = (m['poly'] as List).cast<double>();
    final poly = <LatLng>[];
    for (int i = 0; i + 1 < flatPoly.length; i += 2) {
      poly.add(LatLng(flatPoly[i], flatPoly[i + 1]));
    }
    return AlternativeRouteOutput(
      found: m['found'] == true,
      polilinea: poly,
      distanciaTotal: (m['dist'] as num?)?.toDouble() ?? 0.0,
      tiempoTotalS: (m['timeS'] as num?)?.toDouble() ?? 0.0,
      computeTimeUs: (m['us'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Future<List<ManeuverStepOutput>> extraerManiobrasUltimaRuta({int routeIndex = 0}) async {
    final rows = (await _isolate.call<List>('extraerManiobras', {'routeIndex': routeIndex})).cast<List>();
    return rows
        .map((r) => ManeuverStepOutput(
              type: (r[0] as num).toInt(),
              punto: LatLng((r[1] as num).toDouble(), (r[2] as num).toDouble()),
              distanceM: (r[3] as num).toDouble(),
              durationS: (r[4] as num).toDouble(),
              bearingBefore: (r[5] as num).toDouble(),
              bearingAfter: (r[6] as num).toDouble(),
              streetName: r[7] as String,
            ))
        .toList();
  }

  Future<ModeEtasOutput> calcularEtasModos({
    required StopProjectionInput origin,
    required List<StopProjectionInput> deliveries,
  }) async {
    final vals = (await _isolate.call<List>('etasModos', {
      'origin': {
        'stopId': origin.stopId,
        'nodeExt': origin.nodeExt,
        'edgeId': origin.edgeId,
        'fractionT': origin.fractionT,
        'lat': origin.lat,
        'lon': origin.lon,
      },
      'deliveries': deliveries
          .map((d) => {
                'stopId': d.stopId,
                'nodeExt': d.nodeExt,
                'edgeId': d.edgeId,
                'fractionT': d.fractionT,
                'lat': d.lat,
                'lon': d.lon,
              })
          .toList(),
    }))
        .cast<num>();
    if (vals.length < 8) return const ModeEtasOutput();
    return ModeEtasOutput(
      autoS: vals[0].toDouble(),
      motoS: vals[1].toDouble(),
      biciS: vals[2].toDouble(),
      caminandoS: vals[3].toDouble(),
      autoM: vals[4].toDouble(),
      motoM: vals[5].toDouble(),
      biciM: vals[6].toDouble(),
      caminandoM: vals[7].toDouble(),
    );
  }

  Future<KnapsackOutput> optimizarCargaMochila({
    required List<CargoItemInput> items,
    required double capacityKg,
    required bool fractional,
  }) async {
    final m = (await _isolate.call<Map>('mochila', {
      'items': items
          .map((e) => <String, Object?>{'id': e.itemId, 'w': e.weightKg, 'v': e.value})
          .toList(),
      'cap': capacityKg,
      'frac': fractional,
    }))
        .cast<String, Object?>();
    final rawSel = (m['sel'] as List).cast<List>();
    return KnapsackOutput(
      fractional: m['frac'] as bool,
      totalWeightKg: m['w'] as double,
      totalValue: m['v'] as double,
      computeTimeUs: m['us'] as double,
      algorithmCode: m['alg'] as int,
      selected: rawSel
          .map((r) => CargoSelectionOutput(
                itemId: r[0] as int,
                fraction: r[1] as double,
                usedWeightKg: r[2] as double,
                gainedValue: r[3] as double,
              ))
          .toList(),
    );
  }

  Future<CadastreAnalyzeOutput> analizarGeoJson(String input, {required bool inline}) async {
    final m = (await _isolate.call<Map>('analizarGeoJson', {
      'input': input,
      'inline': inline,
    }))
        .cast<String, Object?>();
    return _unpackReport(m);
  }

  Future<CadastreAnalyzeOutput> incorporarGeoJson(
    String input, {
    required bool inline,
    required String layerName,
  }) async {
    final m = (await _isolate.call<Map>('incorporarGeoJson', {
      'input': input,
      'inline': inline,
      'layer': layerName,
    }))
        .cast<String, Object?>();
    return _unpackReport(m);
  }

  Future<void> quitarCapaCatastro(String layerName) =>
      _isolate.call<void>('quitarCapa', {'layer': layerName});

  Future<GraphStatsOutput> obtenerEstadisticas() async {
    final m = (await _isolate.call<Map>('stats', const {})).cast<String, int>();
    return GraphStatsOutput(
      totalNodes: m['totalNodes']!,
      baseNodes: m['baseNodes']!,
      baseEdges: m['baseEdges']!,
      totalEdges: m['totalEdges']!,
      deltaVersion: m['deltaVersion']!,
    );
  }

  /// Búsqueda alfanumérica y catastral por prefijo en C++ (Bloom O(1) + B+Tree) con coalescing.
  Future<SearchBatchResult?> buscarPrefijo(
    String query, {
    int kindMask = 7,
    int limit = 25,
  }) async {
    final int myEpoch = ++_searchEpoch;
    final m = (await _isolate.call<Map>('buscarPrefijo', {
      'query': query,
      'mask': kindMask,
      'limit': limit,
    }))
        .cast<String, Object?>();
    if (myEpoch != _searchEpoch) return null;
    final rawHits = (m['hits'] as List).cast<List>();
    final hits = rawHits.map((row) {
      final kIdx = (row[0] as int).clamp(0, SearchHitKind.values.length - 1);
      return SearchHit(
        kind: SearchHitKind.values[kIdx],
        id: row[1] as int,
        punto: LatLng(row[2] as double, row[3] as double),
        aux: row[4] as int,
        nombre: row[5] as String,
        subtitulo: row[6] as String,
      );
    }).toList();
    return SearchBatchResult(hits: hits, queryUs: m['us'] as double);
  }

  Future<bool> existeCodigoCatastralBloom(String codCat) =>
      _isolate.call<bool>('bloomCodCat', {'cod': codCat});

  Future<SearchIndexStats> obtenerEstadisticasBusqueda() async {
    final m = (await _isolate.call<Map>('searchStats', const {})).cast<String, int>();
    return SearchIndexStats(
      bloomBits: m['bloomBits']!,
      bloomHashes: m['bloomHashes']!,
      bloomRejections: m['bloomRejections']!,
      bplusEntries: m['bplusEntries']!,
      bplusLeaves: m['bplusLeaves']!,
      bplusHeight: m['bplusHeight']!,
    );
  }

  Future<LatLng?> centroJiron(String nombreJiron) async {
    final raw = await _isolate.call<List?>('centroJiron', {'jiron': nombreJiron});
    if (raw == null || raw.length < 2) return null;
    return LatLng(raw[0] as double, raw[1] as double);
  }

  Future<({LatLng punto, String nombre})?> obtenerCoordNodo(int nodeExt) async {
    final raw = await _isolate.call<List?>('coordNodo', {'id': nodeExt});
    if (raw == null || raw.length < 3) return null;
    return (
      punto: LatLng(raw[0] as double, raw[1] as double),
      nombre: raw[2] as String,
    );
  }

  /// Exporta capas dinámicas C++ como GeoJSON (`tipoCapa`: 1=bloqueos, 2=catastro, 3=mascara, 4=malla, 5=nodos).
  Future<String> exportarGeoJsonCapa(
    int tipoCapa, {
    double minLat = -17.45,
    double minLon = -71.25,
    double maxLat = -12.85,
    double maxLon = -68.65,
    int maxItems = 900,
  }) =>
      _isolate.call<String>('exportGeoJson', {
        'tipo': tipoCapa,
        'minLat': minLat,
        'minLon': minLon,
        'maxLat': maxLat,
        'maxLon': maxLon,
        'maxItems': maxItems,
      });

  Future<CchStatsOutput> prepararCch({int modeMask = 0, bool optimizeTime = false}) async {
    final m = (await _isolate.call<Map>('prepararCch', {
      'mask': modeMask,
      'optimizeTime': optimizeTime,
    }))
        .cast<String, Object?>();
    return _unpackCchStats(m);
  }

  Future<CchStatsOutput> obtenerEstadisticasCch() async {
    final m = (await _isolate.call<Map>('cchStats', const {})).cast<String, Object?>();
    return _unpackCchStats(m);
  }

  Future<MstSectorOutput> calcularMstSector({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    int maxEdges = 6000,
    bool usePrim = false,
    double costPerM = 180.0,
  }) async {
    final m = (await _isolate.call<Map>('mstSector', {
      'minLat': minLat,
      'minLon': minLon,
      'maxLat': maxLat,
      'maxLon': maxLon,
      'maxEdges': maxEdges,
      'usePrim': usePrim,
      'costPerM': costPerM,
    }))
        .cast<String, Object?>();
    return MstSectorOutput(
      ok: m['ok'] as bool,
      algorithmCode: m['alg'] as int,
      nodesCovered: m['nodes'] as int,
      edgesSelected: m['edges'] as int,
      candidateEdges: m['cands'] as int,
      components: m['comp'] as int,
      totalLengthM: m['len'] as double,
      originalLengthM: m['orig'] as double,
      estimatedCostSoles: m['cost'] as double,
      computeTimeUs: m['us'] as double,
      geoJson: m['geo'] as String,
    );
  }

  Future<EnergyRouteOutput> calcularRutaEnergetica({
    required StopProjectionInput origin,
    required StopProjectionInput target,
    int modeMask = 0,
    double massKg = 1600.0,
    double regenEfficiency = 0.65,
    bool useSpfa = true,
  }) async {
    final m = (await _isolate.call<Map>('rutaEnergetica', {
      'origin': {
        'stopId': origin.stopId,
        'nodeExt': origin.nodeExt,
        'edgeId': origin.edgeId,
        'fractionT': origin.fractionT,
        'lat': origin.lat,
        'lon': origin.lon,
      },
      'target': {
        'stopId': target.stopId,
        'nodeExt': target.nodeExt,
        'edgeId': target.edgeId,
        'fractionT': target.fractionT,
        'lat': target.lat,
        'lon': target.lon,
      },
      'mask': modeMask,
      'massKg': massKg,
      'regen': regenEfficiency,
      'useSpfa': useSpfa,
    }))
        .cast<String, Object?>();
    final flatPoly = (m['poly'] as List).cast<double>();
    final poly = <LatLng>[];
    for (int i = 0; i + 1 < flatPoly.length; i += 2) {
      poly.add(LatLng(flatPoly[i], flatPoly[i + 1]));
    }
    return EnergyRouteOutput(
      found: m['found'] as bool,
      negativeCycleDetected: m['negCycle'] as bool,
      totalEnergyWh: m['wh'] as double,
      regenRecoveredWh: m['regenWh'] as double,
      totalDistanceM: m['dist'] as double,
      elevationGainM: m['gain'] as double,
      elevationLossM: m['loss'] as double,
      negativeEdgesTraversed: m['negEdges'] as int,
      relaxations: m['relax'] as int,
      iterations: m['iter'] as int,
      subgraphNodes: m['subN'] as int,
      computeTimeUs: m['us'] as double,
      camino: (m['camino'] as List).cast<int>(),
      polilinea: poly,
    );
  }

  Future<PavingBudgetOutput> optimizarAsfaltadoSector({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    required double budgetSoles,
    int maxProjects = 60,
  }) async {
    final m = (await _isolate.call<Map>('asfaltadoSector', {
      'minLat': minLat,
      'minLon': minLon,
      'maxLat': maxLat,
      'maxLon': maxLon,
      'budget': budgetSoles,
      'maxProj': maxProjects,
    }))
        .cast<String, Object?>();
    final rawSel = (m['sel'] as List).cast<List>();
    return PavingBudgetOutput(
      ok: m['ok'] as bool,
      budgetSoles: m['budget'] as double,
      usedBudgetSoles: m['used'] as double,
      totalImpact: m['impact'] as double,
      fractionalUpperBound: m['lp'] as double,
      totalLengthM: m['len'] as double,
      totalCandidates: m['cands'] as int,
      computeTimeUs: m['us'] as double,
      geoJson: m['geo'] as String,
      selected: rawSel
          .map((r) => PavingSelectionOutput(
                projectId: r[0] as int,
                jironName: r[1] as String,
                lengthM: r[2] as double,
                costSoles: r[3] as double,
                impactScore: r[4] as double,
                fraction: r[5] as double,
                edgeCount: r[6] as int,
              ))
          .toList(),
    );
  }

  CchStatsOutput _unpackCchStats(Map<String, Object?> m) => CchStatsOutput(
        ready: m['ready'] as bool,
        numNodes: m['nodes'] as int,
        cchEdges: m['edges'] as int,
        elimTreeHeight: m['height'] as int,
        topologyBuildMs: m['topoMs'] as double,
        customizationMs: m['customMs'] as double,
        customizedDeltaVersion: m['ver'] as int,
      );

  CadastreAnalyzeOutput _unpackReport(Map<String, Object?> m) => CadastreAnalyzeOutput(
        ok: m['ok'] as bool,
        wasUtm19s: m['utm'] as bool,
        nodesAdded: m['nodes'] as int,
        edgesAdded: m['edges'] as int,
        intersectionsCreated: m['intersections'] as int,
        danglesSnapped: m['dangles'] as int,
        isolatedComponents: m['isolated'] as int,
        totalMeters: m['meters'] as double,
        detectedCrs: m['crs'] as String,
        errorMessage: m['err'] as String,
      );

  Future<void> dispose() async {
    _iniciado = false;
    await _isolate.dispose();
  }
}
