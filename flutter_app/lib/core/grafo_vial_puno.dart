import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';

import '../models/calle_edge.dart';
import '../models/esquina_node.dart';
import '../models/modo_transporte.dart';
import '../models/resaltado_busqueda.dart';
import '../models/ruta_resultado.dart';
import 'engine/routing_engine_client.dart';
import 'engine/routing_ffi_raw.dart';
import 'geo_utils.dart';
import 'gestor_mapa_offline.dart';
import 'native_routing_bindings.dart';
import 'storage/municipal_persistence.dart';
import 'texto_utils.dart';

class AccionCatastro {
  final CalleEdge calleCreada;
  final List<int> idsNodosCreados;
  final List<CalleEdge> callesSubdivididasCreadas;
  final List<CalleEdge> callesOriginalesReemplazadas;

  const AccionCatastro({
    required this.calleCreada,
    required this.idsNodosCreados,
    this.callesSubdivididasCreadas = const [],
    this.callesOriginalesReemplazadas = const [],
  });
}

class ResultadoAnalisisGeoJson {
  final String nombreArchivo;
  final int totalEsquinas;
  final int totalCalles;
  final double metrosTotales;
  final List<EsquinaNode> esquinas;
  final List<CalleEdge> calles;
  final bool wasUtm19s;
  final int intersectionsCreated;
  final int danglesSnapped;
  final int isolatedComponents;
  final String detectedCrs;
  final String? rutaOContenido;
  final bool esInline;

  const ResultadoAnalisisGeoJson({
    required this.nombreArchivo,
    required this.totalEsquinas,
    required this.totalCalles,
    required this.metrosTotales,
    required this.esquinas,
    required this.calles,
    this.wasUtm19s = false,
    this.intersectionsCreated = 0,
    this.danglesSnapped = 0,
    this.isolatedComponents = 0,
    this.detectedCrs = 'EPSG:4326 (WGS84)',
    this.rutaOContenido,
    this.esInline = false,
  });
}

enum TipoEnganche {
  esquinaExistente,
  cuadraExistente,
  nuevoConectado,
}

class EngancheVial {
  final TipoEnganche tipo;
  final LatLng posicion;
  final int? idEsquina;
  final CalleEdge? cuadraBase;

  const EngancheVial({
    required this.tipo,
    required this.posicion,
    this.idEsquina,
    this.cuadraBase,
  });
}

class PropuestaNuevaCalle {
  final EngancheVial inicio;
  final EngancheVial fin;
  final double metros;

  const PropuestaNuevaCalle({
    required this.inicio,
    required this.fin,
    required this.metros,
  });
}

/// Controlador central del Grafo Vial Dinámico de la Región Puno sincronizado con C++20 FFI.
class GrafoVialPuno extends ChangeNotifier {
  final NativeRoutingBindings _bindings = NativeRoutingBindings.instance;
  final RoutingEngineClient _isolateClient = RoutingEngineClient();
  final MunicipalPersistence _persistencia = const MunicipalPersistence();
  bool _usarIsolate = false;
  bool _disposed = false;
  String? _errorMotorNativo;
  double _ultimoCalculoUs = 0.0;

  GraphStatsOutput _graphStats = const GraphStatsOutput(
    totalNodes: 0,
    baseNodes: 0,
    baseEdges: 0,
    totalEdges: 0,
    deltaVersion: 0,
  );
  SearchIndexStats _searchStats = SearchIndexStats.empty;
  double _ultimaBusquedaUs = 0.0;
  String? _rutaBinarioCargado;
  String? get rutaBinarioCargado => _rutaBinarioCargado;
  double _tiempoCargaIsolateMs = 0.0;

  String _bloqueosGeoJson = '{"type":"FeatureCollection","features":[]}';
  String _catastroGeoJson = '{"type":"FeatureCollection","features":[]}';
  Map<String, Object?>? _mascaraCatastroPolygon;
  String _mallaDebugGeoJson = '{"type":"FeatureCollection","features":[]}';
  String _nodosDebugGeoJson = '{"type":"FeatureCollection","features":[]}';
  String _onewayGeoJson = '{"type":"FeatureCollection","features":[]}';
  List<SearchHit> _jironesIniciales = const [];
  List<SearchHit> _poisIniciales = const [];

  final Map<int, EsquinaNode> _esquinas = {};
  final List<CalleEdge> _calles = [];
  final Map<String, CalleEdge> _indiceCalles = {};
  final Map<String, String> _claveCalleAJiron = {};
  final Set<String> _jirones = {};

  // Seguimiento de modificaciones incrementales sobre el grafo binario base
  final Map<String, CalleEdge> _aristasBaseReemplazadas = {};
  final List<(int, int)> _subTramosVirtualesActivos = [];

  final Set<String> _jironesBloqueados = {};
  final Set<int> _esquinasBloqueadas = {};
  final Set<String> _callesBloqueadas = {};

  ModoTransporte _modoTransporte = ModoTransporte.auto;
  bool _modoRepartidor = false;
  int? _origenSeleccionado;
  int? _origenInicialReparto;
  bool _enRutaRegresoOrigen = false;
  final List<int> _entregasSeleccionadas = [];
  final List<int> _entregasCompletadas = [];
  bool _usarRutaAlternativa = false;
  int _rutaCalcSeq = 0;
  RutaResultado _rutaResultado = RutaResultado.vacio();

  final List<String> _capasCatastroCargadas = [];
  final List<AccionCatastro> _historialDibujo = [];

  int _nextCustomNodeId = 90000;
  int _nextVirtualNodeId = 200000;
  int _contadorCallesNuevas = 1;
  bool _cargandoRed = true;
  int _nodosEvaluadosUltimaRuta = 0;
  int _algoritmoRuteo = 0; // 0=Dijkstra Min-Heap + SA 2-opt (U.II), 1=Dijkstra Min-Heap + TSP Voraz (U.I)
  bool _motorInicializado = false;
  Set<int> _virtualesSincronizados = {};
  bool _persistenciaHabilitada = false;

  // Estado de versión del paquete catastral (Flujo OTA manifest.json -> binario/catastro)
  int _versionCatastroLocal = 1;
  final int _versionCatastroRemota = 2;

  // Getters de lectura
  RoutingEngineClient get isolateClient => _isolateClient;
  bool get usaIsolateNativo => _usarIsolate;
  double get tiempoCargaIsolateMs => _tiempoCargaIsolateMs;
  SearchIndexStats get estadisticasBusqueda => _searchStats;
  double get ultimaBusquedaUs => _ultimaBusquedaUs;
  String get bloqueosGeoJson => _bloqueosGeoJson;
  String get catastroGeoJson => _catastroGeoJson;
  Map<String, Object?>? get mascaraCatastroPolygon => _mascaraCatastroPolygon;
  String get mallaDebugGeoJson => _mallaDebugGeoJson;
  String get nodosDebugGeoJson => _nodosDebugGeoJson;
  String get onewayGeoJson => _onewayGeoJson;
  List<SearchHit> get jironesIniciales => _jironesIniciales;
  List<SearchHit> get poisIniciales => _poisIniciales;
  Map<int, EsquinaNode> get esquinas => _esquinas;
  List<CalleEdge> get calles => _calles;
  Map<String, CalleEdge> get indiceCalles => _indiceCalles;
  Set<String> get jirones => _jirones;

  int get totalEsquinasGrafo =>
      _usarIsolate && _graphStats.totalNodes > 0 ? _graphStats.totalNodes : _esquinas.length;

  int get totalCallesGrafo =>
      _usarIsolate && _graphStats.totalEdges > 0 ? _graphStats.totalEdges : _calles.length;

  int get totalAristasBaseGrafo =>
      _usarIsolate && _graphStats.baseEdges > 0 ? _graphStats.baseEdges : _calles.length;

  Set<String> get jironesBloqueados => _jironesBloqueados;
  Set<int> get esquinasBloqueadas => _esquinasBloqueadas;
  Set<String> get callesBloqueadas => _callesBloqueadas;

  ModoTransporte get modoTransporte => _modoTransporte;
  bool get modoRepartidor => _modoRepartidor;
  int? get origenSeleccionado => _origenSeleccionado;
  int? get origenInicialReparto => _origenInicialReparto;
  bool get enRutaRegresoOrigen => _enRutaRegresoOrigen;
  List<int> get entregasSeleccionadas => _entregasSeleccionadas;
  List<int> get entregasCompletadas => List.unmodifiable(_entregasCompletadas);
  bool get usarRutaAlternativa => _usarRutaAlternativa;
  RutaResultado get rutaResultado => _rutaResultado;
  List<LatLng> get puntosPolilineaActiva =>
      (_usarRutaAlternativa && _rutaResultado.alternativa != null)
          ? _rutaResultado.alternativa!.puntosPolilinea
          : _rutaResultado.puntosPolilinea;
  double get distanciaActiva =>
      (_usarRutaAlternativa && _rutaResultado.alternativa != null)
          ? _rutaResultado.alternativa!.distanciaTotal
          : _rutaResultado.distanciaTotal;
  double get duracionActivaSegundos {
    if (_usarRutaAlternativa && _rutaResultado.alternativa != null) {
      final alt = _rutaResultado.alternativa!;
      if (alt.duracionSegundos > 0) return alt.duracionSegundos;
      return _modoTransporte.calcularDuracion(alt.distanciaTotal).inSeconds.toDouble();
    }
    final priS = _rutaResultado.duracionSegundos > 0
        ? _rutaResultado.duracionSegundos
        : (_rutaResultado.etasPorModoSegundos[_modoTransporte.index] ?? 0.0);
    if (priS > 0) return priS;
    return _modoTransporte
        .calcularDuracion(_rutaResultado.distanciaTotal, ruta: _rutaResultado)
        .inSeconds
        .toDouble();
  }
  List<InstruccionVial> get instruccionesActivas =>
      (_usarRutaAlternativa &&
              _rutaResultado.alternativa != null &&
              _rutaResultado.alternativa!.maniobras.isNotEmpty)
          ? _rutaResultado.alternativa!.maniobras
          : _rutaResultado.instrucciones;
  List<String> get capasCatastroCargadas => _capasCatastroCargadas;
  List<AccionCatastro> get historialDibujo => _historialDibujo;

  bool get cargandoRed => _cargandoRed;
  bool get esMock => _usarIsolate ? false : _bindings.esMock;
  String? get errorMotorNativo => _errorMotorNativo;
  double get ultimoCalculoUs => _ultimoCalculoUs;
  String get modoMotor {
    if (_errorMotorNativo != null) return 'Error Motor Nativo';
    if (_usarIsolate) return 'Motor C++20 CSR (Worker Isolate)';
    return _bindings.modoMotor;
  }
  int get nodosEvaluadosUltimaRuta => _nodosEvaluadosUltimaRuta;
  int get algoritmoRuteo => _algoritmoRuteo;
  int get contadorCallesNuevas => _contadorCallesNuevas;
  int get versionCatastroLocal => _versionCatastroLocal;
  int get versionCatastroRemota => _versionCatastroRemota;
  bool get actualizacionCatastroDisponible => _versionCatastroLocal < _versionCatastroRemota;

  int get totalBloqueosActivos =>
      _jironesBloqueados.length + _callesBloqueadas.length + _esquinasBloqueadas.length;

  /// Obtiene una esquina si está materializada en el mapa actual.
  EsquinaNode? obtenerEsquina(int id) => _esquinas[id];

  /// Resuelve una cuadra entre `u` y `v` desde las aristas personalizadas cargadas en memoria.
  CalleEdge? resolverCalleEntre(int u, int v) {
    final clave = u < v ? '$u-$v' : '$v-$u';
    return _indiceCalles[clave];
  }

  /// Actualiza el modo de transporte (Auto/Moto respetan `oneway` y evitan peatonales) y recalcula.
  void fijarModoTransporte(ModoTransporte nuevoModo) {
    if (_modoTransporte == nuevoModo) return;
    _modoTransporte = nuevoModo;
    if (_usarIsolate && _isolateClient.estaIniciado) {
      unawaited(_isolateClient.fijarModo(nuevoModo.mascaraMotor));
      unawaited(_isolateClient.fijarTransporte(nuevoModo.index));
    } else {
      _bindings.fijarMascaraModo(nuevoModo.mascaraMotor);
    }
    recalcularRuta();
  }

  /// Determina si una cuadra o sub-tramo está bloqueado por cuadra, jirón o esquina.
  bool esCalleBloqueada(CalleEdge calle) {
    if (calle.estaBloqueada) return true;
    final claveB = calle.claveBloqueo;
    if (_callesBloqueadas.contains(claveB) || _callesBloqueadas.contains(calle.clave)) {
      return true;
    }
    if (_jironesBloqueados.contains(calle.nombreJiron)) {
      return true;
    }
    if (_esquinasBloqueadas.contains(calle.origen) ||
        _esquinasBloqueadas.contains(calle.destino)) {
      return true;
    }
    return false;
  }

  /// Determina si una esquina (o nodo virtual sobre calle cerrada) está bloqueada en O(1).
  bool esNodoBloqueado(int idNodo) {
    if (_esquinasBloqueadas.contains(idNodo)) return true;
    final nodo = _esquinas[idNodo];
    if (nodo == null) return false;
    if (nodo.estaBloqueada) return true;
    if (nodo.esVirtual && nodo.claveCalleBase != null) {
      final claveBase = nodo.claveCalleBase!;
      if (_callesBloqueadas.contains(claveBase)) return true;
      final jiron = _nombreJironDeClave(claveBase);
      if (jiron != null && _jironesBloqueados.contains(jiron)) {
        return true;
      }
    }
    return false;
  }

  String? _nombreJironDeClave(String clave) => _claveCalleAJiron[clave];

  Future<String?> leerContenidoAsset(String rutaRelativa) async {
    final rutaDisco = NativeRoutingBindings.resolverRutaArchivo(rutaRelativa);
    if (rutaDisco != null) {
      try {
        return await File(rutaDisco).readAsString();
      } catch (_) {}
    }
    for (final prefijo in ['../', '']) {
      try {
        return await rootBundle.loadString('$prefijo$rutaRelativa');
      } catch (_) {}
    }
    return null;
  }

  /// Carga la red vial regional completa desde `puno_region_v2.prv2` en el Worker Isolate C++20
  /// (cero duplicación en Dart) y prepara los índices GeoJSON y Bloom+B+Tree para MapLibre GL.
  Future<void> cargarRedRegional({bool cargarRutaInicial = false}) =>
      cargarRedVialDePuno(cargarRutaInicial: cargarRutaInicial);

  Future<void> cargarRedVialDePuno({bool cargarRutaInicial = false}) async {
    _cargandoRed = true;
    _persistenciaHabilitada = true;
    _errorMotorNativo = null;
    notifyListeners();

    _esquinas.clear();
    _calles.clear();
    _indiceCalles.clear();
    _claveCalleAJiron.clear();
    _jirones.clear();
    _aristasBaseReemplazadas.clear();
    _subTramosVirtualesActivos.clear();
    _rutaBinarioCargado = null;

    // 1. Iniciar Worker Isolate persistente con libreria nativa C++20 (cero Mock silencioso)
    try {
      await _isolateClient.iniciar();
      if (_disposed) {
        await _isolateClient.dispose();
        return;
      }
      _usarIsolate = true;
      await _isolateClient.reiniciar();
      await _isolateClient.fijarModo(_modoTransporte.mascaraMotor);
      await _isolateClient.fijarTransporte(_modoTransporte.index);
      if (_algoritmoRuteo != 0) {
        await _isolateClient.fijarAlgoritmoRuteo(_algoritmoRuteo);
      }
    } on NativeEngineLoadException catch (e) {
      if (_disposed) return;
      _usarIsolate = false;
      _errorMotorNativo = e.toString();
    } catch (e) {
      if (_disposed) return;
      _usarIsolate = false;
      _errorMotorNativo = 'Error al iniciar Worker Isolate C++: $e';
    }
    if (_disposed) return;

    // Preparar pmtiles offline para MapLibre sin bloquear UI
    unawaited(GestorMapaOffline.instance.asegurarPmtilesBase());

    final sw = Stopwatch()..start();
    final rutaPrv2 = await GestorMapaOffline.instance.asegurarBinarioPrv2();
    bool cargadoBinario = false;
    if (_usarIsolate && rutaPrv2 != null) {
      cargadoBinario = await _isolateClient.cargarBinario(rutaPrv2);
      sw.stop();
      _tiempoCargaIsolateMs = sw.elapsedMicroseconds / 1000.0;
      if (cargadoBinario) {
        _rutaBinarioCargado = rutaPrv2;
        _graphStats = await _isolateClient.obtenerEstadisticas();
        _nextCustomNodeId = math.max(_nextCustomNodeId, _graphStats.baseNodes + 1000);
        _nextVirtualNodeId = math.max(_nextVirtualNodeId, _graphStats.baseNodes + 100000);

        final initPois = await _isolateClient.buscarPrefijo('', kindMask: 2, limit: 25);
        final initJirones = await _isolateClient.buscarPrefijo('', kindMask: 1, limit: 35);
        _poisIniciales = initPois?.hits ?? const [];
        _jironesIniciales = initJirones?.hits ?? const [];
        for (final hit in _poisIniciales) {
          _esquinas[hit.id] = EsquinaNode(
            id: hit.id,
            nombre: hit.nombre,
            posicion: hit.punto,
            esPoi: true,
          );
        }
        for (final hit in _jironesIniciales) {
          _jirones.add(hit.nombre);
        }
        _searchStats = await _isolateClient.obtenerEstadisticasBusqueda();
      }
    }

    // Fallback a GeoJSON si no se encontró el paquete PRV2
    if (!cargadoBinario) {
      final miniGeoJson = await leerContenidoAsset('assets/data/sample_puno_mini.geojson');
      if (miniGeoJson != null && miniGeoJson.isNotEmpty) {
        parsearGeoJsonEnMemoria(miniGeoJson, esCatastro: false);
        if (_usarIsolate) {
          final rutaMini = NativeRoutingBindings.resolverRutaArchivo('assets/data/sample_puno_mini.geojson');
          if (rutaMini != null) await _isolateClient.cargarArchivo(rutaMini);
        } else if (!_bindings.esMock) {
          for (final e in _esquinas.values) {
            _bindings.agregarEsquina(e.id, e.nombre);
          }
          for (final c in _calles) {
            _bindings.agregarCalle(c.origen, c.destino, c.metros, c.nombreJiron, flagsVia: c.flags);
          }
        }
      }
    }

    if (_disposed) return;
    await _restaurarEstadoMunicipalPersistido();
    if (_disposed) return;

    if (_usarIsolate && cargadoBinario) {
      await refrescarOverlaysGeoJsonAsync(notificar: false);
    }

    _cargandoRed = false;
    _motorInicializado = true;
    _virtualesSincronizados = {};
    if (cargarRutaInicial) {
      await cargarPresetUnapTerminalAsync(notificar: false);
    } else {
      _origenSeleccionado = null;
      _entregasSeleccionadas.clear();
      _rutaResultado = RutaResultado.vacio();
    }
    notifyListeners();

    unawaited(GestorMapaOffline.instance.consultarManifestEnSegundoPlano());
  }

  void parsearGeoJsonEnMemoria(String jsonStr, {required bool esCatastro}) {
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    final features = (decoded['features'] as List<dynamic>?) ?? const [];

    // 1. Points (Esquinas / Intersecciones)
    for (final raw in features) {
      final feat = raw as Map<String, dynamic>;
      final geom = feat['geometry'] as Map<String, dynamic>?;
      if (geom == null || geom['type'] != 'Point') continue;
      final props = (feat['properties'] as Map<String, dynamic>?) ?? const {};
      final coords = geom['coordinates'] as List<dynamic>;
      if (coords.length < 2) continue;

      final lon = (coords[0] as num).toDouble();
      final lat = (coords[1] as num).toDouble();
      final id = (props['id'] as num?)?.toInt();
      if (id == null) continue;

      final nombre = (props['nombre'] ?? props['name'] ?? 'Intersección #$id').toString();
      final esPoi = (props['poi'] == 1 || props['poi'] == true || id <= 20);
      final flagCatastro = esCatastro || (props['catastro'] == 1 || props['catastro'] == true);

      _esquinas[id] = EsquinaNode(
        id: id,
        nombre: nombre,
        posicion: LatLng(lat, lon),
        estaBloqueada: _esquinasBloqueadas.contains(id),
        esPoi: esPoi,
        esCatastro: flagCatastro,
      );
    }

    // 2. LineStrings (Cuadras reales con geometría)
    for (final raw in features) {
      final feat = raw as Map<String, dynamic>;
      final geom = feat['geometry'] as Map<String, dynamic>?;
      if (geom == null || geom['type'] != 'LineString') continue;
      final props = (feat['properties'] as Map<String, dynamic>?) ?? const {};
      final rawCoords = geom['coordinates'] as List<dynamic>;
      if (rawCoords.length < 2) continue;

      final origen = (props['origen'] ?? props['source']) as num?;
      final destino = (props['destino'] ?? props['target']) as num?;
      if (origen == null || destino == null) continue;

      int u = origen.toInt();
      int v = destino.toInt();
      final jiron = sanitizarNombreVia(
        (props['jiron'] ?? props['nombre_jiron'] ?? props['name'])?.toString(),
      );
      final flagCatastro = esCatastro || (props['catastro'] == 1 || props['catastro'] == true);

      final owRaw = props['oneway']?.toString().trim().toLowerCase() ?? '';
      final juncRaw = props['junction']?.toString().trim().toLowerCase() ?? '';
      final esOnewayInverso = owRaw == '-1' || owRaw == 'reverse';
      final esOneway = esOnewayInverso ||
          owRaw == 'yes' ||
          owRaw == 'true' ||
          owRaw == '1' ||
          juncRaw == 'roundabout' ||
          juncRaw == 'circular';

      final geometriaRaw = <LatLng>[];
      for (final pt in rawCoords) {
        final pair = pt as List<dynamic>;
        geometriaRaw.add(LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble()));
      }
      final geometria = esOnewayInverso ? geometriaRaw.reversed.toList() : geometriaRaw;
      if (esOnewayInverso) {
        final tmp = u;
        u = v;
        v = tmp;
      }

      double metros = (props['metros'] as num?)?.toDouble() ?? 0.0;
      if (metros <= 0.0) {
        for (int i = 0; i + 1 < geometria.length; i++) {
          metros += distanciaHaversine(geometria[i], geometria[i + 1]);
        }
      }

      final clave = u < v ? '$u-$v' : '$v-$u';
      final bloqueada = _callesBloqueadas.contains(clave) ||
          _jironesBloqueados.contains(jiron) ||
          _esquinasBloqueadas.contains(u) ||
          _esquinasBloqueadas.contains(v);

      final calle = CalleEdge(
        origen: u,
        destino: v,
        metros: metros,
        nombreJiron: jiron,
        estaBloqueada: bloqueada,
        geometria: geometria,
        esCatastro: flagCatastro,
        flags: esOneway ? 1 : 0,
      );

      _calles.add(calle);
      _indiceCalles[calle.clave] = calle;
      _claveCalleAJiron[calle.clave] = jiron;
      _jirones.add(jiron);
    }
  }

  /// Actualiza el campo `estaBloqueada` en todas las aristas y nodos en memoria.
  void _actualizarFlagsBloqueoEnMemoria() {
    for (final entry in _esquinas.entries.toList()) {
      final id = entry.key;
      final nodo = entry.value;
      final bloq = _esquinasBloqueadas.contains(id) ||
          (nodo.esVirtual &&
              nodo.claveCalleBase != null &&
              (_callesBloqueadas.contains(nodo.claveCalleBase!) ||
                  (_nombreJironDeClave(nodo.claveCalleBase!) != null &&
                      _jironesBloqueados.contains(_nombreJironDeClave(nodo.claveCalleBase!)!))));
      if (nodo.estaBloqueada != bloq) {
        _esquinas[id] = nodo.copyWith(estaBloqueada: bloq);
      }
    }

    for (int i = 0; i < _calles.length; i++) {
      final c = _calles[i];
      final bloq = _callesBloqueadas.contains(c.claveBloqueo) ||
          _callesBloqueadas.contains(c.clave) ||
          _jironesBloqueados.contains(c.nombreJiron) ||
          _esquinasBloqueadas.contains(c.origen) ||
          _esquinasBloqueadas.contains(c.destino);
      if (c.estaBloqueada != bloq) {
        _calles[i] = c.copyWith(estaBloqueada: bloq);
      }
    }

    for (final entry in _indiceCalles.entries.toList()) {
      final sc = entry.value;
      final bloq = _callesBloqueadas.contains(sc.claveBloqueo) ||
          _callesBloqueadas.contains(sc.clave) ||
          _jironesBloqueados.contains(sc.nombreJiron) ||
          _esquinasBloqueadas.contains(sc.origen) ||
          _esquinasBloqueadas.contains(sc.destino);
      if (sc.estaBloqueada != bloq) {
        _indiceCalles[entry.key] = sc.copyWith(estaBloqueada: bloq);
      }
    }
  }

  /// Sincroniza el grafo con el motor C++ solo si cambiaron las paradas virtuales o si se fuerza.
  void sincronizarMotor({bool forzar = false, bool notificar = true}) {
    final nodosActivos = <int>{
      ?_origenSeleccionado,
      ..._entregasSeleccionadas,
    };
    final nodosConservar = <int>{
      ...nodosActivos,
      ?_origenInicialReparto,
      ..._entregasCompletadas,
    };
    _esquinas.removeWhere((id, n) => n.esVirtual && !nodosConservar.contains(id));

    for (final id in nodosActivos) {
      obtenerEsquina(id);
    }

    final virtualesActuales = <int>{};
    for (final id in nodosActivos) {
      final n = _esquinas[id];
      if (n != null && n.esVirtual) {
        virtualesActuales.add(id);
      }
    }

    if (_usarIsolate) {
      // Con paradas proyectadas estilo OSRM/Valhalla no mutamos el grafo CSR.
      _actualizarFlagsBloqueoEnMemoria();
      recalcularRuta(notificar: notificar);
      return;
    }

    if (forzar || !_motorInicializado || !setEquals(_virtualesSincronizados, virtualesActuales)) {
      _sincronizarMotorInterno();
      _virtualesSincronizados = virtualesActuales;
      _motorInicializado = true;
    }
    recalcularRuta(notificar: notificar);
  }

  void _sincronizarMotorInterno() {
    final nodosActivos = <int>{
      ?_origenSeleccionado,
      ..._entregasSeleccionadas,
    };
    final nodosConservar = <int>{
      ...nodosActivos,
      ?_origenInicialReparto,
      ..._entregasCompletadas,
    };
    _esquinas.removeWhere((id, n) => n.esVirtual && !nodosConservar.contains(id));

    // Modo GeoJSON clásico (pruebas unitarias y archivos GeoJSON sintéticos)
    _bindings.reiniciarMotor();
    _bindings.fijarMascaraModo(_modoTransporte.mascaraMotor);

    final virtualesPorCalle = <String, List<EsquinaNode>>{};
    for (final id in nodosActivos) {
      final n = _esquinas[id];
      if (n != null && n.esVirtual && n.claveCalleBase != null) {
        (virtualesPorCalle[n.claveCalleBase!] ??= []).add(n);
      }
    }

    for (final e in _esquinas.values) {
      _bindings.agregarEsquina(e.id, e.nombre);
    }

    _indiceCalles.clear();
    for (int i = 0; i < _calles.length; i++) {
      final calle = _calles[i];
      final bloqBase = _callesBloqueadas.contains(calle.claveBloqueo) ||
          _callesBloqueadas.contains(calle.clave) ||
          _jironesBloqueados.contains(calle.nombreJiron) ||
          _esquinasBloqueadas.contains(calle.origen) ||
          _esquinasBloqueadas.contains(calle.destino);

      if (calle.estaBloqueada != bloqBase) {
        _calles[i] = calle.copyWith(estaBloqueada: bloqBase);
      }
      final calleActual = _calles[i];
      _claveCalleAJiron[calleActual.clave] = calleActual.nombreJiron;

      final vs = virtualesPorCalle[calleActual.clave];
      if (vs == null || vs.isEmpty) {
        _bindings.agregarCalle(
          calleActual.origen,
          calleActual.destino,
          calleActual.metros,
          calleActual.nombreJiron,
          flagsVia: calleActual.flags,
        );
        _indiceCalles[calleActual.clave] = calleActual;
      } else {
        _subdividirCalleConVirtuales(calleActual, vs, bloqBase);
      }
    }

    for (final j in _jironesBloqueados) {
      _bindings.bloquearJiron(j, true);
    }
    for (final claveBloq in _callesBloqueadas) {
      for (final sc in _indiceCalles.values) {
        if (sc.claveBloqueo == claveBloq || sc.clave == claveBloq) {
          _bindings.bloquearCalle(sc.origen, sc.destino, true);
        }
      }
    }
    for (final e in _esquinasBloqueadas) {
      _bindings.bloquearEsquina(e, true);
    }

    _actualizarFlagsBloqueoEnMemoria();
  }

  void _subdividirCalleConVirtuales(
    CalleEdge calleActual,
    List<EsquinaNode> vs,
    bool bloqBase, {
    bool registrarSubTramos = false,
  }) {
    vs.sort((a, b) => a.fraccion.compareTo(b.fraccion));
    final ptsBase = geometriaDeCalle(calleActual);
    if (ptsBase.length < 2) return;

    int nodoPrev = calleActual.origen;
    ProyeccionSegmento proyPrev = ProyeccionSegmento(
      punto: ptsBase.first,
      indiceTramo: 0,
      distanciaMetros: 0,
      metrosDesdeInicio: 0,
      metrosTotales: calleActual.metros,
    );

    for (final v in vs) {
      final proyV = proyectarPuntoEnPolilinea(v.posicion, ptsBase) ?? proyPrev;
      final subGeo = cortarPolilinea(ptsBase, proyPrev, proyV);
      final subMetros = longitudPolilineaMetros(subGeo).clamp(0.5, double.infinity);

      final subCalle = CalleEdge(
        origen: nodoPrev,
        destino: v.id,
        metros: subMetros,
        nombreJiron: calleActual.nombreJiron,
        estaBloqueada: bloqBase,
        geometria: subGeo,
        esCatastro: calleActual.esCatastro,
        fuente: calleActual.fuente,
        claveBase: calleActual.clave,
        clase: calleActual.clase,
        flags: calleActual.flags,
      );
      _bindings.agregarCalle(
        nodoPrev,
        v.id,
        subMetros,
        calleActual.nombreJiron,
        flagsVia: calleActual.flags,
      );
      if (bloqBase) {
        _bindings.bloquearCalle(nodoPrev, v.id, true);
      }
      if (registrarSubTramos) {
        _subTramosVirtualesActivos.add((nodoPrev, v.id));
      }
      _indiceCalles[subCalle.clave] = subCalle;

      nodoPrev = v.id;
      proyPrev = proyV;
    }

    final proyFin = ProyeccionSegmento(
      punto: ptsBase.last,
      indiceTramo: math.max(0, ptsBase.length - 2),
      distanciaMetros: 0,
      metrosDesdeInicio: calleActual.metros,
      metrosTotales: calleActual.metros,
    );
    final subGeoFin = cortarPolilinea(ptsBase, proyPrev, proyFin);
    final subMetrosFin = longitudPolilineaMetros(subGeoFin).clamp(0.5, double.infinity);
    final subCalleFin = CalleEdge(
      origen: nodoPrev,
      destino: calleActual.destino,
      metros: subMetrosFin,
      nombreJiron: calleActual.nombreJiron,
      estaBloqueada: bloqBase,
      geometria: subGeoFin,
      esCatastro: calleActual.esCatastro,
      fuente: calleActual.fuente,
      claveBase: calleActual.clave,
      clase: calleActual.clase,
      flags: calleActual.flags,
    );
    _bindings.agregarCalle(
      nodoPrev,
      calleActual.destino,
      subMetrosFin,
      calleActual.nombreJiron,
      flagsVia: calleActual.flags,
    );
    if (bloqBase) {
      _bindings.bloquearCalle(nodoPrev, calleActual.destino, true);
    }
    if (registrarSubTramos) {
      _subTramosVirtualesActivos.add((nodoPrev, calleActual.destino));
    }
    _indiceCalles[subCalleFin.clave] = subCalleFin;
  }

  /// Verifica si algún tramo o nodo del camino devuelto atraviesa una vía bloqueada.
  bool rutaAtraviesaBloqueo(RutaResultado res) {
    if (res.camino.isEmpty) return false;
    for (final idNodo in res.camino) {
      if (esNodoBloqueado(idNodo)) return true;
    }
    for (int i = 0; i + 1 < res.camino.length; i++) {
      final u = res.camino[i];
      final v = res.camino[i + 1];
      final sc = resolverCalleEntre(u, v);
      if (sc == null || esCalleBloqueada(sc)) {
        return true;
      }
    }
    return false;
  }

  void recalcularRuta({bool notificar = true}) {
    if (_origenSeleccionado == null || _entregasSeleccionadas.isEmpty) {
      _rutaResultado = RutaResultado.vacio();
      _nodosEvaluadosUltimaRuta = 0;
      if (notificar) notifyListeners();
      return;
    }

    if (esNodoBloqueado(_origenSeleccionado!)) {
      _rutaResultado = RutaResultado(
        camino: const [],
        ordenEntregas: const [],
        inalcanzables: List<int>.from(_entregasSeleccionadas),
        distanciaTotal: 0.0,
        puntosPolilinea: const [],
        instrucciones: const [],
        tiempoCalculoMs: 0.0,
      );
      _nodosEvaluadosUltimaRuta = 1;
      if (notificar) notifyListeners();
      return;
    }

    if (_usarIsolate) {
      unawaited(_recalcularRutaIsolate(notificar: notificar));
      return;
    }

    RutaResultado res = _bindings.calcularRecorrido(
      _origenSeleccionado!,
      _entregasSeleccionadas,
      _esquinas,
      indiceCalles: _indiceCalles,
    );

    if (rutaAtraviesaBloqueo(res)) {
      _sincronizarMotorInterno();
      res = _bindings.calcularRecorrido(
        _origenSeleccionado!,
        _entregasSeleccionadas,
        _esquinas,
        indiceCalles: _indiceCalles,
      );
      if (rutaAtraviesaBloqueo(res)) {
        res = RutaResultado(
          camino: const [],
          ordenEntregas: const [],
          inalcanzables: List<int>.from(_entregasSeleccionadas),
          distanciaTotal: 0.0,
          puntosPolilinea: const [],
          instrucciones: const [],
          tiempoCalculoMs: res.tiempoCalculoMs,
        );
      }
    }

    // Materializar esquinas de los extremos y paradas en _esquinas para marcadores UI
    obtenerEsquina(_origenSeleccionado!);
    for (final id in _entregasSeleccionadas) {
      obtenerEsquina(id);
    }

    _rutaResultado = res;
    _nodosEvaluadosUltimaRuta = _estimarNodosEvaluados(res);
    if (notificar) notifyListeners();
  }

  StopProjectionInput _aStopInput(int id) {
    final esq = _esquinas[id];
    if (esq != null && esq.esVirtual && esq.edgeId != null) {
      return StopProjectionInput(
        stopId: id,
        nodeExt: 0,
        edgeId: esq.edgeId!,
        fractionT: esq.fraccion,
        lat: esq.posicion.latitude,
        lon: esq.posicion.longitude,
      );
    }
    return StopProjectionInput(stopId: id, nodeExt: id);
  }

  Future<void> _recalcularRutaIsolate({bool notificar = true}) async {
    final origId = _origenSeleccionado;
    final entregasSnap = List<int>.from(_entregasSeleccionadas);
    if (origId == null || entregasSnap.isEmpty) return;

    final int seq = ++_rutaCalcSeq;
    final modoSnap = _modoTransporte;
    final origStop = _aStopInput(origId);
    final delStops = entregasSnap.map(_aStopInput).toList();
    final out = await _isolateClient.calcularRutaProyectada(
      origin: origStop,
      deliveries: delStops,
      modeMask: modoSnap.mascaraMotor,
      optimizeTime: true,
      transportMode: modoSnap.index,
    );
    if (out == null || _disposed || seq != _rutaCalcSeq) return; // Respuesta obsoleta descartada

    final rawMan = await _isolateClient.extraerManiobrasUltimaRuta(routeIndex: 0);
    if (_disposed || seq != _rutaCalcSeq) return;
    final List<InstruccionVial> instrucciones;
    if (rawMan.isNotEmpty) {
      instrucciones = rawMan
          .map((m) => InstruccionVial(
                nombreJiron: sanitizarNombreVia(m.streetName),
                metros: m.distanceM,
                cuadras: math.max(1, (m.distanceM / 95.0).round()),
                tipo: TipoManiobra.fromCode(m.type),
                puntoGiro: m.punto,
                duracionSegundos: m.durationS,
                rumboAntes: m.bearingBefore,
                rumboDespues: m.bearingAfter,
              ))
          .toList();
    } else {
      instrucciones = _construirInstruccionesDesdeCamino(out.camino);
    }

    RutaAlternativa? altModel;
    if (!_modoRepartidor && delStops.length == 1 && out.polilinea.length >= 2) {
      final altOut = await _isolateClient.calcularRutaAlternativa(
        origin: origStop,
        target: delStops.first,
        modeMask: modoSnap.mascaraMotor,
        optimizeTime: true,
        transportMode: modoSnap.index,
      );
      if (_disposed || seq != _rutaCalcSeq) return;
      if (altOut.found && altOut.polilinea.length >= 2) {
        final rawAltMan = await _isolateClient.extraerManiobrasUltimaRuta(routeIndex: 1);
        if (_disposed || seq != _rutaCalcSeq) return;
        final altMan = rawAltMan
            .map((m) => InstruccionVial(
                  nombreJiron: sanitizarNombreVia(m.streetName),
                  metros: m.distanceM,
                  cuadras: math.max(1, (m.distanceM / 95.0).round()),
                  tipo: TipoManiobra.fromCode(m.type),
                  puntoGiro: m.punto,
                  duracionSegundos: m.durationS,
                  rumboAntes: m.bearingBefore,
                  rumboDespues: m.bearingAfter,
                ))
            .toList();
        altModel = RutaAlternativa(
          distanciaTotal: altOut.distanciaTotal,
          duracionSegundos: altOut.tiempoTotalS,
          puntosPolilinea: altOut.polilinea,
          maniobras: altMan,
        );
      }
    }

    Map<int, double> etasMap = const {};
    if (out.polilinea.length >= 2) {
      final et = await _isolateClient.calcularEtasModos(origin: origStop, deliveries: delStops);
      if (_disposed || seq != _rutaCalcSeq) return;
      etasMap = <int, double>{
        ModoTransporte.auto.index: et.autoS,
        ModoTransporte.moto.index: et.motoS,
        ModoTransporte.bicicleta.index: et.biciS,
        ModoTransporte.caminando.index: et.caminandoS,
      };
    }

    if (_disposed || seq != _rutaCalcSeq) return;
    if (altModel == null) _usarRutaAlternativa = false;
    _rutaResultado = RutaResultado(
      camino: out.camino,
      ordenEntregas: out.ordenEntregas,
      inalcanzables: out.inalcanzables,
      distanciaTotal: out.distanciaTotal,
      duracionSegundos: out.tiempoTotalS,
      puntosPolilinea: out.polilinea,
      instrucciones: instrucciones,
      alternativa: altModel,
      etasPorModoSegundos: etasMap,
      tiempoCalculoMs: out.tiempoCalculoUs / 1000.0,
      solverCode: out.solverCode,
    );
    _nodosEvaluadosUltimaRuta = out.nodosExpandidos;
    _ultimoCalculoUs = out.tiempoCalculoUs;

    obtenerEsquina(origId);
    for (final id in entregasSnap) {
      obtenerEsquina(id);
    }
    if (notificar) notifyListeners();
  }

  List<InstruccionVial> _construirInstruccionesDesdeCamino(List<int> camino) {
    if (camino.length < 2) return const [];
    final instrucciones = <InstruccionVial>[];
    String? jironActual;
    double metrosAcum = 0.0;
    int cuadrasAcum = 0;
    int claseActual = 6;

    for (int i = 0; i + 1 < camino.length; i++) {
      final calle = resolverCalleEntre(camino[i], camino[i + 1]);
      final nombre = sanitizarNombreVia(calle?.nombreJiron);
      final dist = calle?.metros ?? 0.0;
      final clase = calle?.clase ?? 6;
      if (jironActual == null) {
        jironActual = nombre;
        metrosAcum = dist;
        cuadrasAcum = 1;
        claseActual = clase;
      } else if (jironActual == nombre) {
        metrosAcum += dist;
        cuadrasAcum += 1;
        if (clase < claseActual) claseActual = clase;
      } else {
        instrucciones.add(InstruccionVial(
          nombreJiron: jironActual,
          metros: metrosAcum,
          cuadras: cuadrasAcum,
          clase: claseActual,
        ));
        jironActual = nombre;
        metrosAcum = dist;
        cuadrasAcum = 1;
        claseActual = clase;
      }
    }
    if (jironActual != null) {
      instrucciones.add(InstruccionVial(
        nombreJiron: jironActual,
        metros: metrosAcum,
        cuadras: cuadrasAcum,
        clase: claseActual,
      ));
    }
    return instrucciones;
  }

  int _estimarNodosEvaluados(RutaResultado res) {
    if (_usarIsolate) return _nodosEvaluadosUltimaRuta;
    if (_entregasSeleccionadas.isEmpty) return 0;
    final corridas = math.max(1, _entregasSeleccionadas.length);
    final disponibles = math.max(1, totalEsquinasGrafo - _esquinasBloqueadas.length);
    if (res.camino.length <= 1) {
      return math.min(disponibles, (disponibles * 0.25).round());
    }
    return math.min(
      disponibles,
      res.camino.length * 14 + corridas * 120,
    );
  }

  // --- Operaciones de Bloqueo Vial Dinámico ---

  void alternarBloqueoCalle(int a, int b, bool estado) {
    final clave = a < b ? '$a-$b' : '$b-$a';
    final arista = resolverCalleEntre(a, b);
    final claveBloq = arista?.claveBloqueo ?? clave;
    if (arista != null) {
      _claveCalleAJiron[claveBloq] = arista.nombreJiron;
    }

    if (estado) {
      _callesBloqueadas.add(claveBloq);
    } else {
      _callesBloqueadas.remove(claveBloq);
    }

    for (final sc in _indiceCalles.values) {
      if (sc.claveBloqueo == claveBloq || sc.clave == claveBloq) {
        if (_usarIsolate) {
          unawaited(_isolateClient.bloquearCalle(sc.origen, sc.destino, estado));
        } else {
          _bindings.bloquearCalle(sc.origen, sc.destino, estado);
        }
      }
    }
    if (_usarIsolate) {
      unawaited(_isolateClient.bloquearCalle(a, b, estado));
    } else {
      _bindings.bloquearCalle(a, b, estado);
    }

    _actualizarFlagsBloqueoEnMemoria();
    _guardarEstadoMunicipalEnDisco();
    if (_usarIsolate) unawaited(refrescarOverlaysGeoJsonAsync());
    recalcularRuta();
  }

  void alternarBloqueoEsquina(int id, bool estado) {
    obtenerEsquina(id);
    if (estado) {
      _esquinasBloqueadas.add(id);
    } else {
      _esquinasBloqueadas.remove(id);
    }
    if (_usarIsolate) {
      unawaited(_isolateClient.bloquearEsquina(id, estado));
      unawaited(refrescarOverlaysGeoJsonAsync());
    } else {
      _bindings.bloquearEsquina(id, estado);
    }
    _actualizarFlagsBloqueoEnMemoria();
    _guardarEstadoMunicipalEnDisco();
    recalcularRuta();
  }

  /// Resuelve el nombre canónico del jirón (sin importar tildes) para que los chips de demo
  /// (`"Av. Simon Bolivar"`) coincidan con `"Av. Simón Bolívar"`.
  String resolverNombreCanonicoJiron(String jironInput) {
    if (_jirones.contains(jironInput)) return jironInput;
    final norm = normalizarTexto(jironInput);
    for (final j in _jirones) {
      if (normalizarTexto(j) == norm) return j;
    }
    return jironInput;
  }

  void alternarBloqueoJiron(String jironInput, bool estado) {
    final jiron = resolverNombreCanonicoJiron(jironInput);
    if (estado) {
      _jironesBloqueados.add(jiron);
    } else {
      _jironesBloqueados.remove(jiron);
    }
    if (_usarIsolate) {
      unawaited(_isolateClient.bloquearJiron(jiron, estado));
      unawaited(refrescarOverlaysGeoJsonAsync());
    } else {
      _bindings.bloquearJiron(jiron, estado);
    }
    for (final sc in _indiceCalles.values) {
      if (sc.nombreJiron == jiron) {
        final bloq = estado || _callesBloqueadas.contains(sc.claveBloqueo);
        if (_usarIsolate) {
          unawaited(_isolateClient.bloquearCalle(sc.origen, sc.destino, bloq));
        } else {
          _bindings.bloquearCalle(sc.origen, sc.destino, bloq);
        }
      }
    }
    _actualizarFlagsBloqueoEnMemoria();
    _guardarEstadoMunicipalEnDisco();
    recalcularRuta();
  }

  void restablecerTodosLosBloqueos() {
    for (final j in _jironesBloqueados) {
      if (_usarIsolate) {
        unawaited(_isolateClient.bloquearJiron(j, false));
      } else {
        _bindings.bloquearJiron(j, false);
      }
    }
    for (final clave in _callesBloqueadas) {
      final partes = clave.split('-');
      if (partes.length == 2) {
        final a = int.tryParse(partes[0]);
        final b = int.tryParse(partes[1]);
        if (a != null && b != null) {
          if (_usarIsolate) {
            unawaited(_isolateClient.bloquearCalle(a, b, false));
          } else {
            _bindings.bloquearCalle(a, b, false);
          }
        }
      }
    }
    for (final sc in _indiceCalles.values) {
      if (_usarIsolate) {
        unawaited(_isolateClient.bloquearCalle(sc.origen, sc.destino, false));
      } else {
        _bindings.bloquearCalle(sc.origen, sc.destino, false);
      }
    }
    for (final id in _esquinasBloqueadas) {
      if (_usarIsolate) {
        unawaited(_isolateClient.bloquearEsquina(id, false));
      } else {
        _bindings.bloquearEsquina(id, false);
      }
    }
    _jironesBloqueados.clear();
    _callesBloqueadas.clear();
    _esquinasBloqueadas.clear();
    _actualizarFlagsBloqueoEnMemoria();
    _guardarEstadoMunicipalEnDisco();
    if (_usarIsolate) unawaited(refrescarOverlaysGeoJsonAsync());
    recalcularRuta();
  }

  // --- Persistencia Local de Bloqueos y Calles Municipales ---

  void _guardarEstadoMunicipalEnDisco() {
    if (!_persistenciaHabilitada) return;
    unawaited(
      _persistencia.guardar(
        jironesBloqueados: _jironesBloqueados,
        callesBloqueadas: _callesBloqueadas,
        esquinasBloqueadas: _esquinasBloqueadas,
        callesManuales: _calles.where((c) => c.fuente == 'manual'),
      ),
    );
  }

  Future<void> _restaurarEstadoMunicipalPersistido() async {
    if (!_persistenciaHabilitada) return;
    final estado = await _persistencia.cargar();

    for (final c in estado.callesManuales) {
      _calles.add(c);
      _indiceCalles[c.clave] = c;
      _claveCalleAJiron[c.clave] = c.nombreJiron;
      _jirones.add(c.nombreJiron);
      if (c.geometria.length >= 2) {
        _esquinas.putIfAbsent(
          c.origen,
          () => EsquinaNode(
            id: c.origen,
            nombre: '${c.nombreJiron} · Inicio',
            posicion: c.geometria.first,
            esCatastro: true,
          ),
        );
        _esquinas.putIfAbsent(
          c.destino,
          () => EsquinaNode(
            id: c.destino,
            nombre: '${c.nombreJiron} · Fin',
            posicion: c.geometria.last,
            esCatastro: true,
          ),
        );
        if (_usarIsolate) {
          await _isolateClient.agregarCalleManual(
            uExt: c.origen,
            vExt: c.destino,
            latU: c.geometria.first.latitude,
            lonU: c.geometria.first.longitude,
            latV: c.geometria.last.latitude,
            lonV: c.geometria.last.longitude,
            metros: c.metros,
            nombreJiron: c.nombreJiron,
            flagsVia: c.flags,
          );
        } else {
          _bindings.agregarEsquina(c.origen, '${c.nombreJiron} · Inicio');
          _bindings.agregarEsquina(c.destino, '${c.nombreJiron} · Fin');
          _bindings.agregarCalle(c.origen, c.destino, c.metros, c.nombreJiron, flagsVia: c.flags);
        }
      }
      if (c.origen >= _nextCustomNodeId) _nextCustomNodeId = c.origen + 1;
      if (c.destino >= _nextCustomNodeId) _nextCustomNodeId = c.destino + 1;
    }

    for (final j in estado.jironesBloqueados) {
      final canon = resolverNombreCanonicoJiron(j);
      _jironesBloqueados.add(canon);
      if (_usarIsolate) {
        await _isolateClient.bloquearJiron(canon, true);
      } else {
        _bindings.bloquearJiron(canon, true);
      }
    }
    for (final c in estado.callesBloqueadas) {
      _callesBloqueadas.add(c);
      final partes = c.split('-');
      if (partes.length == 2) {
        final a = int.tryParse(partes[0]);
        final b = int.tryParse(partes[1]);
        if (a != null && b != null) {
          if (_usarIsolate) {
            await _isolateClient.bloquearCalle(a, b, true);
          } else {
            _bindings.bloquearCalle(a, b, true);
          }
        }
      }
    }
    for (final id in estado.esquinasBloqueadas) {
      _esquinasBloqueadas.add(id);
      if (_usarIsolate) {
        await _isolateClient.bloquearEsquina(id, true);
      } else {
        _bindings.bloquearEsquina(id, true);
      }
    }
    _actualizarFlagsBloqueoEnMemoria();
  }

  // --- Operaciones de Ruteo y Paradas (Modo Conductor) ---

  void fijarOrigen(int id) {
    obtenerEsquina(id);
    _origenSeleccionado = id;
    _enRutaRegresoOrigen = false;
    if (_modoRepartidor && _entregasCompletadas.isEmpty) {
      _origenInicialReparto = id;
    }
    _entregasSeleccionadas.remove(id);
    sincronizarMotor();
  }

  /// Proyecta una coordenada (por ejemplo, la ubicación GPS actual) sobre la vía más cercana
  /// y la establece como punto de partida.
  int? fijarOrigenDesdeCoordenada(LatLng posicion, {String? etiquetaPersonalizada}) {
    final id = resolverNodoParaToqueConductor(
      posicion,
      tolEsquinaM: 25.0,
      tolCalleM: 600.0,
    );
    if (id == null) return null;
    if (etiquetaPersonalizada != null && _esquinas.containsKey(id)) {
      _esquinas[id] = _esquinas[id]!.copyWith(nombre: etiquetaPersonalizada);
    }
    fijarOrigen(id);
    return id;
  }

  void fijarModoRepartidor(bool valor) {
    if (_modoRepartidor == valor) return;
    _modoRepartidor = valor;
    _usarRutaAlternativa = false;
    _enRutaRegresoOrigen = false;
    _entregasCompletadas.clear();
    if (valor) {
      _origenInicialReparto = _origenSeleccionado;
    } else {
      _origenInicialReparto = null;
      if (_entregasSeleccionadas.length > 1) {
        final ultimo = _entregasSeleccionadas.last;
        _entregasSeleccionadas
          ..clear()
          ..add(ultimo);
      }
    }
    sincronizarMotor();
  }

  void fijarDestinoUnico(int id) {
    if (id == _origenSeleccionado) return;
    obtenerEsquina(id);
    _entregasCompletadas.clear();
    _origenInicialReparto = null;
    _enRutaRegresoOrigen = false;
    _usarRutaAlternativa = false;
    _entregasSeleccionadas
      ..clear()
      ..add(id);
    sincronizarMotor();
  }

  void agregarEntrega(int id) {
    if (id == _origenSeleccionado) return;
    obtenerEsquina(id);
    _usarRutaAlternativa = false;
    if (_modoRepartidor) {
      if (_enRutaRegresoOrigen) {
        _enRutaRegresoOrigen = false;
        if (_origenInicialReparto != null) {
          _entregasSeleccionadas.remove(_origenInicialReparto);
        }
      }
      if (_origenInicialReparto == null &&
          _origenSeleccionado != null &&
          _entregasCompletadas.isEmpty) {
        _origenInicialReparto = _origenSeleccionado;
      }
    }
    if (!_entregasSeleccionadas.contains(id)) {
      _entregasSeleccionadas.add(id);
      if (_entregasSeleccionadas.length > 1 && !_modoRepartidor) {
        _modoRepartidor = true;
        if (_entregasCompletadas.isEmpty) {
          _origenInicialReparto ??= _origenSeleccionado;
        }
      }
      sincronizarMotor();
    }
  }

  void marcarParadaEntregada(int id) {
    if (!_entregasSeleccionadas.remove(id)) return;
    if (_enRutaRegresoOrigen) {
      _enRutaRegresoOrigen = false;
      _origenSeleccionado = id;
      _usarRutaAlternativa = false;
      sincronizarMotor();
      return;
    }
    if (_modoRepartidor && _origenInicialReparto == null && _origenSeleccionado != null) {
      _origenInicialReparto = _origenSeleccionado;
    }
    if (!_entregasCompletadas.contains(id)) {
      _entregasCompletadas.add(id);
    }
    _origenSeleccionado = id;
    _usarRutaAlternativa = false;
    sincronizarMotor();
  }

  /// Al entregar la última parada del reparto, traza con Dijkstra Min-Heap la ruta más corta
  /// desde la última parada entregada (`_origenSeleccionado`) de regreso a `_origenInicialReparto`.
  bool activarRutaRegresoAlOrigen() {
    if (!_modoRepartidor) return false;
    if (_entregasSeleccionadas.isNotEmpty) return false;
    final origenRetorno = _origenInicialReparto;
    final origenActual = _origenSeleccionado;
    if (origenRetorno == null || origenActual == null || origenRetorno == origenActual) {
      return false;
    }
    if (!_usarIsolate && obtenerEsquina(origenRetorno) == null) {
      return false;
    }
    _enRutaRegresoOrigen = true;
    _usarRutaAlternativa = false;
    _entregasSeleccionadas
      ..clear()
      ..add(origenRetorno);
    sincronizarMotor();
    return true;
  }

  void seleccionarRutaAlternativa(bool alt) {
    if (_rutaResultado.alternativa == null) {
      if (_usarRutaAlternativa) {
        _usarRutaAlternativa = false;
        notifyListeners();
      }
      return;
    }
    if (_usarRutaAlternativa == alt) return;
    _usarRutaAlternativa = alt;
    notifyListeners();
  }

  void eliminarEntrega(int id) {
    _entregasCompletadas.remove(id);
    if (_enRutaRegresoOrigen && id == _origenInicialReparto) {
      _enRutaRegresoOrigen = false;
    }
    if (_entregasSeleccionadas.remove(id)) {
      _usarRutaAlternativa = false;
      sincronizarMotor();
    }
  }

  void limpiarRuta() {
    _entregasSeleccionadas.clear();
    _entregasCompletadas.clear();
    _origenInicialReparto = null;
    _enRutaRegresoOrigen = false;
    _usarRutaAlternativa = false;
    sincronizarMotor();
  }

  Future<void> fijarAlgoritmoRuteo(int mode) async {
    final safeMode = mode.clamp(0, 1);
    if (_algoritmoRuteo == safeMode) return;
    _algoritmoRuteo = safeMode;
    if (_usarIsolate && _isolateClient.estaIniciado) {
      await _isolateClient.fijarAlgoritmoRuteo(safeMode);
    }
    recalcularRuta();
  }

  void aplicarEntregasSeleccionadas(List<int> idsMantener) {
    final validos = idsMantener.where((id) => id != _origenSeleccionado).toList();
    _entregasSeleccionadas
      ..clear()
      ..addAll(validos);
    if (_entregasSeleccionadas.length > 1 && !_modoRepartidor) {
      _modoRepartidor = true;
      _origenInicialReparto ??= _origenSeleccionado;
    }
    sincronizarMotor();
  }

  void cargarPresetCargaOchoParadas() {
    cargarPresetPorCoordenadas(
      (const LatLng(-15.8256, -70.0179), 'Puerta Principal UNAP'),
      const [
        (LatLng(-15.8330, -70.0199), 'Óvalo Dante Nava'),
        (LatLng(-15.8385, -70.0219), 'Parque Pino'),
        (LatLng(-15.8407, -70.0205), 'Mercado Central Puno'),
        (LatLng(-15.8422, -70.0235), 'Plaza de Armas Puno'),
        (LatLng(-15.8451, -70.0172), 'Estadio Enrique Torres Belón'),
        (LatLng(-15.8482, -70.0124), 'Terminal Terrestre Puno'),
        (LatLng(-15.8358, -70.0128), 'Bahía Costanera Puno'),
        (LatLng(-15.8414, -70.0274), 'Mirador Huajsapata'),
      ],
    );
  }

  void cargarPreset(int origen, List<int> entregas) {
    if (obtenerEsquina(origen) != null) {
      _origenSeleccionado = origen;
    }
    _entregasCompletadas.clear();
    _enRutaRegresoOrigen = false;
    _usarRutaAlternativa = false;
    _entregasSeleccionadas
      ..clear()
      ..addAll(entregas.where((id) => obtenerEsquina(id) != null));
    _modoRepartidor = _entregasSeleccionadas.length > 1;
    _origenInicialReparto = _modoRepartidor ? _origenSeleccionado : null;
    sincronizarMotor();
  }

  /// Carga un escenario resolviendo las esquinas reales más cercanas vía C++ STR R-Tree `mapMatch`.
  Future<void> cargarPresetPorCoordenadasAsync(
    (LatLng, String) origenCoord,
    List<(LatLng, String)> entregasCoords, {
    bool notificar = true,
  }) async {
    if (!_usarIsolate) {
      cargarPreset(1, entregasCoords.length == 1 ? [6] : [2, 4, 5, 6]);
      return;
    }

    final snapOrig = await _isolateClient.mapMatch(
      lat: origenCoord.$1.latitude,
      lon: origenCoord.$1.longitude,
      maxMeters: 1500.0,
      modeMask: _modoTransporte.mascaraMotor,
    );
    if (!snapOrig.found || snapOrig.uExt <= 0) return;

    final origId = snapOrig.uExt;
    _esquinas[origId] = EsquinaNode(
      id: origId,
      nombre: origenCoord.$2,
      posicion: snapOrig.punto,
      esPoi: true,
    );
    _origenSeleccionado = origId;
    _entregasCompletadas.clear();
    _enRutaRegresoOrigen = false;

    _entregasSeleccionadas.clear();
    for (final item in entregasCoords) {
      final snap = await _isolateClient.mapMatch(
        lat: item.$1.latitude,
        lon: item.$1.longitude,
        maxMeters: 2000.0,
        modeMask: _modoTransporte.mascaraMotor,
      );
      final nid = snap.uExt;
      if (snap.found && nid > 0 && nid != _origenSeleccionado && !_entregasSeleccionadas.contains(nid)) {
        _esquinas[nid] = EsquinaNode(
          id: nid,
          nombre: item.$2,
          posicion: snap.punto,
          esPoi: true,
        );
        _entregasSeleccionadas.add(nid);
      }
    }
    _modoRepartidor = _entregasSeleccionadas.length > 1;
    _origenInicialReparto = _modoRepartidor ? _origenSeleccionado : null;
    sincronizarMotor(notificar: notificar);
  }

  void cargarPresetPorCoordenadas(
    (LatLng, String) origenCoord,
    List<(LatLng, String)> entregasCoords, {
    bool notificar = true,
  }) {
    if (_usarIsolate) {
      unawaited(cargarPresetPorCoordenadasAsync(origenCoord, entregasCoords, notificar: notificar));
      return;
    }
    cargarPreset(1, entregasCoords.length == 1 ? [6] : [2, 4, 5, 6]);
  }

  Future<void> cargarPresetUnapTerminalAsync({bool notificar = true}) =>
      cargarPresetPorCoordenadasAsync(
        (const LatLng(-15.8256, -70.0179), 'Puerta Principal UNAP'),
        const [(LatLng(-15.8482, -70.0124), 'Terminal Terrestre Puno')],
        notificar: notificar,
      );

  void cargarPresetUnapTerminal({bool notificar = true}) {
    cargarPresetPorCoordenadas(
      (const LatLng(-15.8256, -70.0179), 'Puerta Principal UNAP'),
      const [(LatLng(-15.8482, -70.0124), 'Terminal Terrestre Puno')],
      notificar: notificar,
    );
  }

  void cargarPresetRepartoCentro() {
    cargarPresetPorCoordenadas(
      (const LatLng(-15.8256, -70.0179), 'Puerta Principal UNAP'),
      const [
        (LatLng(-15.8330, -70.0199), 'Óvalo Dante Nava'),
        (LatLng(-15.8385, -70.0219), 'Parque Pino'),
        (LatLng(-15.8407, -70.0205), 'Mercado Central Puno'),
        (LatLng(-15.8482, -70.0124), 'Terminal Terrestre Puno'),
      ],
    );
  }

  /// Nuevo escenario interprovincial: Puno -> Juliaca -> Azángaro (Región Puno).
  void cargarPresetRegionalPunoJuliaca() {
    cargarPresetPorCoordenadas(
      (const LatLng(-15.8385, -70.0219), 'Plaza Mayor de Puno'),
      const [
        (LatLng(-15.4997, -70.1333), 'Plaza de Armas de Juliaca'),
        (LatLng(-14.9086, -70.1961), 'Plaza de Armas de Azángaro'),
      ],
    );
  }

  /// Reordena paradas desde la lista arrastrable (`≡`).
  /// Si un elemento se suelta en el índice 0, pasa a ser el nuevo punto de partida.
  bool reordenarParadaConOrigen(int oldIndex, int newIndex) {
    if (_origenSeleccionado == null) return false;
    final listaCompleta = <int>[
      _origenSeleccionado!,
      ..._ordenarEntregasSegunTsp(),
    ];
    if (oldIndex < 0 || oldIndex >= listaCompleta.length) return false;
    newIndex = newIndex.clamp(0, listaCompleta.length - 1);
    if (oldIndex == newIndex) return false;

    final item = listaCompleta.removeAt(oldIndex);
    listaCompleta.insert(newIndex, item);

    final cambioOrigen = listaCompleta.first != _origenSeleccionado;
    _origenSeleccionado = listaCompleta.first;
    _enRutaRegresoOrigen = false;
    if (cambioOrigen && _modoRepartidor && _entregasCompletadas.isEmpty) {
      _origenInicialReparto = _origenSeleccionado;
    }
    _entregasSeleccionadas
      ..clear()
      ..addAll(listaCompleta.skip(1));
    sincronizarMotor();
    return cambioOrigen;
  }

  List<int> _ordenarEntregasSegunTsp() {
    final ordenadas = <int>[];
    for (final id in _rutaResultado.ordenEntregas) {
      if (_entregasSeleccionadas.contains(id) && !ordenadas.contains(id)) {
        ordenadas.add(id);
      }
    }
    for (final id in _entregasSeleccionadas) {
      if (!ordenadas.contains(id)) {
        ordenadas.add(id);
      }
    }
    return ordenadas;
  }

  // --- Snapping Geométrico y Map-Matching C++ STR R-Tree ---

  EsquinaNode? buscarEsquinaMasCercana(
    LatLng punto, {
    required double maxMetros,
    bool soloReales = false,
  }) {
    final margenGrados = (maxMetros / 111320.0) * 1.5;
    EsquinaNode? mejor;
    double mejorDist = maxMetros;

    for (final esq in _esquinas.values) {
      if (soloReales && esq.esVirtual) continue;
      if ((esq.posicion.latitude - punto.latitude).abs() > margenGrados ||
          (esq.posicion.longitude - punto.longitude).abs() > margenGrados) {
        continue;
      }
      final d = distanciaHaversine(punto, esq.posicion);
      if (d < mejorDist) {
        mejorDist = d;
        mejor = esq;
      }
    }
    return mejor;
  }

  CalleEdge? buscarCalleMasCercana(LatLng punto, {required double maxMetros}) {
    final margenGrados = (maxMetros / 111320.0) * 1.5;
    CalleEdge? mejor;
    double mejorDist = maxMetros;

    for (final calle in _calles) {
      final pts = geometriaDeCalle(calle);
      if (pts.length < 2) continue;

      double minLat = double.infinity, maxLat = -double.infinity;
      double minLon = double.infinity, maxLon = -double.infinity;
      for (final p in pts) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLon) minLon = p.longitude;
        if (p.longitude > maxLon) maxLon = p.longitude;
      }
      if (punto.latitude < minLat - margenGrados ||
          punto.latitude > maxLat + margenGrados ||
          punto.longitude < minLon - margenGrados ||
          punto.longitude > maxLon + margenGrados) {
        continue;
      }

      for (int i = 0; i + 1 < pts.length; i++) {
        final d = distanciaPuntoASegmentoMetros(punto, pts[i], pts[i + 1]);
        if (d < mejorDist) {
          mejorDist = d;
          mejor = calle;
        }
      }
    }
    return mejor;
  }

  /// Consulta en el STR R-Tree C++20 la calle exacta más cercana a [punto] (sin bloquear UI).
  Future<SnapMatchResult?> buscarCalleRTreeAsync(
    LatLng punto, {
    required double maxMetros,
    bool aplicarModo = false,
  }) async {
    if (!_usarIsolate) {
      final c = buscarCalleMasCercana(punto, maxMetros: maxMetros);
      if (c == null) return null;
      final proy = proyectarPuntoEnPolilinea(punto, geometriaDeCalle(c));
      return SnapMatchResult(
        found: true,
        edgeId: 0,
        uExt: c.origen,
        vExt: c.destino,
        fractionT: proy?.fraccion ?? 0.5,
        punto: proy?.punto ?? punto,
        distM: proy?.distanciaMetros ?? 0.0,
        flags: c.flags,
        isBlocked: esCalleBloqueada(c),
        nombreJiron: c.nombreJiron,
        metrosArista: c.metros,
      );
    }
    final res = await _isolateClient.mapMatch(
      lat: punto.latitude,
      lon: punto.longitude,
      maxMeters: maxMetros,
      modeMask: aplicarModo ? _modoTransporte.mascaraMotor : 0,
    );
    return res.found ? res : null;
  }

  static const String nombreViaFallback = 'Vía local';

  static final RegExp _reViaLocalGenerica = RegExp(
    r'^V[ií]a\s+Local(\s+Puno)?$',
    caseSensitive: false,
  );

  /// Sanitiza nombres genéricos de vías provenientes del grafo o motor nativo C++.
  static String sanitizarNombreVia(String? raw) {
    final limpio = raw?.trim() ?? '';
    if (limpio.isEmpty || _reViaLocalGenerica.hasMatch(limpio)) {
      return nombreViaFallback;
    }
    return limpio;
  }

  static final RegExp _reNombreTecnicoNodo = RegExp(
    r'^(Esquina\s+\d+|Intersecci[oó]n\s*#\d+|V[ií]a\s+Local(\s+Puno)?)$',
    caseSensitive: false,
  );

  static bool esNombreTecnicoNodo(String? nombre) {
    if (nombre == null) return true;
    final limpio = nombre.trim();
    if (limpio.isEmpty) return true;
    return _reNombreTecnicoNodo.hasMatch(limpio);
  }

  /// Devuelve una etiqueta legible para el usuario (nunca expone "Esquina 7065" ni "#200000").
  static String formatearNombreParada({
    String? preferido,
    String? nombreCalle,
    bool esOrigen = false,
  }) {
    final p = preferido?.replaceAll(' · Parada exacta', '').trim();
    if (p != null && p.isNotEmpty && !esNombreTecnicoNodo(p)) {
      return p;
    }
    final c = nombreCalle?.replaceAll(' · Parada exacta', '').trim();
    if (c != null && c.isNotEmpty && !esNombreTecnicoNodo(c)) {
      return c;
    }
    return esOrigen ? 'Punto de partida' : 'Ubicación en el mapa';
  }

  /// Resuelve un toque del conductor vía C++ STR R-Tree creando una parada proyectada no mutante `{edgeId, fractionT}`.
  Future<int?> resolverToqueConductorAsync(
    LatLng latLng, {
    required double tolEsquinaM,
    required double tolCalleM,
    String? etiquetaPersonalizada,
  }) async {
    if (!_usarIsolate) {
      final idSync = resolverNodoParaToqueConductor(
        latLng,
        tolEsquinaM: tolEsquinaM,
        tolCalleM: tolCalleM,
      );
      if (idSync != null && etiquetaPersonalizada != null && _esquinas.containsKey(idSync)) {
        _esquinas[idSync] = _esquinas[idSync]!.copyWith(
          nombre: formatearNombreParada(preferido: etiquetaPersonalizada),
        );
      }
      return idSync;
    }
    final snap = await _isolateClient.mapMatch(
      lat: latLng.latitude,
      lon: latLng.longitude,
      maxMeters: tolCalleM,
      modeMask: _modoTransporte.mascaraMotor,
    );
    if (!snap.found) return null;

    // Si tocó prácticamente encima de un extremo real u_ext / v_ext (< tolEsquinaM)
    for (final ext in [snap.uExt, snap.vExt]) {
      if (ext <= 0) continue;
      final info = await _isolateClient.obtenerCoordNodo(ext);
      if (info != null && distanciaHaversine(latLng, info.punto) <= tolEsquinaM) {
        final nombreLegible = formatearNombreParada(
          preferido: etiquetaPersonalizada ?? (esNombreTecnicoNodo(info.nombre) ? null : info.nombre),
          nombreCalle: snap.nombreJiron,
        );
        _esquinas[ext] = EsquinaNode(
          id: ext,
          nombre: nombreLegible,
          posicion: info.punto,
          estaBloqueada: _esquinasBloqueadas.contains(ext),
        );
        return ext;
      }
    }

    final virtualId = _nextVirtualNodeId++;
    final clave = snap.uExt < snap.vExt ? '${snap.uExt}-${snap.vExt}' : '${snap.vExt}-${snap.uExt}';
    _claveCalleAJiron[clave] = snap.nombreJiron;
    _esquinas[virtualId] = EsquinaNode(
      id: virtualId,
      nombre: formatearNombreParada(
        preferido: etiquetaPersonalizada,
        nombreCalle: snap.nombreJiron,
      ),
      posicion: snap.punto,
      estaBloqueada: snap.isBlocked,
      esVirtual: true,
      claveCalleBase: clave,
      fraccion: snap.fractionT,
      edgeId: snap.edgeId,
    );
    return virtualId;
  }

  Future<int?> fijarOrigenDesdeCoordenadaAsync(
    LatLng posicion, {
    String? etiquetaPersonalizada,
  }) async {
    final id = await resolverToqueConductorAsync(
      posicion,
      tolEsquinaM: 25.0,
      tolCalleM: 600.0,
      etiquetaPersonalizada: etiquetaPersonalizada,
    );
    if (id == null) return null;
    if (etiquetaPersonalizada != null && _esquinas.containsKey(id)) {
      _esquinas[id] = _esquinas[id]!.copyWith(
        nombre: formatearNombreParada(preferido: etiquetaPersonalizada, esOrigen: true),
      );
    }
    fijarOrigen(id);
    return id;
  }

  List<LatLng> geometriaDeCalle(CalleEdge calle) {
    if (calle.geometria.length >= 2) return calle.geometria;
    final pOrig = obtenerEsquina(calle.origen)?.posicion;
    final pDest = obtenerEsquina(calle.destino)?.posicion;
    return [
      ?pOrig,
      ?pDest,
    ];
  }

  /// Actualiza los GeoJSON de bloqueos, catastro y máscara de supresión OSM desde C++.
  Future<void> refrescarOverlaysGeoJsonAsync({bool notificar = true}) async {
    if (!_usarIsolate) return;
    final blq = await _isolateClient.exportarGeoJsonCapa(1);
    final cat = await _isolateClient.exportarGeoJsonCapa(2);
    final mask = await _isolateClient.exportarGeoJsonCapa(3);
    if (_disposed) return;

    _bloqueosGeoJson = blq.isNotEmpty ? blq : '{"type":"FeatureCollection","features":[]}';
    _catastroGeoJson = cat.isNotEmpty ? cat : '{"type":"FeatureCollection","features":[]}';
    if (mask.isNotEmpty) {
      try {
        _mascaraCatastroPolygon = (jsonDecode(mask) as Map).cast<String, Object?>();
      } catch (_) {
        _mascaraCatastroPolygon = null;
      }
    } else {
      _mascaraCatastroPolygon = null;
    }
    _graphStats = await _isolateClient.obtenerEstadisticas();
    _searchStats = await _isolateClient.obtenerEstadisticasBusqueda();
    if (notificar && !_disposed) notifyListeners();
  }

  /// Actualiza la malla/nodos de depuración visibles dentro de [bounds].
  Future<void> refrescarDebugMallaBboxAsync(
    GeoBounds bounds, {
    required bool incluirMalla,
    required bool incluirNodos,
  }) async {
    if (!_usarIsolate) return;
    String nextMalla = '{"type":"FeatureCollection","features":[]}';
    String nextNodos = '{"type":"FeatureCollection","features":[]}';
    if (incluirMalla) {
      final m = await _isolateClient.exportarGeoJsonCapa(
        4,
        minLat: bounds.south,
        minLon: bounds.west,
        maxLat: bounds.north,
        maxLon: bounds.east,
        maxItems: 900,
      );
      if (m.isNotEmpty) nextMalla = m;
    }
    if (incluirNodos) {
      final n = await _isolateClient.exportarGeoJsonCapa(
        5,
        minLat: bounds.south,
        minLon: bounds.west,
        maxLat: bounds.north,
        maxLon: bounds.east,
        maxItems: 700,
      );
      if (n.isNotEmpty) nextNodos = n;
    }
    if (_disposed) return;
    _mallaDebugGeoJson = nextMalla;
    _nodosDebugGeoJson = nextNodos;
    notifyListeners();
  }

  /// Actualiza la capa GeoJSON de calles de un solo sentido reales (`tipo_capa = 6` C++).
  Future<void> refrescarOnewayBboxAsync(
    GeoBounds bounds, {
    bool habilitar = true,
  }) async {
    if (!habilitar) {
      if (_onewayGeoJson.contains('"Feature"')) {
        _onewayGeoJson = '{"type":"FeatureCollection","features":[]}';
        if (!_disposed) notifyListeners();
      }
      return;
    }

    if (_usarIsolate) {
      final ow = await _isolateClient.exportarGeoJsonCapa(
        6,
        minLat: bounds.south,
        minLon: bounds.west,
        maxLat: bounds.north,
        maxLon: bounds.east,
        maxItems: 1500,
      );
      if (_disposed) return;
      _onewayGeoJson = ow.isNotEmpty ? ow : '{"type":"FeatureCollection","features":[]}';
      notifyListeners();
      return;
    }

    // Fallback en memoria (tests unitarios sin binario nativo)
    final feats = <Map<String, Object?>>[];
    for (final c in _calles) {
      if (!c.esSentidoUnico) continue;
      final pts = geometriaDeCalle(c);
      if (pts.length < 2) continue;
      final dentro = pts.any(bounds.contains);
      if (!dentro) continue;
      feats.add({
        'type': 'Feature',
        'properties': {'jiron': c.nombreJiron},
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            for (final pt in pts) [pt.longitude, pt.latitude],
          ],
        },
      });
    }
    _onewayGeoJson = jsonEncode({'type': 'FeatureCollection', 'features': feats});
    if (!_disposed) notifyListeners();
  }

  /// Crea o reutiliza un nodo (esquina o parada virtual exacta sobre la cuadra) en modo síncrono/test.
  int? resolverNodoParaToqueConductor(
    LatLng latLng, {
    required double tolEsquinaM,
    required double tolCalleM,
  }) {
    final esquinaCercana = buscarEsquinaMasCercana(latLng, maxMetros: tolEsquinaM);
    if (esquinaCercana != null) {
      _esquinas[esquinaCercana.id] = esquinaCercana;
      return esquinaCercana.id;
    }

    final calle = buscarCalleMasCercana(latLng, maxMetros: tolCalleM);
    if (calle == null) return null;

    final pts = geometriaDeCalle(calle);
    final proy = proyectarPuntoEnPolilinea(latLng, pts);
    if (proy == null) return null;

    final virtualId = _nextVirtualNodeId++;
    final bloq = esCalleBloqueada(calle);
    _claveCalleAJiron[calle.clave] = calle.nombreJiron;
    _esquinas[virtualId] = EsquinaNode(
      id: virtualId,
      nombre: '${calle.nombreJiron} · Parada exacta',
      posicion: proy.punto,
      estaBloqueada: bloq,
      esVirtual: true,
      claveCalleBase: calle.clave,
      fraccion: proy.fraccion,
    );
    return virtualId;
  }

  Future<EngancheVial> calcularEngancheAsync(LatLng punto, {required double tolMetros}) async {
    if (!_usarIsolate) {
      return calcularEnganche(punto, tolMetros: tolMetros);
    }
    final snap = await _isolateClient.mapMatch(
      lat: punto.latitude,
      lon: punto.longitude,
      maxMeters: tolMetros,
    );
    if (snap.found) {
      for (final ext in [snap.uExt, snap.vExt]) {
        if (ext <= 0) continue;
        final coord = await _isolateClient.obtenerCoordNodo(ext);
        if (coord != null && distanciaHaversine(punto, coord.punto) <= tolMetros * 0.65) {
          return EngancheVial(
            tipo: TipoEnganche.esquinaExistente,
            posicion: coord.punto,
            idEsquina: ext,
          );
        }
      }
      final clave = snap.uExt < snap.vExt ? '${snap.uExt}-${snap.vExt}' : '${snap.vExt}-${snap.uExt}';
      final calle = _indiceCalles[clave] ??
          CalleEdge(
            origen: snap.uExt,
            destino: snap.vExt,
            metros: snap.metrosArista,
            nombreJiron: snap.nombreJiron,
            geometria: [snap.punto],
            flags: snap.flags,
          );
      return EngancheVial(
        tipo: TipoEnganche.cuadraExistente,
        posicion: snap.punto,
        cuadraBase: calle,
      );
    }
    return EngancheVial(tipo: TipoEnganche.nuevoConectado, posicion: punto);
  }

  // --- Flujo Completo para "Dibujar Nueva Calle" (Catastro en Periferia) ---

  EngancheVial calcularEnganche(LatLng punto, {required double tolMetros}) {
    final esq = buscarEsquinaMasCercana(punto, maxMetros: tolMetros, soloReales: true);
    if (esq != null) {
      return EngancheVial(
        tipo: TipoEnganche.esquinaExistente,
        posicion: esq.posicion,
        idEsquina: esq.id,
      );
    }
    final calle = buscarCalleMasCercana(punto, maxMetros: tolMetros);
    if (calle != null) {
      final pts = geometriaDeCalle(calle);
      final proy = proyectarPuntoEnPolilinea(punto, pts);
      if (proy != null) {
        return EngancheVial(
          tipo: TipoEnganche.cuadraExistente,
          posicion: proy.punto,
          cuadraBase: calle,
        );
      }
    }
    return EngancheVial(
      tipo: TipoEnganche.nuevoConectado,
      posicion: punto,
    );
  }

  /// Valida y prepara la propuesta de nueva calle asegurando que jamás quede como una isla desconectada.
  ({PropuestaNuevaCalle? propuesta, String? error}) prepararPropuestaNuevaCalle(
    EngancheVial inicioRaw,
    LatLng puntoFinClick, {
    required double tolMetros,
  }) {
    EngancheVial inicio = inicioRaw;
    EngancheVial fin = calcularEnganche(puntoFinClick, tolMetros: tolMetros);

    if (inicio.tipo == TipoEnganche.nuevoConectado &&
        fin.tipo == TipoEnganche.nuevoConectado &&
        totalEsquinasGrafo > 0) {
      final esqMasCercanaInicio = buscarEsquinaMasCercana(
        inicio.posicion,
        maxMetros: 3500.0,
        soloReales: true,
      );
      final esqMasCercanaFin = buscarEsquinaMasCercana(
        fin.posicion,
        maxMetros: 3500.0,
        soloReales: true,
      );
      if (esqMasCercanaInicio != null && esqMasCercanaFin != null) {
        final dIni = distanciaHaversine(inicio.posicion, esqMasCercanaInicio.posicion);
        final dFin = distanciaHaversine(fin.posicion, esqMasCercanaFin.posicion);
        if (dIni <= dFin) {
          inicio = EngancheVial(
            tipo: TipoEnganche.esquinaExistente,
            posicion: esqMasCercanaInicio.posicion,
            idEsquina: esqMasCercanaInicio.id,
          );
        } else {
          fin = EngancheVial(
            tipo: TipoEnganche.esquinaExistente,
            posicion: esqMasCercanaFin.posicion,
            idEsquina: esqMasCercanaFin.id,
          );
        }
      }
    }

    final distMetros = distanciaHaversine(inicio.posicion, fin.posicion);
    if (distMetros < 5.0) {
      return (
        propuesta: null,
        error: 'Longitud demasiado corta (< 5 metros). Traza un tramo mayor.',
      );
    }

    if (inicio.idEsquina != null && inicio.idEsquina == fin.idEsquina) {
      return (
        propuesta: null,
        error: 'El punto inicial y final no pueden ser la misma esquina.',
      );
    }

    // Candidatos cercanos para validación de solapamiento
    final candidatosSolape = <CalleEdge>[..._calles];

    final solapada = calleSolapadaPorSegmento(
      inicio.posicion,
      fin.posicion,
      candidatosSolape,
      geometriaDeCalle,
    );
    if (solapada != null) {
      return (
        propuesta: null,
        error: 'Ya existe una vía en ese trazo (${solapada.nombreJiron}).',
      );
    }

    return (
      propuesta: PropuestaNuevaCalle(
        inicio: inicio,
        fin: fin,
        metros: distMetros,
      ),
      error: null,
    );
  }

  /// Inserta formalmente la nueva calle en el grafo y la sincroniza con C++.
  CalleEdge confirmarNuevaCalle(
    PropuestaNuevaCalle propuesta,
    String nombreIngresado, {
    bool sentidoUnico = false,
  }) {
    final nombreVia = nombreIngresado.trim().isEmpty
        ? 'Jr. Catastral #${_contadorCallesNuevas++}'
        : nombreIngresado.trim();
    if (nombreIngresado.trim().isNotEmpty) {
      _contadorCallesNuevas++;
    }

    final nuevosNodosIds = <int>[];
    final subCallesCreadas = <CalleEdge>[];
    final callesReemplazadas = <CalleEdge>[];

    int materializarExtremo(EngancheVial eng) {
      if (eng.tipo == TipoEnganche.esquinaExistente && eng.idEsquina != null) {
        obtenerEsquina(eng.idEsquina!);
        return eng.idEsquina!;
      }
      final nuevoId = _nextCustomNodeId++;
      _esquinas[nuevoId] = EsquinaNode(
        id: nuevoId,
        nombre: '$nombreVia · Intersección #$nuevoId',
        posicion: eng.posicion,
        esPoi: true,
        esCatastro: true,
      );
      _bindings.agregarEsquina(nuevoId, '$nombreVia · Intersección #$nuevoId');
      nuevosNodosIds.add(nuevoId);

      final cuadra = eng.cuadraBase;
      if (eng.tipo == TipoEnganche.cuadraExistente && cuadra != null) {
        final pts = geometriaDeCalle(cuadra);
        final proy = proyectarPuntoEnPolilinea(eng.posicion, pts);
        if (proy != null) {
          final proyIni = ProyeccionSegmento(
            punto: pts.first,
            indiceTramo: 0,
            distanciaMetros: 0,
            metrosDesdeInicio: 0,
            metrosTotales: cuadra.metros,
          );
          final proyFin = ProyeccionSegmento(
            punto: pts.last,
            indiceTramo: math.max(0, pts.length - 2),
            distanciaMetros: 0,
            metrosDesdeInicio: cuadra.metros,
            metrosTotales: cuadra.metros,
          );
          final geo1 = cortarPolilinea(pts, proyIni, proy);
          final geo2 = cortarPolilinea(pts, proy, proyFin);
          final m1 = longitudPolilineaMetros(geo1).clamp(1.0, double.infinity);
          final m2 = longitudPolilineaMetros(geo2).clamp(1.0, double.infinity);

          final tramo1 = CalleEdge(
            origen: cuadra.origen,
            destino: nuevoId,
            metros: m1,
            nombreJiron: cuadra.nombreJiron,
            estaBloqueada: cuadra.estaBloqueada,
            geometria: geo1,
            esCatastro: cuadra.esCatastro,
            fuente: cuadra.fuente,
            clase: cuadra.clase,
            flags: cuadra.flags,
          );
          final tramo2 = CalleEdge(
            origen: nuevoId,
            destino: cuadra.destino,
            metros: m2,
            nombreJiron: cuadra.nombreJiron,
            estaBloqueada: cuadra.estaBloqueada,
            geometria: geo2,
            esCatastro: cuadra.esCatastro,
            fuente: cuadra.fuente,
            clase: cuadra.clase,
            flags: cuadra.flags,
          );

          _calles.removeWhere((c) => c.clave == cuadra.clave);
          _bindings.eliminarCalle(cuadra.origen, cuadra.destino);
          _calles.addAll([tramo1, tramo2]);
          callesReemplazadas.add(cuadra);
          subCallesCreadas.addAll([tramo1, tramo2]);
        }
      }
      return nuevoId;
    }

    final origenId = materializarExtremo(propuesta.inicio);
    final destinoId = materializarExtremo(propuesta.fin);

    final nuevaCalle = CalleEdge(
      origen: origenId,
      destino: destinoId,
      metros: propuesta.metros,
      nombreJiron: nombreVia,
      estaBloqueada: false,
      geometria: [propuesta.inicio.posicion, propuesta.fin.posicion],
      esCatastro: true,
      fuente: 'manual',
      flags: sentidoUnico ? 1 : 0,
    );

    _calles.add(nuevaCalle);
    _indiceCalles[nuevaCalle.clave] = nuevaCalle;
    _claveCalleAJiron[nuevaCalle.clave] = nombreVia;
    _jirones.add(nombreVia);
    if (_usarIsolate) {
      unawaited(
        _isolateClient
            .agregarCalleManual(
              uExt: origenId,
              vExt: destinoId,
              latU: propuesta.inicio.posicion.latitude,
              lonU: propuesta.inicio.posicion.longitude,
              latV: propuesta.fin.posicion.latitude,
              lonV: propuesta.fin.posicion.longitude,
              metros: propuesta.metros,
              nombreJiron: nombreVia,
              flagsVia: sentidoUnico ? 1 : 0,
            )
            .then((_) => refrescarOverlaysGeoJsonAsync()),
      );
    }
    _historialDibujo.add(
      AccionCatastro(
        calleCreada: nuevaCalle,
        idsNodosCreados: nuevosNodosIds,
        callesSubdivididasCreadas: subCallesCreadas,
        callesOriginalesReemplazadas: callesReemplazadas,
      ),
    );

    _guardarEstadoMunicipalEnDisco();
    sincronizarMotor(forzar: true);
    return nuevaCalle;
  }

  AccionCatastro? deshacerUltimoDibujo() {
    if (_historialDibujo.isEmpty) return null;
    final accion = _historialDibujo.removeLast();
    _calles.removeWhere((c) => c.clave == accion.calleCreada.clave);
    _indiceCalles.remove(accion.calleCreada.clave);
    if (_usarIsolate) {
      unawaited(
        _isolateClient
            .eliminarCalle(accion.calleCreada.origen, accion.calleCreada.destino)
            .then((_) => refrescarOverlaysGeoJsonAsync()),
      );
    } else {
      _bindings.eliminarCalle(accion.calleCreada.origen, accion.calleCreada.destino);
    }

    for (final sub in accion.callesSubdivididasCreadas) {
      _calles.removeWhere((c) => c.clave == sub.clave);
      _indiceCalles.remove(sub.clave);
      _bindings.eliminarCalle(sub.origen, sub.destino);
    }
    for (final orig in accion.callesOriginalesReemplazadas) {
      _calles.add(orig);
      _indiceCalles[orig.clave] = orig;
      _bindings.agregarCalle(orig.origen, orig.destino, orig.metros, orig.nombreJiron,
          flagsVia: orig.flags);
    }
    for (final id in accion.idsNodosCreados) {
      _esquinas.remove(id);
      _entregasSeleccionadas.remove(id);
      if (_origenSeleccionado == id) {
        _origenSeleccionado = null;
      }
    }

    _guardarEstadoMunicipalEnDisco();
    sincronizarMotor(forzar: true);
    return accion;
  }

  void eliminarCalleManual(CalleEdge calle) {
    _calles.removeWhere((c) => c.clave == calle.clave);
    _indiceCalles.remove(calle.clave);
    if (_usarIsolate) {
      unawaited(
        _isolateClient
            .eliminarCalle(calle.origen, calle.destino)
            .then((_) => refrescarOverlaysGeoJsonAsync()),
      );
    } else {
      _bindings.eliminarCalle(calle.origen, calle.destino);
    }
    _historialDibujo.removeWhere((h) => h.calleCreada.clave == calle.clave);
    _guardarEstadoMunicipalEnDisco();
    sincronizarMotor(forzar: true);
  }

  // --- Catastro GeoJSON Externo ---

  /// Analiza un GeoJSON catastral usando C++ simdjson (Dry-Run con autodeteccion UTM 19S)
  /// cuando el Worker Isolate esta activo, o fallback Dart si es test unitario sin Isolate.
  Future<ResultadoAnalisisGeoJson?> analizarGeoJsonAsync(
    String jsonStr,
    String nombreArchivo,
  ) async {
    final dartPreview = analizarGeoJson(jsonStr, nombreArchivo);
    if (!_usarIsolate) return dartPreview;

    final rep = await _isolateClient.analizarGeoJson(jsonStr, inline: true);
    if (!rep.ok) return null;
    return ResultadoAnalisisGeoJson(
      nombreArchivo: nombreArchivo,
      totalEsquinas: rep.nodesAdded,
      totalCalles: rep.edgesAdded,
      metrosTotales: rep.totalMeters,
      esquinas: dartPreview?.esquinas ?? const [],
      calles: dartPreview?.calles ?? const [],
      wasUtm19s: rep.wasUtm19s,
      intersectionsCreated: rep.intersectionsCreated,
      danglesSnapped: rep.danglesSnapped,
      isolatedComponents: rep.isolatedComponents,
      detectedCrs: rep.detectedCrs,
      rutaOContenido: jsonStr,
      esInline: true,
    );
  }

  Future<void> incorporarGeoJsonPreviewAsync(ResultadoAnalisisGeoJson preview) async {
    if (_usarIsolate && preview.rutaOContenido != null) {
      await _isolateClient.incorporarGeoJson(
        preview.rutaOContenido!,
        inline: preview.esInline,
        layerName: preview.nombreArchivo,
      );
      if (!_capasCatastroCargadas.contains(preview.nombreArchivo)) {
        _capasCatastroCargadas.add(preview.nombreArchivo);
      }
      for (final e in preview.esquinas) {
        _esquinas[e.id] = e;
      }
      for (final c in preview.calles) {
        _calles.add(c);
        _jirones.add(c.nombreJiron);
      }
      await refrescarOverlaysGeoJsonAsync(notificar: false);
      recalcularRuta();
      notifyListeners();
      return;
    }
    incorporarGeoJsonPreview(preview);
  }

  ResultadoAnalisisGeoJson? analizarGeoJson(String jsonStr, String nombreArchivo) {
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final features = (decoded['features'] as List<dynamic>?) ?? const [];
      final esquinasMap = <int, EsquinaNode>{};
      final callesList = <CalleEdge>[];
      final idMap = <int, int>{};

      for (final raw in features) {
        final feat = raw as Map<String, dynamic>;
        final geom = feat['geometry'] as Map<String, dynamic>?;
        if (geom == null || geom['type'] != 'Point') continue;
        final props = (feat['properties'] as Map<String, dynamic>?) ?? const {};
        final coords = geom['coordinates'] as List<dynamic>;
        if (coords.length < 2) continue;

        final lon = (coords[0] as num).toDouble();
        final lat = (coords[1] as num).toDouble();
        final idOrig = (props['id'] as num?)?.toInt() ?? _nextCustomNodeId++;
        final colisiona = _esquinas.containsKey(idOrig) ||
            (_usarIsolate && idOrig <= _graphStats.baseNodes);
        final idNuevo = colisiona ? _nextCustomNodeId++ : idOrig;
        idMap[idOrig] = idNuevo;

        final nombre = (props['nombre'] ?? props['name'] ?? 'Catastro #$idNuevo').toString();
        esquinasMap[idNuevo] = EsquinaNode(
          id: idNuevo,
          nombre: nombre,
          posicion: LatLng(lat, lon),
          esPoi: true,
          esCatastro: true,
        );
      }

      double metrosTotales = 0.0;
      for (final raw in features) {
        final feat = raw as Map<String, dynamic>;
        final geom = feat['geometry'] as Map<String, dynamic>?;
        if (geom == null || geom['type'] != 'LineString') continue;
        final props = (feat['properties'] as Map<String, dynamic>?) ?? const {};
        final rawCoords = geom['coordinates'] as List<dynamic>;
        if (rawCoords.length < 2) continue;

        final origRaw = (props['origen'] ?? props['source']) as num?;
        final destRaw = (props['destino'] ?? props['target']) as num?;
        if (origRaw == null || destRaw == null) continue;

        final u = idMap[origRaw.toInt()] ?? origRaw.toInt();
        final v = idMap[destRaw.toInt()] ?? destRaw.toInt();
        final jiron =
            (props['jiron'] ?? props['nombre_jiron'] ?? props['name'] ?? 'Vía Catastral').toString();

        final geometria = <LatLng>[];
        for (final pt in rawCoords) {
          final pair = pt as List<dynamic>;
          geometria.add(LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble()));
        }

        double metros = (props['metros'] as num?)?.toDouble() ?? 0.0;
        if (metros <= 0.0) {
          for (int i = 0; i + 1 < geometria.length; i++) {
            metros += distanciaHaversine(geometria[i], geometria[i + 1]);
          }
        }
        metrosTotales += metros;

        callesList.add(
          CalleEdge(
            origen: u,
            destino: v,
            metros: metros,
            nombreJiron: jiron,
            geometria: geometria,
            esCatastro: true,
            fuente: 'catastro:$nombreArchivo',
          ),
        );
      }

      return ResultadoAnalisisGeoJson(
        nombreArchivo: nombreArchivo,
        totalEsquinas: esquinasMap.length,
        totalCalles: callesList.length,
        metrosTotales: metrosTotales,
        esquinas: esquinasMap.values.toList(),
        calles: callesList,
      );
    } catch (_) {
      return null;
    }
  }

  void incorporarGeoJsonPreview(ResultadoAnalisisGeoJson preview) {
    for (final e in preview.esquinas) {
      _esquinas[e.id] = e;
      _bindings.agregarEsquina(e.id, e.nombre);
    }
    for (final c in preview.calles) {
      _calles.add(c);
      _jirones.add(c.nombreJiron);
    }
    if (!_capasCatastroCargadas.contains(preview.nombreArchivo)) {
      _capasCatastroCargadas.add(preview.nombreArchivo);
    }
    sincronizarMotor(forzar: true);
  }

  void quitarCapaCatastro(String capa) {
    final aQuitar = _calles.where((c) => c.fuente == 'catastro:$capa').toList();
    if (_usarIsolate) {
      unawaited(
        _isolateClient.quitarCapaCatastro(capa).then((_) => refrescarOverlaysGeoJsonAsync()),
      );
    } else {
      for (final c in aQuitar) {
        _bindings.eliminarCalle(c.origen, c.destino);
      }
    }
    _calles.removeWhere((c) => c.fuente == 'catastro:$capa');
    _capasCatastroCargadas.remove(capa);
    sincronizarMotor(forzar: true);
  }

  /// Flujo óptimo de actualización catastral (manifest.json -> reemplazo atómico en memoria).
  Future<bool> aplicarActualizacionCatastroOta() async {
    if (!actualizacionCatastroDisponible) return false;
    await GestorMapaOffline.instance.aplicarActualizacionOta(
      onRecargarCatastro: () async {
        final contenido = await leerContenidoAsset('assets/data/catastro_puno.geojson');
        if (contenido != null) {
          final preview = analizarGeoJson(contenido, 'puno_catastro_v2.bin');
          if (preview != null) {
            incorporarGeoJsonPreview(preview);
          }
        }
      },
    );
    _versionCatastroLocal = _versionCatastroRemota;
    notifyListeners();
    return true;
  }

  List<({LatLng centro, int tramos})> _agruparClustersJironEnMemoria(String nombreJiron) {
    final normObj = normalizarTexto(nombreJiron);
    final tramos = _calles.where((c) => normalizarTexto(c.nombreJiron) == normObj).toList();
    if (tramos.isEmpty) return const [];

    final clusters = <({double sumLat, double sumLon, int count})>[];
    for (final c in tramos) {
      final pts = geometriaDeCalle(c);
      if (pts.isEmpty) continue;
      final mid = pts[pts.length ~/ 2];
      int bestIdx = -1;
      double bestD = 3500.0;
      for (int i = 0; i < clusters.length; i++) {
        final cl = clusters[i];
        final d = distanciaHaversine(mid, LatLng(cl.sumLat / cl.count, cl.sumLon / cl.count));
        if (d <= bestD) {
          bestD = d;
          bestIdx = i;
        }
      }
      if (bestIdx >= 0) {
        final cl = clusters[bestIdx];
        clusters[bestIdx] = (
          sumLat: cl.sumLat + mid.latitude,
          sumLon: cl.sumLon + mid.longitude,
          count: cl.count + 1,
        );
      } else {
        clusters.add((sumLat: mid.latitude, sumLon: mid.longitude, count: 1));
      }
    }
    clusters.sort((a, b) => b.count.compareTo(a.count));
    return clusters
        .map((cl) => (centro: LatLng(cl.sumLat / cl.count, cl.sumLon / cl.count), tramos: cl.count))
        .toList();
  }

  Future<LatLng?> centroDeJironAsync(String nombreJiron, {LatLng? puntoReferencia}) async {
    final local = centroDeJiron(nombreJiron, puntoReferencia: puntoReferencia);
    if (local != null) return local;
    if (_usarIsolate) {
      return _isolateClient.centroJiron(nombreJiron, puntoReferencia: puntoReferencia);
    }
    return null;
  }

  /// Obtiene la geometría completa (clúster más cercano a [puntoReferencia]) de un jirón/avenida
  /// para resaltarlo en el mapa. Usa C++20 vía Isolate en producción y fallback en memoria en tests.
  Future<ResaltadoBusqueda?> obtenerResaltadoJironAsync(
    String nombreJiron, {
    LatLng? puntoReferencia,
  }) async {
    final canon = resolverNombreCanonicoJiron(nombreJiron);
    final estaBloqueadoGlobal = _jironesBloqueados.contains(canon);
    if (_usarIsolate) {
      final raw = await _isolateClient.exportarJironGeoJson(
        canon,
        puntoReferencia: puntoReferencia,
      );
      final parsed = ResaltadoBusqueda.desdeGeoJson(
        raw,
        tipo: TipoResaltadoBusqueda.jiron,
        forzarBloqueado: estaBloqueadoGlobal,
      );
      if (parsed != null) return parsed;
    }

    // Fallback en memoria (tests unitarios/widget sin Isolate o calles recién trazadas)
    final normObj = normalizarTexto(nombreJiron);
    if (normObj.isEmpty) return null;
    final tramos = <({CalleEdge calle, List<LatLng> pts, LatLng mid, bool bloq})>[];
    for (final c in _calles) {
      if (normalizarTexto(c.nombreJiron) != normObj) continue;
      final pts = geometriaDeCalle(c);
      if (pts.length < 2) continue;
      tramos.add((
        calle: c,
        pts: pts,
        mid: pts[pts.length ~/ 2],
        bloq: estaBloqueadoGlobal || esCalleBloqueada(c),
      ));
    }
    if (tramos.isEmpty) return null;

    // Clustering espacial single-linkage (BFS <= 1200 m) igual que el motor C++20
    const double enlaceMaxM = 1200.0;
    final visitados = List<bool>.filled(tramos.length, false);
    final clusters = <List<int>>[];
    bool cercanos(
      ({CalleEdge calle, List<LatLng> pts, LatLng mid, bool bloq}) a,
      ({CalleEdge calle, List<LatLng> pts, LatLng mid, bool bloq}) b,
    ) {
      if (distanciaHaversine(a.mid, b.mid) <= enlaceMaxM) return true;
      if (distanciaHaversine(a.pts.first, b.pts.first) <= enlaceMaxM) return true;
      if (distanciaHaversine(a.pts.first, b.pts.last) <= enlaceMaxM) return true;
      if (distanciaHaversine(a.pts.last, b.pts.first) <= enlaceMaxM) return true;
      if (distanciaHaversine(a.pts.last, b.pts.last) <= enlaceMaxM) return true;
      return false;
    }

    for (int i = 0; i < tramos.length; i++) {
      if (visitados[i]) continue;
      visitados[i] = true;
      final cola = <int>[i];
      for (int q = 0; q < cola.length; q++) {
        final cur = cola[q];
        for (int j = 0; j < tramos.length; j++) {
          if (!visitados[j] && cercanos(tramos[cur], tramos[j])) {
            visitados[j] = true;
            cola.add(j);
          }
        }
      }
      clusters.add(cola);
    }

    List<int> elegido = clusters.first;
    if (puntoReferencia != null && clusters.length > 1) {
      double mejorDist = double.infinity;
      for (final cl in clusters) {
        double cmin = double.infinity;
        for (final idx in cl) {
          final d = distanciaHaversine(puntoReferencia, tramos[idx].mid);
          if (d < cmin) cmin = d;
        }
        if (cmin < mejorDist) {
          mejorDist = cmin;
          elegido = cl;
        }
      }
    } else if (clusters.length > 1) {
      clusters.sort((a, b) => b.length.compareTo(a.length));
      elegido = clusters.first;
    }

    return _construirResaltadoDesdeTramosMemoria(
      tramosElegidos: [for (final idx in elegido) tramos[idx]],
      tipo: TipoResaltadoBusqueda.jiron,
      titulo: tramos[elegido.first].calle.nombreJiron,
      forzarBloqueado: estaBloqueadoGlobal,
    );
  }

  /// Obtiene la geometría de una sola arista (código catastral `COD_CAT` o tramo local tocado).
  Future<ResaltadoBusqueda?> obtenerResaltadoAristaAsync({
    int? edgeId,
    int? uExt,
    int? vExt,
    String? tituloOverride,
    String? subtituloOverride,
    TipoResaltadoBusqueda tipo = TipoResaltadoBusqueda.catastro,
  }) async {
    if (_usarIsolate && edgeId != null && edgeId >= 0) {
      final raw = await _isolateClient.exportarAristaGeoJson(edgeId);
      final parsed = ResaltadoBusqueda.desdeGeoJson(
        raw,
        tipo: tipo,
        tituloOverride: tituloOverride,
        subtituloOverride: subtituloOverride,
      );
      if (parsed != null) return parsed;
    }
    if (uExt != null && vExt != null) {
      final c = resolverCalleEntre(uExt, vExt);
      if (c != null) {
        final pts = geometriaDeCalle(c);
        if (pts.length >= 2) {
          return _construirResaltadoDesdeTramosMemoria(
            tramosElegidos: [
              (calle: c, pts: pts, mid: pts[pts.length ~/ 2], bloq: esCalleBloqueada(c)),
            ],
            tipo: tipo,
            titulo: (tituloOverride != null && tituloOverride.trim().isNotEmpty)
                ? tituloOverride.trim()
                : c.nombreJiron,
            subtituloOverride: subtituloOverride,
          );
        }
      }
    }
    return null;
  }

  ResaltadoBusqueda _construirResaltadoDesdeTramosMemoria({
    required List<({CalleEdge calle, List<LatLng> pts, LatLng mid, bool bloq})> tramosElegidos,
    required TipoResaltadoBusqueda tipo,
    required String titulo,
    String? subtituloOverride,
    bool forzarBloqueado = false,
  }) {
    final todosPts = <LatLng>[];
    double sumLat = 0.0;
    double sumLon = 0.0;
    double totalM = 0.0;
    int bloqCount = 0;
    final features = <Map<String, Object?>>[];

    for (final t in tramosElegidos) {
      todosPts.addAll(t.pts);
      sumLat += t.mid.latitude;
      sumLon += t.mid.longitude;
      totalM += t.calle.metros;
      if (t.bloq) bloqCount++;
      features.add({
        'type': 'Feature',
        'properties': {
          'jiron': t.calle.nombreJiron,
          'metros': t.calle.metros,
          'blocked': t.bloq,
        },
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            for (final p in t.pts) [p.longitude, p.latitude],
          ],
        },
      });
    }

    final limites = GeoBounds.fromPoints(todosPts);
    final avg = LatLng(sumLat / tramosElegidos.length, sumLon / tramosElegidos.length);
    LatLng ancla = tramosElegidos.first.mid;
    double bestD = double.infinity;
    for (final pt in todosPts) {
      final d = distanciaHaversine(avg, pt);
      if (d < bestD) {
        bestD = d;
        ancla = pt;
      }
    }

    final anyBlocked = forzarBloqueado || bloqCount > 0;
    final resumen = ResaltadoBusqueda.formatearResumenVia(
      cuadras: tramosElegidos.length,
      metros: totalM,
      bloqueada: anyBlocked,
      cuadrasBloqueadas: bloqCount,
    );
    final subtitulo = (subtituloOverride != null && subtituloOverride.trim().isNotEmpty)
        ? '${subtituloOverride.trim()} • $resumen'
        : resumen;

    final geoJson = jsonEncode({
      'type': 'FeatureCollection',
      if (limites != null) 'bbox': [limites.west, limites.south, limites.east, limites.north],
      'properties': {
        'name': titulo,
        'segments': tramosElegidos.length,
        'total_meters': totalM,
        'center_lat': ancla.latitude,
        'center_lon': ancla.longitude,
        'blocked_segments': bloqCount,
        'any_blocked': anyBlocked,
      },
      'features': features,
    });

    return ResaltadoBusqueda(
      tipo: tipo,
      titulo: titulo,
      subtitulo: subtitulo,
      puntoAncla: ancla,
      limites: limites,
      geoJsonLineas: geoJson,
      cuadras: tramosElegidos.length,
      metrosTotales: totalM,
      tieneBloqueos: anyBlocked,
      cuadrasBloqueadas: bloqCount,
    );
  }

  static bool _coincideTokensTexto(String queryNorm, String textoNorm) {
    if (queryNorm.isEmpty) return true;
    if (textoNorm.contains(queryNorm)) return true;
    final tokens = queryNorm.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return true;
    for (final t in tokens) {
      if (textoNorm.contains(t)) continue;
      if (t == 'jiron' && textoNorm.contains('jr')) continue;
      if (t == 'jr' && textoNorm.contains('jiron')) continue;
      if (t == 'avenida' && textoNorm.contains('av')) continue;
      if (t == 'av' && textoNorm.contains('avenida')) continue;
      return false;
    }
    return true;
  }

  /// Búsqueda por prefijo respaldada por C++20 Bloom Filter O(1) + B+Tree O(log_B n + k).
  Future<SearchBatchResult> buscarEnPunoAsync(
    String query, {
    int kindMask = 7,
    int limit = 30,
    LatLng? puntoReferencia,
  }) async {
    if (_usarIsolate) {
      final res = await _isolateClient.buscarPrefijo(
        query,
        kindMask: kindMask,
        limit: limit,
        puntoReferencia: puntoReferencia,
      );
      if (res == null) {
        return const SearchBatchResult(hits: [], queryUs: 0.0);
      }
      _ultimaBusquedaUs = res.queryUs;
      _searchStats = await _isolateClient.obtenerEstadisticasBusqueda();
      return res;
    }

    // Respaldo síncrono ligero cuando no hay Worker Isolate (tests con GeoJSON en memoria)
    final qNorm = normalizarTexto(query);
    final hits = <SearchHit>[];
    if ((kindMask & 2) != 0) {
      final idsVistos = <int>{};
      for (final e in _esquinas.values) {
        if (e.esVirtual || !idsVistos.add(e.id)) continue;
        if (qNorm.isEmpty && !e.esPoi) continue;
        if (qNorm.isNotEmpty &&
            !_coincideTokensTexto(qNorm, normalizarTexto(e.nombre)) &&
            e.id.toString() != qNorm) {
          continue;
        }
        hits.add(SearchHit(
          kind: SearchHitKind.poi,
          id: e.id,
          punto: e.posicion,
          aux: e.esPoi ? 1 : 0,
          nombre: e.nombre,
          subtitulo: e.esPoi ? 'Lugar destacado' : 'Intersección vial',
        ));
      }
    }
    if ((kindMask & 1) != 0) {
      for (final j in _jirones) {
        if (_reViaLocalGenerica.hasMatch(j)) continue;
        if (qNorm.isNotEmpty && !_coincideTokensTexto(qNorm, normalizarTexto(j))) continue;
        final clusters = _agruparClustersJironEnMemoria(j);
        if (clusters.isEmpty) {
          hits.add(SearchHit(
            kind: SearchHitKind.jiron,
            id: j.hashCode,
            punto: const LatLng(-15.8385, -70.0219),
            aux: 1,
            nombre: j,
            subtitulo: 'Jirón / Avenida',
          ));
        } else {
          for (int ci = 0; ci < clusters.length; ci++) {
            final cl = clusters[ci];
            hits.add(SearchHit(
              kind: SearchHitKind.jiron,
              id: j.hashCode ^ (ci * 31),
              punto: cl.centro,
              aux: cl.tramos,
              nombre: j,
              subtitulo: 'Jirón / Avenida',
            ));
          }
        }
      }
    }
    if (puntoReferencia != null && hits.length > 1) {
      double scoreHit(SearchHit h) {
        final n = normalizarTexto(h.nombre);
        double score = 40.0;
        if (qNorm.isNotEmpty) {
          if (n == qNorm) {
            score = 120.0;
          } else if (n.startsWith(qNorm)) {
            score = 70.0;
          }
        }
        if (h.kind == SearchHitKind.poi) score += 20.0;
        final distKm = distanciaHaversine(puntoReferencia, h.punto) / 1000.0;
        score += 85.0 / (1.0 + distKm / 5.0);
        return score;
      }

      hits.sort((a, b) => scoreHit(b).compareTo(scoreHit(a)));
    }
    final recortados = hits.length > limit ? hits.sublist(0, limit) : hits;
    return SearchBatchResult(hits: recortados, queryUs: 0.0);
  }

  LatLng? centroDeJiron(String nombreJiron, {LatLng? puntoReferencia}) {
    final clusters = _agruparClustersJironEnMemoria(nombreJiron);
    if (clusters.isEmpty) return null;
    if (puntoReferencia == null || clusters.length == 1) {
      return clusters.first.centro;
    }
    var mejor = clusters.first.centro;
    double mejorDist = distanciaHaversine(puntoReferencia, mejor);
    for (int i = 1; i < clusters.length; i++) {
      final d = distanciaHaversine(puntoReferencia, clusters[i].centro);
      if (d < mejorDist) {
        mejorDist = d;
        mejor = clusters[i].centro;
      }
    }
    return mejor;
  }

  /// Respaldo en memoria para tests unitarios sin Isolate; en ejecución normal usa `buscarEnPunoAsync`.
  ({List<EsquinaNode> esquinas, List<String> jirones}) buscarEnPuno(String query) {
    final q = normalizarTexto(query);

    if (q.isEmpty) {
      final pois = _esquinas.values.where((e) => e.esPoi && !e.esVirtual).take(12).toList();
      final jironesPrincipales = _jirones
          .where((j) => !_reViaLocalGenerica.hasMatch(j))
          .take(15)
          .toList()
        ..sort();
      return (esquinas: pois, jirones: jironesPrincipales);
    }

    final pois = <EsquinaNode>[];
    final intersecciones = <EsquinaNode>[];
    final idsVistos = <int>{};

    for (final e in _esquinas.values) {
      if (e.esVirtual || !idsVistos.add(e.id)) continue;
      if (normalizarTexto(e.nombre).contains(q) || e.id.toString() == q) {
        if (e.esPoi) {
          pois.add(e);
        } else {
          intersecciones.add(e);
        }
      }
      if (pois.length + intersecciones.length >= 30) break;
    }

    final callesMatch = _jirones
        .where((j) => !_reViaLocalGenerica.hasMatch(j) && normalizarTexto(j).contains(q))
        .take(25)
        .toList()
      ..sort();

    return (
      esquinas: [...pois, ...intersecciones].take(25).toList(),
      jirones: callesMatch.take(30).toList(),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    if (_usarIsolate) {
      unawaited(_isolateClient.dispose());
    }
    _bindings.dispose();
    super.dispose();
  }
}
