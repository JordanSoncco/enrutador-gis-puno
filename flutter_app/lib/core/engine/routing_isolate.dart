import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:latlong2/latlong.dart';

import 'routing_ffi_raw.dart';

class SnapMatchResult {
  final bool found;
  final int edgeId;
  final int uExt;
  final int vExt;
  final double fractionT;
  final LatLng punto;
  final double distM;
  final int flags;
  final bool isBlocked;
  final String nombreJiron;
  final double metrosArista;

  const SnapMatchResult({
    required this.found,
    this.edgeId = 0,
    this.uExt = -1,
    this.vExt = -1,
    this.fractionT = 0.0,
    this.punto = const LatLng(0, 0),
    this.distM = 0.0,
    this.flags = 0,
    this.isBlocked = false,
    this.nombreJiron = 'Vía local',
    this.metrosArista = 0.0,
  });
}

class StopProjectionInput {
  final int stopId;
  final int nodeExt; // >0 esquina exacta; <=0 edgeId + fractionT
  final int edgeId;
  final double fractionT;
  final double lat;
  final double lon;

  const StopProjectionInput({
    required this.stopId,
    this.nodeExt = 0,
    this.edgeId = 0,
    this.fractionT = 0.0,
    this.lat = 0.0,
    this.lon = 0.0,
  });
}

class ProjectedRouteOutput {
  final List<int> camino;
  final List<LatLng> polilinea;
  final List<int> ordenEntregas;
  final List<int> inalcanzables;
  final double distanciaTotal;
  final double tiempoTotalS;
  final double tiempoCalculoUs;
  final int nodosExpandidos;
  final int solverCode;

  const ProjectedRouteOutput({
    required this.camino,
    required this.polilinea,
    required this.ordenEntregas,
    required this.inalcanzables,
    required this.distanciaTotal,
    required this.tiempoTotalS,
    required this.tiempoCalculoUs,
    required this.nodosExpandidos,
    this.solverCode = 1,
  });
}

class ManeuverStepOutput {
  final int type;
  final LatLng punto;
  final double distanceM;
  final double durationS;
  final double bearingBefore;
  final double bearingAfter;
  final String streetName;

  const ManeuverStepOutput({
    required this.type,
    required this.punto,
    required this.distanceM,
    required this.durationS,
    required this.bearingBefore,
    required this.bearingAfter,
    required this.streetName,
  });
}

class AlternativeRouteOutput {
  final bool found;
  final List<LatLng> polilinea;
  final double distanciaTotal;
  final double tiempoTotalS;
  final double computeTimeUs;

  const AlternativeRouteOutput({
    required this.found,
    this.polilinea = const [],
    this.distanciaTotal = 0.0,
    this.tiempoTotalS = 0.0,
    this.computeTimeUs = 0.0,
  });
}

class ModeEtasOutput {
  final double autoS;
  final double motoS;
  final double biciS;
  final double caminandoS;
  final double autoM;
  final double motoM;
  final double biciM;
  final double caminandoM;

  const ModeEtasOutput({
    this.autoS = 0.0,
    this.motoS = 0.0,
    this.biciS = 0.0,
    this.caminandoS = 0.0,
    this.autoM = 0.0,
    this.motoM = 0.0,
    this.biciM = 0.0,
    this.caminandoM = 0.0,
  });
}

class CadastreAnalyzeOutput {
  final bool ok;
  final bool wasUtm19s;
  final int nodesAdded;
  final int edgesAdded;
  final int intersectionsCreated;
  final int danglesSnapped;
  final int isolatedComponents;
  final double totalMeters;
  final String detectedCrs;
  final String errorMessage;

  const CadastreAnalyzeOutput({
    required this.ok,
    required this.wasUtm19s,
    required this.nodesAdded,
    required this.edgesAdded,
    required this.intersectionsCreated,
    required this.danglesSnapped,
    required this.isolatedComponents,
    required this.totalMeters,
    required this.detectedCrs,
    required this.errorMessage,
  });
}

class GraphStatsOutput {
  final int totalNodes;
  final int baseNodes;
  final int baseEdges;
  final int totalEdges;
  final int deltaVersion;

  const GraphStatsOutput({
    required this.totalNodes,
    required this.baseNodes,
    required this.baseEdges,
    required this.totalEdges,
    required this.deltaVersion,
  });
}

enum SearchHitKind {
  jiron,
  poi,
  cadastreCode,
}

class SearchHit {
  final SearchHitKind kind;
  final int id;
  final LatLng punto;
  final int aux;
  final String nombre;
  final String subtitulo;

  const SearchHit({
    required this.kind,
    required this.id,
    required this.punto,
    required this.aux,
    required this.nombre,
    required this.subtitulo,
  });
}

class SearchBatchResult {
  final List<SearchHit> hits;
  final double queryUs;

  const SearchBatchResult({
    required this.hits,
    required this.queryUs,
  });
}

class SearchIndexStats {
  final int bloomBits;
  final int bloomHashes;
  final int bloomRejections;
  final int bplusEntries;
  final int bplusLeaves;
  final int bplusHeight;

  const SearchIndexStats({
    required this.bloomBits,
    required this.bloomHashes,
    required this.bloomRejections,
    required this.bplusEntries,
    required this.bplusLeaves,
    required this.bplusHeight,
  });

  static const empty = SearchIndexStats(
    bloomBits: 0,
    bloomHashes: 0,
    bloomRejections: 0,
    bplusEntries: 0,
    bplusLeaves: 0,
    bplusHeight: 0,
  );
}

/// Motor directo sobre C ABI v1+v2 (usable tanto en Worker Isolate como en tests sincronos).
class DirectNativeEngine {
  final RoutingFfiRaw raw;
  ffi.Pointer<ffi.Void> _ptr;

  DirectNativeEngine._(this.raw, this._ptr);

  static DirectNativeEngine create() {
    final raw = RoutingFfiRaw.open();
    final ptr = raw.motorCrear();
    if (ptr == ffi.nullptr) {
      throw const NativeEngineLoadException('motor_crear() devolvio nullptr', []);
    }
    return DirectNativeEngine._(raw, ptr);
  }

  void dispose() {
    if (_ptr != ffi.nullptr) {
      raw.motorDestruir(_ptr);
      _ptr = ffi.nullptr;
    }
  }

  void reset() {
    dispose();
    _ptr = raw.motorCrear();
  }

  bool cargarBinario(String ruta) {
    final p = ruta.toNativeUtf8();
    try {
      return raw.motorCargarBinario(_ptr, p);
    } finally {
      calloc.free(p);
    }
  }

  SearchBatchResult buscarPrefijo(
    String query, {
    int kindMask = 7,
    int limit = 25,
    LatLng? puntoReferencia,
  }) {
    final cap = limit.clamp(1, 200);
    final pQuery = query.toNativeUtf8();
    final pHits = calloc<MotorSearchHit>(cap);
    final pUs = calloc<ffi.Double>(1);
    try {
      final int n;
      if (puntoReferencia != null) {
        n = raw
            .motorBuscarPrefijoCerca(
              _ptr,
              pQuery,
              kindMask,
              cap,
              true,
              puntoReferencia.latitude,
              puntoReferencia.longitude,
              pHits,
              cap,
              pUs,
            )
            .clamp(0, cap);
      } else {
        n = raw
            .motorBuscarPrefijo(_ptr, pQuery, kindMask, cap, pHits, cap, pUs)
            .clamp(0, cap);
      }
      final hits = <SearchHit>[];
      for (int i = 0; i < n; i++) {
        final r = pHits[i];
        final kind = switch (r.kind) {
          2 => SearchHitKind.poi,
          3 => SearchHitKind.cadastreCode,
          _ => SearchHitKind.jiron,
        };
        hits.add(SearchHit(
          kind: kind,
          id: r.id,
          punto: LatLng(r.lat, r.lon),
          aux: r.aux,
          nombre: decodeFixedCString(r.nombre, 128),
          subtitulo: decodeFixedCString(r.subtitulo, 96),
        ));
      }
      return SearchBatchResult(hits: hits, queryUs: pUs.value);
    } finally {
      calloc.free(pQuery);
      calloc.free(pHits);
      calloc.free(pUs);
    }
  }

  bool existeCodigoCatastralBloom(String codCat) {
    final p = codCat.toNativeUtf8();
    try {
      return raw.motorExisteCodigoCatastralBloom(_ptr, p);
    } finally {
      calloc.free(p);
    }
  }

  SearchIndexStats obtenerEstadisticasBusqueda() {
    final p = calloc<MotorSearchStats>(1);
    try {
      if (!raw.motorObtenerEstadisticasBusqueda(_ptr, p)) {
        return SearchIndexStats.empty;
      }
      final r = p.ref;
      return SearchIndexStats(
        bloomBits: r.bloomBits,
        bloomHashes: r.bloomHashes,
        bloomRejections: r.bloomRejections,
        bplusEntries: r.bplusEntries,
        bplusLeaves: r.bplusLeaves,
        bplusHeight: r.bplusHeight,
      );
    } finally {
      calloc.free(p);
    }
  }

  LatLng? centroJiron(String nombreJiron, {LatLng? puntoReferencia}) {
    final pNom = nombreJiron.toNativeUtf8();
    final pLat = calloc<ffi.Double>(1);
    final pLon = calloc<ffi.Double>(1);
    try {
      final ok = puntoReferencia != null
          ? raw.motorCentroJironCerca(
              _ptr,
              pNom,
              true,
              puntoReferencia.latitude,
              puntoReferencia.longitude,
              pLat,
              pLon,
            )
          : raw.motorCentroJiron(_ptr, pNom, pLat, pLon);
      if (!ok) return null;
      return LatLng(pLat.value, pLon.value);
    } finally {
      calloc.free(pNom);
      calloc.free(pLat);
      calloc.free(pLon);
    }
  }

  ({LatLng punto, String nombre})? obtenerCoordNodo(int nodeExt) {
    final pLat = calloc<ffi.Double>(1);
    final pLon = calloc<ffi.Double>(1);
    final pNom = calloc<ffi.Uint8>(128);
    try {
      if (!raw.motorObtenerCoordNodo(_ptr, nodeExt, pLat, pLon, pNom.cast<Utf8>(), 128)) {
        return null;
      }
      return (
        punto: LatLng(pLat.value, pLon.value),
        nombre: pNom.cast<Utf8>().toDartString(),
      );
    } finally {
      calloc.free(pLat);
      calloc.free(pLon);
      calloc.free(pNom);
    }
  }

  String exportarGeoJsonCapa({
    required int tipoCapa,
    double minLat = -17.45,
    double minLon = -71.25,
    double maxLat = -12.85,
    double maxLon = -68.65,
    int maxItems = 900,
  }) {
    int cap = 65536;
    ffi.Pointer<ffi.Uint8> pBuf = calloc<ffi.Uint8>(cap);
    try {
      int needed = raw.motorExportarGeoJsonCapa(
        _ptr,
        tipoCapa,
        minLat,
        minLon,
        maxLat,
        maxLon,
        maxItems,
        pBuf.cast<Utf8>(),
        cap,
      );
      if (needed <= 0) return '';
      if (needed >= cap) {
        calloc.free(pBuf);
        cap = needed + 64;
        pBuf = calloc<ffi.Uint8>(cap);
        needed = raw.motorExportarGeoJsonCapa(
          _ptr,
          tipoCapa,
          minLat,
          minLon,
          maxLat,
          maxLon,
          maxItems,
          pBuf.cast<Utf8>(),
          cap,
        );
      }
      if (needed <= 0) return '';
      return pBuf.cast<Utf8>().toDartString();
    } finally {
      calloc.free(pBuf);
    }
  }

  String exportarJironGeoJson(String nombreJiron, {LatLng? puntoReferencia}) {
    final pNom = nombreJiron.toNativeUtf8();
    int cap = 32768;
    ffi.Pointer<ffi.Uint8> pBuf = calloc<ffi.Uint8>(cap);
    try {
      final hasRef = puntoReferencia != null;
      final rLat = puntoReferencia?.latitude ?? 0.0;
      final rLon = puntoReferencia?.longitude ?? 0.0;
      int needed = raw.motorExportarJironGeoJson(
        _ptr,
        pNom,
        hasRef,
        rLat,
        rLon,
        pBuf.cast<Utf8>(),
        cap,
      );
      if (needed <= 0) return '';
      if (needed >= cap) {
        calloc.free(pBuf);
        cap = needed + 64;
        pBuf = calloc<ffi.Uint8>(cap);
        needed = raw.motorExportarJironGeoJson(
          _ptr,
          pNom,
          hasRef,
          rLat,
          rLon,
          pBuf.cast<Utf8>(),
          cap,
        );
      }
      if (needed <= 0) return '';
      return pBuf.cast<Utf8>().toDartString();
    } finally {
      calloc.free(pNom);
      calloc.free(pBuf);
    }
  }

  String exportarAristaGeoJson(int edgeId) {
    if (edgeId < 0) return '';
    int cap = 8192;
    ffi.Pointer<ffi.Uint8> pBuf = calloc<ffi.Uint8>(cap);
    try {
      int needed = raw.motorExportarAristaGeoJson(
        _ptr,
        edgeId,
        pBuf.cast<Utf8>(),
        cap,
      );
      if (needed <= 0) return '';
      if (needed >= cap) {
        calloc.free(pBuf);
        cap = needed + 64;
        pBuf = calloc<ffi.Uint8>(cap);
        needed = raw.motorExportarAristaGeoJson(
          _ptr,
          edgeId,
          pBuf.cast<Utf8>(),
          cap,
        );
      }
      if (needed <= 0) return '';
      return pBuf.cast<Utf8>().toDartString();
    } finally {
      calloc.free(pBuf);
    }
  }

  bool cargarArchivo(String ruta) {
    final p = ruta.toNativeUtf8();
    try {
      return raw.motorCargarArchivo(_ptr, p);
    } finally {
      calloc.free(p);
    }
  }

  void fijarModo(int mascara) => raw.motorFijarModo(_ptr, mascara);

  void agregarEsquina(int id, String nombre) {
    final p = nombre.toNativeUtf8();
    try {
      raw.motorAgregarEsquina(_ptr, id, p);
    } finally {
      calloc.free(p);
    }
  }

  void agregarCalleFlags(int u, int v, double metros, String jiron, int flagsVia) {
    final p = jiron.toNativeUtf8();
    try {
      raw.motorAgregarCalleFlags(_ptr, u, v, metros, p, flagsVia);
    } finally {
      calloc.free(p);
    }
  }

  ({int edgeId, int uExt, int vExt}) agregarCalleManual({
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
  }) {
    final pNom = nombreJiron.toNativeUtf8();
    final pLayer = layerName.toNativeUtf8();
    final pU = calloc<ffi.Int32>(1);
    final pV = calloc<ffi.Int32>(1);
    try {
      final eid = raw.motorAgregarCalleManual(
        _ptr,
        uExt,
        vExt,
        latU,
        lonU,
        latV,
        lonV,
        metros,
        pNom,
        flagsVia,
        pLayer,
        pU,
        pV,
      );
      return (edgeId: eid, uExt: pU.value, vExt: pV.value);
    } finally {
      calloc.free(pNom);
      calloc.free(pLayer);
      calloc.free(pU);
      calloc.free(pV);
    }
  }

  void eliminarCalle(int a, int b) => raw.motorEliminarCalle(_ptr, a, b);
  void bloquearCalle(int a, int b, bool estado) => raw.motorBloquearCalle(_ptr, a, b, estado);
  void bloquearEsquina(int id, bool estado) => raw.motorBloquearEsquina(_ptr, id, estado);

  void bloquearJiron(String jiron, bool estado) {
    final p = jiron.toNativeUtf8();
    try {
      raw.motorBloquearJiron(_ptr, p, estado);
    } finally {
      calloc.free(p);
    }
  }

  SnapMatchResult mapMatch({
    required double lat,
    required double lon,
    double headingDeg = -1.0,
    double maxMeters = 45.0,
    int modeMask = 0,
  }) {
    final pSnap = calloc<MotorSnapResult>(1);
    final pU = calloc<ffi.Int32>(1);
    final pV = calloc<ffi.Int32>(1);
    final pMet = calloc<ffi.Double>(1);
    final pFlg = calloc<ffi.Uint32>(1);
    final pNom = calloc<ffi.Uint8>(128);
    try {
      final ok = raw.motorMapMatch(_ptr, lat, lon, headingDeg, maxMeters, modeMask, pSnap);
      if (!ok || pSnap.ref.found == 0) {
        return const SnapMatchResult(found: false);
      }
      final ref = pSnap.ref;
      String nom = 'Vía local';
      double mets = 0.0;
      if (raw.motorObtenerInfoArista(
          _ptr, ref.edgeId, pU, pV, pMet, pFlg, pNom.cast<Utf8>(), 128)) {
        nom = pNom.cast<Utf8>().toDartString().trim();
        mets = pMet.value;
      }
      final nomLower = nom.toLowerCase();
      final nombreLimpio =
          (nom.isEmpty || nomLower == 'vía local puno' || nomLower == 'via local puno')
              ? 'Vía local'
              : nom;
      return SnapMatchResult(
        found: true,
        edgeId: ref.edgeId,
        uExt: ref.uExt,
        vExt: ref.vExt,
        fractionT: ref.fractionT,
        punto: LatLng(ref.projLat, ref.projLon),
        distM: ref.distM,
        flags: ref.flags,
        isBlocked: ref.isBlocked != 0,
        nombreJiron: nombreLimpio,
        metrosArista: mets,
      );
    } finally {
      calloc.free(pSnap);
      calloc.free(pU);
      calloc.free(pV);
      calloc.free(pMet);
      calloc.free(pFlg);
      calloc.free(pNom);
    }
  }

  ProjectedRouteOutput calcularRutaProyectada({
    required StopProjectionInput origin,
    required List<StopProjectionInput> deliveries,
    int modeMask = 0,
    bool optimizeTime = false,
    int? transportMode,
  }) {
    if (deliveries.isEmpty) {
      return const ProjectedRouteOutput(
        camino: [],
        polilinea: [],
        ordenEntregas: [],
        inalcanzables: [],
        distanciaTotal: 0.0,
        tiempoTotalS: 0.0,
        tiempoCalculoUs: 0.0,
        nodosExpandidos: 0,
      );
    }

    if (transportMode != null) {
      raw.motorFijarTransporte(_ptr, transportMode);
    }

    const int capCamino = 65536;
    const int capPoly = 131072;
    final nDel = deliveries.length;

    final pOrigin = calloc<MotorStopPoint>(1);
    final pDel = calloc<MotorStopPoint>(nDel);
    final pCamino = calloc<ffi.Int32>(capCamino);
    final pLat = calloc<ffi.Double>(capPoly);
    final pLon = calloc<ffi.Double>(capPoly);
    final pOrden = calloc<ffi.Int32>(nDel + 1);
    final pInalc = calloc<ffi.Int32>(nDel + 1);
    final pStats = calloc<MotorRouteStats>(1);

    try {
      pOrigin.ref
        ..stopId = origin.stopId
        ..nodeExt = origin.nodeExt
        ..edgeId = origin.edgeId
        ..fractionT = origin.fractionT
        ..lat = origin.lat
        ..lon = origin.lon;

      for (int i = 0; i < nDel; i++) {
        final d = deliveries[i];
        pDel[i]
          ..stopId = d.stopId
          ..nodeExt = d.nodeExt
          ..edgeId = d.edgeId
          ..fractionT = d.fractionT
          ..lat = d.lat
          ..lon = d.lon;
      }

      raw.motorCalcularRutaProyectada(
        _ptr,
        pOrigin,
        pDel,
        nDel,
        modeMask,
        optimizeTime,
        pCamino,
        capCamino,
        pLat,
        pLon,
        capPoly,
        pOrden,
        nDel + 1,
        pInalc,
        nDel + 1,
        pStats,
      );

      final st = pStats.ref;
      final nCam = st.numCamino.clamp(0, capCamino);
      final camino = List<int>.generate(nCam, (i) => pCamino[i]);

      final nPoly = st.numPoly.clamp(0, capPoly);
      final polilinea = List<LatLng>.generate(nPoly, (i) => LatLng(pLat[i], pLon[i]));

      final nOrd = st.numOrden.clamp(0, nDel + 1);
      final orden = List<int>.generate(nOrd, (i) => pOrden[i]);

      final nIna = st.numInalcanzables.clamp(0, nDel + 1);
      final inalc = List<int>.generate(nIna, (i) => pInalc[i]);

      return ProjectedRouteOutput(
        camino: camino,
        polilinea: polilinea,
        ordenEntregas: orden,
        inalcanzables: inalc,
        distanciaTotal: st.totalDistanceM,
        tiempoTotalS: st.totalTimeS,
        tiempoCalculoUs: st.computeTimeUs,
        nodosExpandidos: st.nodesExpanded,
        solverCode: st.solverCode,
      );
    } finally {
      calloc.free(pOrigin);
      calloc.free(pDel);
      calloc.free(pCamino);
      calloc.free(pLat);
      calloc.free(pLon);
      calloc.free(pOrden);
      calloc.free(pInalc);
      calloc.free(pStats);
    }
  }

  CadastreAnalyzeOutput analizarGeoJsonCatastro(String rutaOJson, {required bool esInlineJson}) {
    final pInput = rutaOJson.toNativeUtf8();
    final pRep = calloc<MotorCadastreReport>(1);
    try {
      raw.motorAnalizarGeoJsonCatastro(_ptr, pInput, esInlineJson, pRep);
      return _leerReporte(pRep.ref);
    } finally {
      calloc.free(pInput);
      calloc.free(pRep);
    }
  }

  CadastreAnalyzeOutput incorporarGeoJsonCatastro(
    String rutaOJson, {
    required bool esInlineJson,
    required String layerName,
  }) {
    final pInput = rutaOJson.toNativeUtf8();
    final pLayer = layerName.toNativeUtf8();
    final pRep = calloc<MotorCadastreReport>(1);
    try {
      raw.motorIncorporarGeoJsonCatastro(_ptr, pInput, esInlineJson, pLayer, pRep);
      return _leerReporte(pRep.ref);
    } finally {
      calloc.free(pInput);
      calloc.free(pLayer);
      calloc.free(pRep);
    }
  }

  void quitarCapaCatastro(String layerName) {
    final pLayer = layerName.toNativeUtf8();
    try {
      raw.motorQuitarCapaCatastro(_ptr, pLayer);
    } finally {
      calloc.free(pLayer);
    }
  }

  GraphStatsOutput obtenerEstadisticas() {
    final p = calloc<MotorGraphStats>(1);
    try {
      raw.motorObtenerEstadisticasGrafo(_ptr, p);
      final r = p.ref;
      return GraphStatsOutput(
        totalNodes: r.totalNodes,
        baseNodes: r.baseNodes,
        baseEdges: r.baseEdges,
        totalEdges: r.totalEdges,
        deltaVersion: r.deltaVersion,
      );
    } finally {
      calloc.free(p);
    }
  }

  void fijarAlgoritmoRuteo(int mode) => raw.motorFijarAlgoritmoRuteo(_ptr, mode);

  void fijarTransporte(int transportMode) => raw.motorFijarTransporte(_ptr, transportMode);

  AlternativeRouteOutput calcularRutaAlternativa({
    required StopProjectionInput origin,
    required StopProjectionInput target,
    int modeMask = 3,
    bool optimizeTime = true,
    int? transportMode,
  }) {
    if (transportMode != null) {
      raw.motorFijarTransporte(_ptr, transportMode);
    }
    const int capPoly = 131072;
    final pOrig = calloc<MotorStopPoint>(1);
    final pTgt = calloc<MotorStopPoint>(1);
    final pLat = calloc<ffi.Double>(capPoly);
    final pLon = calloc<ffi.Double>(capPoly);
    final pNum = calloc<ffi.Int32>(1);
    final pDist = calloc<ffi.Double>(1);
    final pTime = calloc<ffi.Double>(1);
    final pUs = calloc<ffi.Double>(1);
    try {
      pOrig.ref
        ..stopId = origin.stopId
        ..nodeExt = origin.nodeExt
        ..edgeId = origin.edgeId
        ..fractionT = origin.fractionT
        ..lat = origin.lat
        ..lon = origin.lon;
      pTgt.ref
        ..stopId = target.stopId
        ..nodeExt = target.nodeExt
        ..edgeId = target.edgeId
        ..fractionT = target.fractionT
        ..lat = target.lat
        ..lon = target.lon;
      final ok = raw.motorCalcularRutaAlternativa(
        _ptr,
        pOrig,
        pTgt,
        modeMask,
        optimizeTime,
        pLat,
        pLon,
        capPoly,
        pNum,
        pDist,
        pTime,
        pUs,
      );
      if (ok == 0) return const AlternativeRouteOutput(found: false);
      final n = pNum.value.clamp(0, capPoly);
      return AlternativeRouteOutput(
        found: n >= 2,
        polilinea: List<LatLng>.generate(n, (i) => LatLng(pLat[i], pLon[i])),
        distanciaTotal: pDist.value,
        tiempoTotalS: pTime.value,
        computeTimeUs: pUs.value,
      );
    } finally {
      calloc.free(pOrig);
      calloc.free(pTgt);
      calloc.free(pLat);
      calloc.free(pLon);
      calloc.free(pNum);
      calloc.free(pDist);
      calloc.free(pTime);
      calloc.free(pUs);
    }
  }

  List<ManeuverStepOutput> extraerManiobrasUltimaRuta({int routeIndex = 0}) {
    const int capSteps = 2048;
    final pSteps = calloc<MotorManeuverStep>(capSteps);
    try {
      final total = raw.motorExtraerManiobrasUltimaRuta(_ptr, routeIndex, pSteps, capSteps);
      final n = total.clamp(0, capSteps);
      final out = <ManeuverStepOutput>[];
      for (int i = 0; i < n; i++) {
        final s = pSteps[i];
        out.add(ManeuverStepOutput(
          type: s.type,
          punto: LatLng(s.lat, s.lon),
          distanceM: s.distanceM,
          durationS: s.durationS,
          bearingBefore: s.bearingBefore,
          bearingAfter: s.bearingAfter,
          streetName: decodeFixedCString(s.streetName, 96),
        ));
      }
      return out;
    } finally {
      calloc.free(pSteps);
    }
  }

  ModeEtasOutput calcularEtasModos({
    required StopProjectionInput origin,
    required List<StopProjectionInput> deliveries,
  }) {
    if (deliveries.isEmpty) return const ModeEtasOutput();
    final nDel = deliveries.length;
    final pOrig = calloc<MotorStopPoint>(1);
    final pDel = calloc<MotorStopPoint>(nDel);
    final pEtas = calloc<ffi.Double>(4);
    final pDists = calloc<ffi.Double>(4);
    try {
      pOrig.ref
        ..stopId = origin.stopId
        ..nodeExt = origin.nodeExt
        ..edgeId = origin.edgeId
        ..fractionT = origin.fractionT
        ..lat = origin.lat
        ..lon = origin.lon;
      for (int i = 0; i < nDel; i++) {
        final d = deliveries[i];
        pDel[i]
          ..stopId = d.stopId
          ..nodeExt = d.nodeExt
          ..edgeId = d.edgeId
          ..fractionT = d.fractionT
          ..lat = d.lat
          ..lon = d.lon;
      }
      final ok = raw.motorCalcularEtasModos(_ptr, pOrig, pDel, nDel, pEtas, pDists);
      if (ok == 0) return const ModeEtasOutput();
      return ModeEtasOutput(
        autoS: pEtas[0],
        motoS: pEtas[1],
        biciS: pEtas[2],
        caminandoS: pEtas[3],
        autoM: pDists[0],
        motoM: pDists[1],
        biciM: pDists[2],
        caminandoM: pDists[3],
      );
    } finally {
      calloc.free(pOrig);
      calloc.free(pDel);
      calloc.free(pEtas);
      calloc.free(pDists);
    }
  }

  CadastreAnalyzeOutput _leerReporte(MotorCadastreReport r) {
    return CadastreAnalyzeOutput(
      ok: r.ok != 0,
      wasUtm19s: r.wasUtm19s != 0,
      nodesAdded: r.nodesAdded,
      edgesAdded: r.edgesAdded,
      intersectionsCreated: r.intersectionsCreated,
      danglesSnapped: r.danglesSnapped,
      isolatedComponents: r.isolatedComponents,
      totalMeters: r.totalMeters,
      detectedCrs: decodeFixedCString(r.detectedCrs, 48),
      errorMessage: decodeFixedCString(r.errorMessage, 192),
    );
  }
}

/// Worker Isolate persistente: ejecuta todas las llamadas C++ fuera del hilo UI.
class RoutingEngineIsolate {
  Isolate? _isolate;
  SendPort? _workerPort;
  final ReceivePort _recvPort = ReceivePort();
  final Map<int, Completer<Object?>> _pending = {};
  int _nextId = 1;
  bool _closed = false;

  Future<void> start() async {
    if (_workerPort != null) return;
    final ready = Completer<SendPort>();
    _recvPort.listen((msg) {
      if (msg is SendPort) {
        if (!ready.isCompleted) ready.complete(msg);
        return;
      }
      if (msg is List && msg.length == 3) {
        final int id = msg[0] as int;
        final bool ok = msg[1] as bool;
        final Object? payload = msg[2];
        final comp = _pending.remove(id);
        if (comp == null || comp.isCompleted) return;
        if (ok) {
          comp.complete(payload);
        } else {
          comp.completeError(StateError(payload.toString()));
        }
      }
    });

    _isolate = await Isolate.spawn(_workerMain, _recvPort.sendPort);
    final initResult = await ready.future;
    _workerPort = initResult;

    // Verificar creacion del motor nativo dentro del Isolate
    final ping = await call<bool>('ping', const {});
    if (!ping) {
      throw StateError('No se pudo inicializar el motor nativo en el Worker Isolate.');
    }
  }

  Future<T> call<T>(String op, Map<String, Object?> args) async {
    if (_closed) throw StateError('RoutingEngineIsolate cerrado');
    if (_workerPort == null) await start();
    final int id = _nextId++;
    final comp = Completer<Object?>();
    _pending[id] = comp;
    _workerPort!.send(<Object?>[id, op, args]);
    final res = await comp.future;
    return res as T;
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    try {
      if (_workerPort != null) {
        await call<bool>('dispose', const {}).timeout(const Duration(milliseconds: 250));
      }
    } catch (_) {}
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _recvPort.close();
  }

  static void _workerMain(SendPort hostPort) {
    final port = ReceivePort();
    hostPort.send(port.sendPort);

    DirectNativeEngine? engine;
    String? initError;
    try {
      engine = DirectNativeEngine.create();
    } catch (e) {
      initError = e.toString();
    }

    port.listen((raw) {
      if (raw is! List || raw.length != 3) return;
      final int id = raw[0] as int;
      final String op = raw[1] as String;
      final Map<String, Object?> args = (raw[2] as Map).cast<String, Object?>();

      if (op == 'ping') {
        if (engine != null) {
          hostPort.send(<Object?>[id, true, true]);
        } else {
          hostPort.send(<Object?>[id, false, initError ?? 'Fallo desconocido al cargar DLL/SO']);
        }
        return;
      }
      if (engine == null) {
        hostPort.send(<Object?>[id, false, initError ?? 'Motor no inicializado']);
        return;
      }

      try {
        switch (op) {
          case 'dispose':
            engine.dispose();
            hostPort.send(<Object?>[id, true, true]);
            port.close();
            break;
          case 'reset':
            engine.reset();
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'cargarBinario':
            hostPort.send(<Object?>[id, true, engine.cargarBinario(args['ruta'] as String)]);
            break;
          case 'cargarArchivo':
            hostPort.send(<Object?>[id, true, engine.cargarArchivo(args['ruta'] as String)]);
            break;
          case 'fijarModo':
            engine.fijarModo(args['mascara'] as int);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'bloquearCalle':
            engine.bloquearCalle(args['a'] as int, args['b'] as int, args['estado'] as bool);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'bloquearEsquina':
            engine.bloquearEsquina(args['id'] as int, args['estado'] as bool);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'bloquearJiron':
            engine.bloquearJiron(args['jiron'] as String, args['estado'] as bool);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'agregarCalleManual':
            final res = engine.agregarCalleManual(
              uExt: args['uExt'] as int,
              vExt: args['vExt'] as int,
              latU: args['latU'] as double,
              lonU: args['lonU'] as double,
              latV: args['latV'] as double,
              lonV: args['lonV'] as double,
              metros: args['metros'] as double,
              nombreJiron: args['jiron'] as String,
              flagsVia: args['flags'] as int,
              layerName: args['layer'] as String,
            );
            hostPort.send(<Object?>[
              id,
              true,
              <String, int>{'edgeId': res.edgeId, 'uExt': res.uExt, 'vExt': res.vExt},
            ]);
            break;
          case 'eliminarCalle':
            engine.eliminarCalle(args['a'] as int, args['b'] as int);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'mapMatch':
            final sm = engine.mapMatch(
              lat: args['lat'] as double,
              lon: args['lon'] as double,
              headingDeg: args['heading'] as double,
              maxMeters: args['maxM'] as double,
              modeMask: args['mask'] as int,
            );
            hostPort.send(<Object?>[
              id,
              true,
              <String, Object?>{
                'found': sm.found,
                'edgeId': sm.edgeId,
                'uExt': sm.uExt,
                'vExt': sm.vExt,
                'fractionT': sm.fractionT,
                'lat': sm.punto.latitude,
                'lon': sm.punto.longitude,
                'distM': sm.distM,
                'flags': sm.flags,
                'isBlocked': sm.isBlocked,
                'jiron': sm.nombreJiron,
                'metros': sm.metrosArista,
              },
            ]);
            break;
          case 'calcularRutaProyectada':
            final oMap = (args['origin'] as Map).cast<String, Object?>();
            final origin = StopProjectionInput(
              stopId: oMap['stopId'] as int,
              nodeExt: oMap['nodeExt'] as int,
              edgeId: oMap['edgeId'] as int,
              fractionT: oMap['fractionT'] as double,
              lat: oMap['lat'] as double,
              lon: oMap['lon'] as double,
            );
            final dels = (args['deliveries'] as List).map((rawD) {
              final d = (rawD as Map).cast<String, Object?>();
              return StopProjectionInput(
                stopId: d['stopId'] as int,
                nodeExt: d['nodeExt'] as int,
                edgeId: d['edgeId'] as int,
                fractionT: d['fractionT'] as double,
                lat: d['lat'] as double,
                lon: d['lon'] as double,
              );
            }).toList();

            final rr = engine.calcularRutaProyectada(
              origin: origin,
              deliveries: dels,
              modeMask: args['mask'] as int,
              optimizeTime: args['optimizeTime'] as bool,
              transportMode: args['transportMode'] as int?,
            );
            final flatPoly = <double>[];
            for (final p in rr.polilinea) {
              flatPoly.add(p.latitude);
              flatPoly.add(p.longitude);
            }
            hostPort.send(<Object?>[
              id,
              true,
              <String, Object?>{
                'camino': rr.camino,
                'poly': flatPoly,
                'orden': rr.ordenEntregas,
                'inalc': rr.inalcanzables,
                'dist': rr.distanciaTotal,
                'timeS': rr.tiempoTotalS,
                'us': rr.tiempoCalculoUs,
                'exp': rr.nodosExpandidos,
                'solverCode': rr.solverCode,
              },
            ]);
            break;
          case 'fijarAlgoritmo':
            engine.fijarAlgoritmoRuteo(args['mode'] as int);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'fijarTransporte':
            engine.fijarTransporte((args['transportMode'] as int?) ?? 0);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'analizarGeoJson':
            final rep = engine.analizarGeoJsonCatastro(
              args['input'] as String,
              esInlineJson: args['inline'] as bool,
            );
            hostPort.send(<Object?>[id, true, _packReport(rep)]);
            break;
          case 'incorporarGeoJson':
            final rep = engine.incorporarGeoJsonCatastro(
              args['input'] as String,
              esInlineJson: args['inline'] as bool,
              layerName: args['layer'] as String,
            );
            hostPort.send(<Object?>[id, true, _packReport(rep)]);
            break;
          case 'quitarCapa':
            engine.quitarCapaCatastro(args['layer'] as String);
            hostPort.send(<Object?>[id, true, true]);
            break;
          case 'stats':
            final st = engine.obtenerEstadisticas();
            hostPort.send(<Object?>[
              id,
              true,
              <String, int>{
                'totalNodes': st.totalNodes,
                'baseNodes': st.baseNodes,
                'baseEdges': st.baseEdges,
                'totalEdges': st.totalEdges,
                'deltaVersion': st.deltaVersion,
              },
            ]);
            break;
          case 'buscarPrefijo':
            final hasRef = args['hasRef'] == true;
            final refPt = hasRef
                ? LatLng((args['refLat'] as num).toDouble(), (args['refLon'] as num).toDouble())
                : null;
            final br = engine.buscarPrefijo(
              args['query'] as String,
              kindMask: args['mask'] as int,
              limit: args['limit'] as int,
              puntoReferencia: refPt,
            );
            hostPort.send(<Object?>[
              id,
              true,
              <String, Object?>{
                'us': br.queryUs,
                'hits': br.hits
                    .map((h) => <Object?>[
                          h.kind.index,
                          h.id,
                          h.punto.latitude,
                          h.punto.longitude,
                          h.aux,
                          h.nombre,
                          h.subtitulo,
                        ])
                    .toList(),
              },
            ]);
            break;
          case 'bloomCodCat':
            hostPort.send(<Object?>[
              id,
              true,
              engine.existeCodigoCatastralBloom(args['cod'] as String),
            ]);
            break;
          case 'searchStats':
            final ss = engine.obtenerEstadisticasBusqueda();
            hostPort.send(<Object?>[
              id,
              true,
              <String, int>{
                'bloomBits': ss.bloomBits,
                'bloomHashes': ss.bloomHashes,
                'bloomRejections': ss.bloomRejections,
                'bplusEntries': ss.bplusEntries,
                'bplusLeaves': ss.bplusLeaves,
                'bplusHeight': ss.bplusHeight,
              },
            ]);
            break;
          case 'centroJiron':
            final hasRefJ = args['hasRef'] == true;
            final refPtJ = hasRefJ
                ? LatLng((args['refLat'] as num).toDouble(), (args['refLon'] as num).toDouble())
                : null;
            final cj = engine.centroJiron(args['jiron'] as String, puntoReferencia: refPtJ);
            hostPort.send(<Object?>[
              id,
              true,
              cj == null ? null : <double>[cj.latitude, cj.longitude],
            ]);
            break;
          case 'coordNodo':
            final cn = engine.obtenerCoordNodo(args['id'] as int);
            hostPort.send(<Object?>[
              id,
              true,
              cn == null
                  ? null
                  : <Object?>[cn.punto.latitude, cn.punto.longitude, cn.nombre],
            ]);
            break;
          case 'exportGeoJson':
            final gj = engine.exportarGeoJsonCapa(
              tipoCapa: args['tipo'] as int,
              minLat: args['minLat'] as double,
              minLon: args['minLon'] as double,
              maxLat: args['maxLat'] as double,
              maxLon: args['maxLon'] as double,
              maxItems: args['maxItems'] as int,
            );
            hostPort.send(<Object?>[id, true, gj]);
            break;
          case 'exportJironGeoJson':
            final hasRefE = args['hasRef'] == true;
            final refPtE = hasRefE
                ? LatLng((args['refLat'] as num).toDouble(), (args['refLon'] as num).toDouble())
                : null;
            final gjJ = engine.exportarJironGeoJson(
              args['jiron'] as String,
              puntoReferencia: refPtE,
            );
            hostPort.send(<Object?>[id, true, gjJ]);
            break;
          case 'exportAristaGeoJson':
            final gjA = engine.exportarAristaGeoJson(args['edgeId'] as int);
            hostPort.send(<Object?>[id, true, gjA]);
            break;
          case 'rutaAlternativa':
            final oA = (args['origin'] as Map).cast<String, Object?>();
            final tA = (args['target'] as Map).cast<String, Object?>();
            final alt = engine.calcularRutaAlternativa(
              origin: StopProjectionInput(
                stopId: oA['stopId'] as int,
                nodeExt: oA['nodeExt'] as int,
                edgeId: oA['edgeId'] as int,
                fractionT: oA['fractionT'] as double,
                lat: oA['lat'] as double,
                lon: oA['lon'] as double,
              ),
              target: StopProjectionInput(
                stopId: tA['stopId'] as int,
                nodeExt: tA['nodeExt'] as int,
                edgeId: tA['edgeId'] as int,
                fractionT: tA['fractionT'] as double,
                lat: tA['lat'] as double,
                lon: tA['lon'] as double,
              ),
              modeMask: args['mask'] as int,
              optimizeTime: args['optimizeTime'] as bool,
              transportMode: args['transportMode'] as int?,
            );
            final flatA = <double>[];
            for (final p in alt.polilinea) {
              flatA.add(p.latitude);
              flatA.add(p.longitude);
            }
            hostPort.send(<Object?>[
              id,
              true,
              <String, Object?>{
                'found': alt.found,
                'poly': flatA,
                'dist': alt.distanciaTotal,
                'timeS': alt.tiempoTotalS,
                'us': alt.computeTimeUs,
              },
            ]);
            break;
          case 'extraerManiobras':
            final steps = engine.extraerManiobrasUltimaRuta(
              routeIndex: args['routeIndex'] as int,
            );
            hostPort.send(<Object?>[
              id,
              true,
              steps
                  .map((s) => <Object?>[
                        s.type,
                        s.punto.latitude,
                        s.punto.longitude,
                        s.distanceM,
                        s.durationS,
                        s.bearingBefore,
                        s.bearingAfter,
                        s.streetName,
                      ])
                  .toList(),
            ]);
            break;
          case 'etasModos':
            final oE = (args['origin'] as Map).cast<String, Object?>();
            final dE = (args['deliveries'] as List).map((rawD) {
              final d = (rawD as Map).cast<String, Object?>();
              return StopProjectionInput(
                stopId: d['stopId'] as int,
                nodeExt: d['nodeExt'] as int,
                edgeId: d['edgeId'] as int,
                fractionT: d['fractionT'] as double,
                lat: d['lat'] as double,
                lon: d['lon'] as double,
              );
            }).toList();
            final et = engine.calcularEtasModos(
              origin: StopProjectionInput(
                stopId: oE['stopId'] as int,
                nodeExt: oE['nodeExt'] as int,
                edgeId: oE['edgeId'] as int,
                fractionT: oE['fractionT'] as double,
                lat: oE['lat'] as double,
                lon: oE['lon'] as double,
              ),
              deliveries: dE,
            );
            hostPort.send(<Object?>[
              id,
              true,
              <double>[
                et.autoS,
                et.motoS,
                et.biciS,
                et.caminandoS,
                et.autoM,
                et.motoM,
                et.biciM,
                et.caminandoM,
              ],
            ]);
            break;
          default:
            hostPort.send(<Object?>[id, false, 'Operacion desconocida: $op']);
        }
      } catch (e) {
        hostPort.send(<Object?>[id, false, e.toString()]);
      }
    });
  }

  static Map<String, Object?> _packReport(CadastreAnalyzeOutput r) => <String, Object?>{
        'ok': r.ok,
        'utm': r.wasUtm19s,
        'nodes': r.nodesAdded,
        'edges': r.edgesAdded,
        'intersections': r.intersectionsCreated,
        'dangles': r.danglesSnapped,
        'isolated': r.isolatedComponents,
        'meters': r.totalMeters,
        'crs': r.detectedCrs,
        'err': r.errorMessage,
      };
}
