import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io' show Directory, File, Platform;
import 'package:ffi/ffi.dart';

class NativeEngineLoadException implements Exception {
  final String message;
  final List<String> attemptedPaths;
  const NativeEngineLoadException(this.message, this.attemptedPaths);

  @override
  String toString() => '$message (rutas intentadas: ${attemptedPaths.join(", ")})';
}

// =========================================================================
// Structs POD C ABI v2 (identicos a native_engine/include/ffi_bridge.h)
// =========================================================================

final class MotorSnapResult extends ffi.Struct {
  @ffi.Int32()
  external int found;
  @ffi.Uint32()
  external int edgeId;
  @ffi.Int32()
  external int uExt;
  @ffi.Int32()
  external int vExt;
  @ffi.Double()
  external double fractionT;
  @ffi.Double()
  external double projLat;
  @ffi.Double()
  external double projLon;
  @ffi.Double()
  external double distM;
  @ffi.Uint32()
  external int flags;
  @ffi.Int32()
  external int isBlocked;
}

final class MotorStopPoint extends ffi.Struct {
  @ffi.Int32()
  external int stopId;
  @ffi.Int32()
  external int nodeExt;
  @ffi.Uint32()
  external int edgeId;
  @ffi.Double()
  external double fractionT;
  @ffi.Double()
  external double lat;
  @ffi.Double()
  external double lon;
}

final class MotorRouteStats extends ffi.Struct {
  @ffi.Double()
  external double totalDistanceM;
  @ffi.Double()
  external double totalTimeS;
  @ffi.Double()
  external double computeTimeUs;
  @ffi.Uint32()
  external int nodesExpanded;
  @ffi.Int32()
  external int numCamino;
  @ffi.Int32()
  external int numPoly;
  @ffi.Int32()
  external int numOrden;
  @ffi.Int32()
  external int numInalcanzables;
  @ffi.Uint32()
  external int solverCode;
}

final class MotorCadastreReport extends ffi.Struct {
  @ffi.Int32()
  external int ok;
  @ffi.Int32()
  external int wasUtm19s;
  @ffi.Uint32()
  external int nodesAdded;
  @ffi.Uint32()
  external int edgesAdded;
  @ffi.Uint32()
  external int intersectionsCreated;
  @ffi.Uint32()
  external int danglesSnapped;
  @ffi.Uint32()
  external int isolatedComponents;
  @ffi.Double()
  external double totalMeters;

  @ffi.Array(48)
  external ffi.Array<ffi.Uint8> detectedCrs;

  @ffi.Array(192)
  external ffi.Array<ffi.Uint8> errorMessage;
}

final class MotorGraphStats extends ffi.Struct {
  @ffi.Uint32()
  external int totalNodes;
  @ffi.Uint32()
  external int baseNodes;
  @ffi.Uint32()
  external int baseEdges;
  @ffi.Uint32()
  external int totalEdges;
  @ffi.Uint64()
  external int deltaVersion;
}

final class MotorSearchHit extends ffi.Struct {
  @ffi.Uint8()
  external int kind;
  @ffi.Int32()
  external int id;
  @ffi.Double()
  external double lat;
  @ffi.Double()
  external double lon;
  @ffi.Uint32()
  external int aux;

  @ffi.Array(128)
  external ffi.Array<ffi.Uint8> nombre;

  @ffi.Array(96)
  external ffi.Array<ffi.Uint8> subtitulo;
}

final class MotorSearchStats extends ffi.Struct {
  @ffi.Uint64()
  external int bloomBits;
  @ffi.Uint32()
  external int bloomHashes;
  @ffi.Uint64()
  external int bloomRejections;
  @ffi.Uint32()
  external int bplusEntries;
  @ffi.Uint32()
  external int bplusLeaves;
  @ffi.Uint32()
  external int bplusHeight;
}

final class MotorManeuverStep extends ffi.Struct {
  @ffi.Uint8()
  external int type;
  @ffi.Double()
  external double lat;
  @ffi.Double()
  external double lon;
  @ffi.Double()
  external double distanceM;
  @ffi.Double()
  external double durationS;
  @ffi.Float()
  external double bearingBefore;
  @ffi.Float()
  external double bearingAfter;

  @ffi.Array(96)
  external ffi.Array<ffi.Uint8> streetName;
}

String decodeFixedCString(ffi.Array<ffi.Uint8> arr, int maxLen) {
  final bytes = <int>[];
  for (int i = 0; i < maxLen; i++) {
    final b = arr[i];
    if (b == 0) break;
    bytes.add(b);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

// =========================================================================
// Typedefs C / Dart
// =========================================================================
typedef _MotorCrearC = ffi.Pointer<ffi.Void> Function();
typedef MotorCrearDart = ffi.Pointer<ffi.Void> Function();

typedef _MotorDestruirC = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef MotorDestruirDart = void Function(ffi.Pointer<ffi.Void>);

typedef _MotorCargarPathC = ffi.Bool Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef MotorCargarPathDart = bool Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);

typedef _MotorAgregarEsquinaC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Pointer<Utf8>);
typedef MotorAgregarEsquinaDart = void Function(ffi.Pointer<ffi.Void>, int, ffi.Pointer<Utf8>);

typedef _MotorAgregarCalleFlagsC = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Int32, ffi.Double, ffi.Pointer<Utf8>, ffi.Int32);
typedef MotorAgregarCalleFlagsDart = void Function(
    ffi.Pointer<ffi.Void>, int, int, double, ffi.Pointer<Utf8>, int);

typedef _MotorEliminarCalleC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Int32);
typedef MotorEliminarCalleDart = void Function(ffi.Pointer<ffi.Void>, int, int);

typedef _MotorFijarModoC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32);
typedef MotorFijarModoDart = void Function(ffi.Pointer<ffi.Void>, int);

typedef _MotorBloquearCalleC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Int32, ffi.Bool);
typedef MotorBloquearCalleDart = void Function(ffi.Pointer<ffi.Void>, int, int, bool);

typedef _MotorBloquearEsquinaC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Bool);
typedef MotorBloquearEsquinaDart = void Function(ffi.Pointer<ffi.Void>, int, bool);

typedef _MotorBloquearJironC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Bool);
typedef MotorBloquearJironDart = void Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, bool);

typedef _MotorCalcularRecorridoModoC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
);
typedef MotorCalcularRecorridoModoDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Int32>,
  int,
  ffi.Pointer<ffi.Int32>,
  int,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
);

typedef _MotorMapMatchC = ffi.Bool Function(
  ffi.Pointer<ffi.Void>,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
  ffi.Pointer<MotorSnapResult>,
);
typedef MotorMapMatchDart = bool Function(
  ffi.Pointer<ffi.Void>,
  double,
  double,
  double,
  double,
  int,
  ffi.Pointer<MotorSnapResult>,
);

typedef _MotorCalcularRutaProyectadaC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Int32,
  ffi.Int32,
  ffi.Bool,
  ffi.Pointer<ffi.Int32>,
  ffi.Int32,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Int32,
  ffi.Pointer<MotorRouteStats>,
);
typedef MotorCalcularRutaProyectadaDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Pointer<MotorStopPoint>,
  int,
  int,
  bool,
  ffi.Pointer<ffi.Int32>,
  int,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
  int,
  ffi.Pointer<ffi.Int32>,
  int,
  ffi.Pointer<ffi.Int32>,
  int,
  ffi.Pointer<MotorRouteStats>,
);

typedef _MotorAnalizarGeoJsonC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Bool, ffi.Pointer<MotorCadastreReport>);
typedef MotorAnalizarGeoJsonDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, bool, ffi.Pointer<MotorCadastreReport>);

typedef _MotorIncorporarGeoJsonC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Bool, ffi.Pointer<Utf8>, ffi.Pointer<MotorCadastreReport>);
typedef MotorIncorporarGeoJsonDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, bool, ffi.Pointer<Utf8>, ffi.Pointer<MotorCadastreReport>);

typedef _MotorQuitarCapaC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef MotorQuitarCapaDart = void Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);

typedef _MotorAgregarCalleManualC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Int32,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<Utf8>,
  ffi.Int32,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
);
typedef MotorAgregarCalleManualDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  double,
  double,
  double,
  double,
  double,
  ffi.Pointer<Utf8>,
  int,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
);

typedef _MotorObtenerInfoAristaC = ffi.Bool Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint32,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Uint32>,
  ffi.Pointer<Utf8>,
  ffi.Int32,
);
typedef MotorObtenerInfoAristaDart = bool Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Uint32>,
  ffi.Pointer<Utf8>,
  int,
);

typedef _MotorObtenerEstadisticasGrafoC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<MotorGraphStats>);
typedef MotorObtenerEstadisticasGrafoDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<MotorGraphStats>);

typedef _MotorBuscarPrefijoC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<MotorSearchHit>,
  ffi.Int32,
  ffi.Pointer<ffi.Double>,
);
typedef MotorBuscarPrefijoDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
  int,
  ffi.Pointer<MotorSearchHit>,
  int,
  ffi.Pointer<ffi.Double>,
);

typedef _MotorBuscarPrefijoCercaC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Int32,
  ffi.Int32,
  ffi.Bool,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<MotorSearchHit>,
  ffi.Int32,
  ffi.Pointer<ffi.Double>,
);
typedef MotorBuscarPrefijoCercaDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
  int,
  bool,
  double,
  double,
  ffi.Pointer<MotorSearchHit>,
  int,
  ffi.Pointer<ffi.Double>,
);

typedef _MotorExisteCodigoCatastralBloomC = ffi.Bool Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef MotorExisteCodigoCatastralBloomDart = bool Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);

typedef _MotorObtenerEstadisticasBusquedaC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<MotorSearchStats>);
typedef MotorObtenerEstadisticasBusquedaDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<MotorSearchStats>);

typedef _MotorCentroJironC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>);
typedef MotorCentroJironDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>);

typedef _MotorCentroJironCercaC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<Utf8>,
    ffi.Bool,
    ffi.Double,
    ffi.Double,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>);
typedef MotorCentroJironCercaDart = bool Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<Utf8>,
    bool,
    double,
    double,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>);

typedef _MotorObtenerCoordNodoC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Pointer<Utf8>, ffi.Int32);
typedef MotorObtenerCoordNodoDart = bool Function(
    ffi.Pointer<ffi.Void>, int, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Pointer<Utf8>, int);

typedef _MotorExportarGeoJsonCapaC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
  ffi.Pointer<Utf8>,
  ffi.Int32,
);
typedef MotorExportarGeoJsonCapaDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
  double,
  double,
  double,
  int,
  ffi.Pointer<Utf8>,
  int,
);

typedef _MotorExportarJironGeoJsonC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Bool,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<Utf8>,
  ffi.Int32,
);
typedef MotorExportarJironGeoJsonDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  bool,
  double,
  double,
  ffi.Pointer<Utf8>,
  int,
);

typedef _MotorExportarAristaGeoJsonC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint32,
  ffi.Pointer<Utf8>,
  ffi.Int32,
);
typedef MotorExportarAristaGeoJsonDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<Utf8>,
  int,
);

typedef _MotorFijarAlgoritmoRuteoC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32);
typedef MotorFijarAlgoritmoRuteoDart = void Function(ffi.Pointer<ffi.Void>, int);

typedef _MotorCalcularRutaAlternativaC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Int32,
  ffi.Bool,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
);
typedef MotorCalcularRutaAlternativaDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Pointer<MotorStopPoint>,
  int,
  bool,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
  int,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
);

typedef _MotorExtraerManiobrasC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Pointer<MotorManeuverStep>,
  ffi.Int32,
);
typedef MotorExtraerManiobrasDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<MotorManeuverStep>,
  int,
);

typedef _MotorCalcularEtasModosC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Int32,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
);
typedef MotorCalcularEtasModosDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<MotorStopPoint>,
  ffi.Pointer<MotorStopPoint>,
  int,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Double>,
);

typedef _MotorFijarTransporteC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32);
typedef MotorFijarTransporteDart = void Function(ffi.Pointer<ffi.Void>, int);

/// Bindings puros C ABI v1+v2 sin estado Mock silencioso.
class RoutingFfiRaw {
  final ffi.DynamicLibrary dylib;

  late final MotorCrearDart motorCrear;
  late final MotorDestruirDart motorDestruir;
  late final MotorCargarPathDart motorCargarArchivo;
  late final MotorCargarPathDart motorCargarGeojson;
  late final MotorCargarPathDart motorCargarBinario;
  late final MotorAgregarEsquinaDart motorAgregarEsquina;
  late final MotorAgregarCalleFlagsDart motorAgregarCalleFlags;
  late final MotorEliminarCalleDart motorEliminarCalle;
  late final MotorFijarModoDart motorFijarModo;
  late final MotorBloquearCalleDart motorBloquearCalle;
  late final MotorBloquearEsquinaDart motorBloquearEsquina;
  late final MotorBloquearJironDart motorBloquearJiron;
  late final MotorCalcularRecorridoModoDart motorCalcularRecorridoModo;

  // v2
  late final MotorMapMatchDart motorMapMatch;
  late final MotorCalcularRutaProyectadaDart motorCalcularRutaProyectada;
  late final MotorAnalizarGeoJsonDart motorAnalizarGeoJsonCatastro;
  late final MotorIncorporarGeoJsonDart motorIncorporarGeoJsonCatastro;
  late final MotorQuitarCapaDart motorQuitarCapaCatastro;
  late final MotorAgregarCalleManualDart motorAgregarCalleManual;
  late final MotorObtenerInfoAristaDart motorObtenerInfoArista;
  late final MotorObtenerEstadisticasGrafoDart motorObtenerEstadisticasGrafo;
  late final MotorBuscarPrefijoDart motorBuscarPrefijo;
  late final MotorBuscarPrefijoCercaDart motorBuscarPrefijoCerca;
  late final MotorExisteCodigoCatastralBloomDart motorExisteCodigoCatastralBloom;
  late final MotorObtenerEstadisticasBusquedaDart motorObtenerEstadisticasBusqueda;
  late final MotorCentroJironDart motorCentroJiron;
  late final MotorCentroJironCercaDart motorCentroJironCerca;
  late final MotorObtenerCoordNodoDart motorObtenerCoordNodo;
  late final MotorExportarGeoJsonCapaDart motorExportarGeoJsonCapa;
  late final MotorExportarJironGeoJsonDart motorExportarJironGeoJson;
  late final MotorExportarAristaGeoJsonDart motorExportarAristaGeoJson;

  // v2 configuracion de algoritmo multi-parada
  late final MotorFijarAlgoritmoRuteoDart motorFijarAlgoritmoRuteo;

  // v3 Fase B
  late final MotorCalcularRutaAlternativaDart motorCalcularRutaAlternativa;
  late final MotorExtraerManiobrasDart motorExtraerManiobrasUltimaRuta;
  late final MotorCalcularEtasModosDart motorCalcularEtasModos;
  late final MotorFijarTransporteDart motorFijarTransporte;

  RoutingFfiRaw._(this.dylib) {
    motorCrear = dylib.lookupFunction<_MotorCrearC, MotorCrearDart>('motor_crear');
    motorDestruir = dylib.lookupFunction<_MotorDestruirC, MotorDestruirDart>('motor_destruir');
    motorCargarArchivo =
        dylib.lookupFunction<_MotorCargarPathC, MotorCargarPathDart>('motor_cargar_archivo');
    motorCargarGeojson =
        dylib.lookupFunction<_MotorCargarPathC, MotorCargarPathDart>('motor_cargar_geojson');
    motorCargarBinario =
        dylib.lookupFunction<_MotorCargarPathC, MotorCargarPathDart>('motor_cargar_binario');
    motorAgregarEsquina =
        dylib.lookupFunction<_MotorAgregarEsquinaC, MotorAgregarEsquinaDart>('motor_agregar_esquina');
    motorAgregarCalleFlags = dylib
        .lookupFunction<_MotorAgregarCalleFlagsC, MotorAgregarCalleFlagsDart>('motor_agregar_calle_flags');
    motorEliminarCalle =
        dylib.lookupFunction<_MotorEliminarCalleC, MotorEliminarCalleDart>('motor_eliminar_calle');
    motorFijarModo = dylib.lookupFunction<_MotorFijarModoC, MotorFijarModoDart>('motor_fijar_modo');
    motorBloquearCalle =
        dylib.lookupFunction<_MotorBloquearCalleC, MotorBloquearCalleDart>('motor_bloquear_calle');
    motorBloquearEsquina =
        dylib.lookupFunction<_MotorBloquearEsquinaC, MotorBloquearEsquinaDart>('motor_bloquear_esquina');
    motorBloquearJiron =
        dylib.lookupFunction<_MotorBloquearJironC, MotorBloquearJironDart>('motor_bloquear_jiron');
    motorCalcularRecorridoModo = dylib
        .lookupFunction<_MotorCalcularRecorridoModoC, MotorCalcularRecorridoModoDart>(
            'motor_calcular_recorrido_modo');

    motorMapMatch = dylib.lookupFunction<_MotorMapMatchC, MotorMapMatchDart>('motor_map_match');
    motorCalcularRutaProyectada = dylib
        .lookupFunction<_MotorCalcularRutaProyectadaC, MotorCalcularRutaProyectadaDart>(
            'motor_calcular_ruta_proyectada');
    motorAnalizarGeoJsonCatastro = dylib
        .lookupFunction<_MotorAnalizarGeoJsonC, MotorAnalizarGeoJsonDart>(
            'motor_analizar_geojson_catastro');
    motorIncorporarGeoJsonCatastro = dylib
        .lookupFunction<_MotorIncorporarGeoJsonC, MotorIncorporarGeoJsonDart>(
            'motor_incorporar_geojson_catastro');
    motorQuitarCapaCatastro = dylib
        .lookupFunction<_MotorQuitarCapaC, MotorQuitarCapaDart>('motor_quitar_capa_catastro');
    motorAgregarCalleManual = dylib
        .lookupFunction<_MotorAgregarCalleManualC, MotorAgregarCalleManualDart>(
            'motor_agregar_calle_manual');
    motorObtenerInfoArista = dylib
        .lookupFunction<_MotorObtenerInfoAristaC, MotorObtenerInfoAristaDart>(
            'motor_obtener_info_arista');
    motorObtenerEstadisticasGrafo = dylib
        .lookupFunction<_MotorObtenerEstadisticasGrafoC, MotorObtenerEstadisticasGrafoDart>(
            'motor_obtener_estadisticas_grafo');
    motorBuscarPrefijo = dylib
        .lookupFunction<_MotorBuscarPrefijoC, MotorBuscarPrefijoDart>('motor_buscar_prefijo');
    motorBuscarPrefijoCerca = dylib
        .lookupFunction<_MotorBuscarPrefijoCercaC, MotorBuscarPrefijoCercaDart>('motor_buscar_prefijo_cerca');
    motorExisteCodigoCatastralBloom = dylib
        .lookupFunction<_MotorExisteCodigoCatastralBloomC, MotorExisteCodigoCatastralBloomDart>(
            'motor_existe_codigo_catastral_bloom');
    motorObtenerEstadisticasBusqueda = dylib
        .lookupFunction<_MotorObtenerEstadisticasBusquedaC, MotorObtenerEstadisticasBusquedaDart>(
            'motor_obtener_estadisticas_busqueda');
    motorCentroJiron =
        dylib.lookupFunction<_MotorCentroJironC, MotorCentroJironDart>('motor_centro_jiron');
    motorCentroJironCerca = dylib
        .lookupFunction<_MotorCentroJironCercaC, MotorCentroJironCercaDart>('motor_centro_jiron_cerca');
    motorObtenerCoordNodo = dylib
        .lookupFunction<_MotorObtenerCoordNodoC, MotorObtenerCoordNodoDart>(
            'motor_obtener_coord_nodo');
    motorExportarGeoJsonCapa = dylib
        .lookupFunction<_MotorExportarGeoJsonCapaC, MotorExportarGeoJsonCapaDart>(
            'motor_exportar_geojson_capa');
    motorExportarJironGeoJson = dylib
        .lookupFunction<_MotorExportarJironGeoJsonC, MotorExportarJironGeoJsonDart>(
            'motor_exportar_jiron_geojson');
    motorExportarAristaGeoJson = dylib
        .lookupFunction<_MotorExportarAristaGeoJsonC, MotorExportarAristaGeoJsonDart>(
            'motor_exportar_arista_geojson');
    motorFijarAlgoritmoRuteo = dylib
        .lookupFunction<_MotorFijarAlgoritmoRuteoC, MotorFijarAlgoritmoRuteoDart>(
            'motor_fijar_algoritmo_ruteo');
    motorCalcularRutaAlternativa = dylib
        .lookupFunction<_MotorCalcularRutaAlternativaC, MotorCalcularRutaAlternativaDart>(
            'motor_calcular_ruta_alternativa');
    motorExtraerManiobrasUltimaRuta = dylib
        .lookupFunction<_MotorExtraerManiobrasC, MotorExtraerManiobrasDart>(
            'motor_extraer_maniobras_ultima_ruta');
    motorCalcularEtasModos = dylib
        .lookupFunction<_MotorCalcularEtasModosC, MotorCalcularEtasModosDart>(
            'motor_calcular_etas_modos');
    motorFijarTransporte = dylib
        .lookupFunction<_MotorFijarTransporteC, MotorFijarTransporteDart>(
            'motor_fijar_transporte');
  }

  static String? resolverRutaArchivo(String rutaRelativa) {
    for (final rel in [rutaRelativa, '../$rutaRelativa', '../../$rutaRelativa']) {
      if (File(rel).existsSync()) return File(rel).absolute.path;
    }
    final bases = <Directory>[
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];
    for (final base in bases) {
      Directory dir = base;
      for (int nivel = 0; nivel < 7; nivel++) {
        final candidato = File('${dir.path}${Platform.pathSeparator}$rutaRelativa');
        if (candidato.existsSync()) return candidato.absolute.path;
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }

  static RoutingFfiRaw open() {
    final candidatos = <String>[];
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      candidatos.add('$exeDir${Platform.pathSeparator}enrutador_puno.dll');
      for (final rel in [
        'native_engine/build/Release/enrutador_puno.dll',
        'native_engine/build/enrutador_puno.dll',
      ]) {
        final r = resolverRutaArchivo(rel);
        if (r != null) candidatos.add(r);
      }
      candidatos.add('enrutador_puno.dll');
    } else if (Platform.isAndroid || Platform.isLinux) {
      candidatos.add('libenrutador_puno.so');
      for (final rel in [
        'native_engine/build/libenrutador_puno.so',
        'native_engine/build/Release/libenrutador_puno.so',
      ]) {
        final r = resolverRutaArchivo(rel);
        if (r != null) candidatos.add(r);
      }
    } else if (Platform.isMacOS) {
      candidatos.add('libenrutador_puno.dylib');
    }

    for (final path in candidatos) {
      try {
        final lib = ffi.DynamicLibrary.open(path);
        return RoutingFfiRaw._(lib);
      } catch (_) {}
    }
    throw NativeEngineLoadException(
      'No se pudo cargar el motor nativo C++ (enrutador_puno)',
      candidatos,
    );
  }
}
