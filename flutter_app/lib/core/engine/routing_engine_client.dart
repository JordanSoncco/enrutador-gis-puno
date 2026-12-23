import 'dart:async';

import 'package:latlong2/latlong.dart';

import 'routing_isolate.dart';

export 'routing_isolate.dart'
    show
        AlternativeRouteOutput,
        CadastreAnalyzeOutput,
        GraphStatsOutput,
        ManeuverStepOutput,
        ModeEtasOutput,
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
    int? transportMode,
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
      'transportMode': ?transportMode,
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

  Future<void> fijarTransporte(int transportMode) =>
      _isolate.call<void>('fijarTransporte', {'transportMode': transportMode});

  Future<AlternativeRouteOutput> calcularRutaAlternativa({
    required StopProjectionInput origin,
    required StopProjectionInput target,
    int modeMask = 3,
    bool optimizeTime = true,
    int? transportMode,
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
      'transportMode': ?transportMode,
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
    LatLng? puntoReferencia,
  }) async {
    final int myEpoch = ++_searchEpoch;
    final m = (await _isolate.call<Map>('buscarPrefijo', {
      'query': query,
      'mask': kindMask,
      'limit': limit,
      'hasRef': puntoReferencia != null,
      'refLat': puntoReferencia?.latitude ?? 0.0,
      'refLon': puntoReferencia?.longitude ?? 0.0,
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

  Future<LatLng?> centroJiron(String nombreJiron, {LatLng? puntoReferencia}) async {
    final raw = await _isolate.call<List?>('centroJiron', {
      'jiron': nombreJiron,
      'hasRef': puntoReferencia != null,
      'refLat': puntoReferencia?.latitude ?? 0.0,
      'refLon': puntoReferencia?.longitude ?? 0.0,
    });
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

  Future<String> exportarJironGeoJson(String nombreJiron, {LatLng? puntoReferencia}) =>
      _isolate.call<String>('exportJironGeoJson', {
        'jiron': nombreJiron,
        'hasRef': puntoReferencia != null,
        'refLat': puntoReferencia?.latitude ?? 0.0,
        'refLon': puntoReferencia?.longitude ?? 0.0,
      });

  Future<String> exportarAristaGeoJson(int edgeId) =>
      _isolate.call<String>('exportAristaGeoJson', {'edgeId': edgeId});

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
