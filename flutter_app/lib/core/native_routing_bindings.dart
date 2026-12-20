import 'dart:ffi' as ffi;
import 'dart:io' show Directory, File, Platform;
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:latlong2/latlong.dart';

import '../models/calle_edge.dart';
import '../models/esquina_node.dart';
import '../models/ruta_resultado.dart';

// Definición de firmas C y Dart para FFI (idénticas a native_engine/include/ffi_bridge.h)
typedef _MotorCrearC = ffi.Pointer<ffi.Void> Function();
typedef _MotorCrearDart = ffi.Pointer<ffi.Void> Function();

typedef _MotorDestruirC = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _MotorDestruirDart = void Function(ffi.Pointer<ffi.Void>);

typedef _MotorCargarArchivoC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef _MotorCargarArchivoDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);

typedef _MotorCargarGeojsonC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef _MotorCargarGeojsonDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);

typedef _MotorCargarBinarioC = ffi.Bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef _MotorCargarBinarioDart = bool Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);

typedef _MotorAgregarEsquinaC = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Pointer<Utf8>);
typedef _MotorAgregarEsquinaDart = void Function(
    ffi.Pointer<ffi.Void>, int, ffi.Pointer<Utf8>);

typedef _MotorAgregarCalleC = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Int32, ffi.Double, ffi.Pointer<Utf8>);
typedef _MotorAgregarCalleDart = void Function(
    ffi.Pointer<ffi.Void>, int, int, double, ffi.Pointer<Utf8>);

typedef _MotorAgregarCalleFlagsC = ffi.Void Function(
    ffi.Pointer<ffi.Void>,
    ffi.Int32,
    ffi.Int32,
    ffi.Double,
    ffi.Pointer<Utf8>,
    ffi.Int32);
typedef _MotorAgregarCalleFlagsDart = void Function(
    ffi.Pointer<ffi.Void>, int, int, double, ffi.Pointer<Utf8>, int);

typedef _MotorEliminarCalleC = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Int32);
typedef _MotorEliminarCalleDart = void Function(
    ffi.Pointer<ffi.Void>, int, int);

typedef _MotorFijarModoC = ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Int32);
typedef _MotorFijarModoDart = void Function(ffi.Pointer<ffi.Void>, int);

typedef _MotorBloquearCalleC = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Int32, ffi.Bool);
typedef _MotorBloquearCalleDart = void Function(
    ffi.Pointer<ffi.Void>, int, int, bool);

typedef _MotorBloquearEsquinaC = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Bool);
typedef _MotorBloquearEsquinaDart = void Function(
    ffi.Pointer<ffi.Void>, int, bool);

typedef _MotorBloquearJironC = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Bool);
typedef _MotorBloquearJironDart = void Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, bool);

typedef _MotorCalcularRecorridoC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Int32,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
);
typedef _MotorCalcularRecorridoDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Int32>,
  int,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Double>,
);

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
typedef _MotorCalcularRecorridoModoDart = int Function(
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

class _MockCalleInterna {
  final int destino;
  final double distancia;
  final String nombreJiron;
  final int flags; // bit0: contramano, bit1: solo peatonal

  const _MockCalleInterna({
    required this.destino,
    required this.distancia,
    required this.nombreJiron,
    this.flags = 0,
  });
}

/// Enlace de ruteo nativo C++ vía dart:ffi con fallback mock automático
class NativeRoutingBindings {
  static final NativeRoutingBindings instance = NativeRoutingBindings._();
  NativeRoutingBindings._() {
    _inicializarBiblioteca();
  }

  static const int flagCalleContramano = 1;
  static const int flagCalleSoloPeatonal = 2;
  static const int flagViaSentidoUnico = 1;
  static const int flagViaPeatonal = 2;

  bool _esMock = true;
  bool get esMock => _esMock;
  String get modoMotor => _esMock ? 'Motor Simulado (Mock)' : 'Motor C++ FFI Activo';

  ffi.DynamicLibrary? _dylib;
  ffi.Pointer<ffi.Void>? _motorPtr;

  // Funciones FFI obligatorias
  late _MotorCrearDart _motorCrear;
  late _MotorDestruirDart _motorDestruir;
  late _MotorCargarArchivoDart _motorCargarArchivo;
  late _MotorCargarGeojsonDart _motorCargarGeojson;
  late _MotorAgregarEsquinaDart _motorAgregarEsquina;
  late _MotorAgregarCalleDart _motorAgregarCalle;
  late _MotorBloquearCalleDart _motorBloquearCalle;
  late _MotorBloquearEsquinaDart _motorBloquearEsquina;
  late _MotorBloquearJironDart _motorBloquearJiron;
  late _MotorCalcularRecorridoDart _motorCalcularRecorrido;

  // Funciones FFI regionales opcionales (PRV1 + máscara de modo)
  _MotorCargarBinarioDart? _motorCargarBinario;
  _MotorAgregarCalleFlagsDart? _motorAgregarCalleFlags;
  _MotorEliminarCalleDart? _motorEliminarCalle;
  _MotorFijarModoDart? _motorFijarModo;
  _MotorCalcularRecorridoModoDart? _motorCalcularRecorridoModo;

  /// Busca un archivo priorizando rutas relativas ASCII (evita problemas de codificación ANSI/UTF-8 en C++)
  static String? resolverRutaArchivo(String rutaRelativa) {
    for (final rel in [rutaRelativa, '../$rutaRelativa', '../../$rutaRelativa']) {
      if (File(rel).existsSync()) {
        return rel;
      }
    }
    final bases = <Directory>[
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];
    for (final base in bases) {
      Directory dir = base;
      for (int nivel = 0; nivel < 7; nivel++) {
        final candidato = File('${dir.path}${Platform.pathSeparator}$rutaRelativa');
        if (candidato.existsSync()) {
          return candidato.absolute.path;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }

  // Estructuras de Grafo en memoria para fallback Mock en grafos sintéticos de test
  int _mascaraModo = 0;
  final Map<int, String> _mockEsquinas = {};
  final Map<int, List<_MockCalleInterna>> _mockAdyacencias = {};
  final Set<String> _mockAristasBaseEliminadas = {};
  final Set<int> _mockEsquinasBloqueadas = {};
  final Set<String> _mockCallesBloqueadas = {};
  final Set<String> _mockJironesBloqueados = {};

  String _claveArista(int a, int b) => a < b ? '$a-$b' : '$b-$a';

  void _inicializarBiblioteca() {
    try {
      final libraryNames = <String>[];
      if (Platform.isWindows) {
        final dllRelease = resolverRutaArchivo('native_engine/build/Release/enrutador_puno.dll');
        if (dllRelease != null) libraryNames.add(dllRelease);
        final dllReal = resolverRutaArchivo('native_engine/build/enrutador_puno.dll');
        if (dllReal != null) libraryNames.add(dllReal);
        libraryNames.addAll([
          'enrutador_puno.dll',
          'native_engine/build/Release/enrutador_puno.dll',
          'native_engine/build/enrutador_puno.dll',
          '../native_engine/build/Release/enrutador_puno.dll',
          '../native_engine/build/enrutador_puno.dll',
        ]);
      } else if (Platform.isLinux || Platform.isAndroid) {
        final soReal = resolverRutaArchivo('native_engine/build/libenrutador_puno.so');
        if (soReal != null) libraryNames.add(soReal);
        libraryNames.addAll([
          'libenrutador_puno.so',
          'native_engine/build/libenrutador_puno.so',
          '../native_engine/build/libenrutador_puno.so',
        ]);
      } else if (Platform.isMacOS) {
        libraryNames.addAll(['libenrutador_puno.dylib']);
      }

      for (final name in libraryNames) {
        try {
          _dylib = ffi.DynamicLibrary.open(name);
          if (_dylib != null) break;
        } catch (_) {}
      }

      if (_dylib != null) {
        _vincularSimbolos(_dylib!);
        _motorPtr = _motorCrear();
        _esMock = _motorPtr == null || _motorPtr == ffi.nullptr;
      } else {
        _esMock = true;
      }
    } catch (_) {
      _esMock = true;
    }
  }

  void _vincularSimbolos(ffi.DynamicLibrary lib) {
    _motorCrear = lib
        .lookup<ffi.NativeFunction<_MotorCrearC>>('motor_crear')
        .asFunction<_MotorCrearDart>();
    _motorDestruir = lib
        .lookup<ffi.NativeFunction<_MotorDestruirC>>('motor_destruir')
        .asFunction<_MotorDestruirDart>();
    _motorCargarArchivo = lib
        .lookup<ffi.NativeFunction<_MotorCargarArchivoC>>('motor_cargar_archivo')
        .asFunction<_MotorCargarArchivoDart>();
    _motorCargarGeojson = lib
        .lookup<ffi.NativeFunction<_MotorCargarGeojsonC>>('motor_cargar_geojson')
        .asFunction<_MotorCargarGeojsonDart>();
    _motorAgregarEsquina = lib
        .lookup<ffi.NativeFunction<_MotorAgregarEsquinaC>>('motor_agregar_esquina')
        .asFunction<_MotorAgregarEsquinaDart>();
    _motorAgregarCalle = lib
        .lookup<ffi.NativeFunction<_MotorAgregarCalleC>>('motor_agregar_calle')
        .asFunction<_MotorAgregarCalleDart>();
    _motorBloquearCalle = lib
        .lookup<ffi.NativeFunction<_MotorBloquearCalleC>>('motor_bloquear_calle')
        .asFunction<_MotorBloquearCalleDart>();
    _motorBloquearEsquina = lib
        .lookup<ffi.NativeFunction<_MotorBloquearEsquinaC>>('motor_bloquear_esquina')
        .asFunction<_MotorBloquearEsquinaDart>();
    _motorBloquearJiron = lib
        .lookup<ffi.NativeFunction<_MotorBloquearJironC>>('motor_bloquear_jiron')
        .asFunction<_MotorBloquearJironDart>();
    _motorCalcularRecorrido = lib
        .lookup<ffi.NativeFunction<_MotorCalcularRecorridoC>>('motor_calcular_recorrido')
        .asFunction<_MotorCalcularRecorridoDart>();

    try {
      _motorCargarBinario = lib
          .lookup<ffi.NativeFunction<_MotorCargarBinarioC>>('motor_cargar_binario')
          .asFunction<_MotorCargarBinarioDart>();
      _motorAgregarCalleFlags = lib
          .lookup<ffi.NativeFunction<_MotorAgregarCalleFlagsC>>('motor_agregar_calle_flags')
          .asFunction<_MotorAgregarCalleFlagsDart>();
      _motorEliminarCalle = lib
          .lookup<ffi.NativeFunction<_MotorEliminarCalleC>>('motor_eliminar_calle')
          .asFunction<_MotorEliminarCalleDart>();
      _motorFijarModo = lib
          .lookup<ffi.NativeFunction<_MotorFijarModoC>>('motor_fijar_modo')
          .asFunction<_MotorFijarModoDart>();
      _motorCalcularRecorridoModo = lib
          .lookup<ffi.NativeFunction<_MotorCalcularRecorridoModoC>>('motor_calcular_recorrido_modo')
          .asFunction<_MotorCalcularRecorridoModoDart>();
    } catch (_) {
      _motorCargarBinario = null;
      _motorAgregarCalleFlags = null;
      _motorEliminarCalle = null;
      _motorFijarModo = null;
      _motorCalcularRecorridoModo = null;
    }
  }

  void fijarMascaraModo(int mascara) {
    _mascaraModo = mascara;
    if (!_esMock && _motorPtr != null && _motorFijarModo != null) {
      _motorFijarModo!(_motorPtr!, mascara);
    }
  }

  bool cargarBinario(String rutaArchivo) {
    if (_esMock || _motorPtr == null || _motorCargarBinario == null) {
      return false;
    }
    final rutaResuelta = resolverRutaArchivo(rutaArchivo) ?? rutaArchivo;
    final rutaPtr = rutaResuelta.toNativeUtf8();
    try {
      return _motorCargarBinario!(_motorPtr!, rutaPtr);
    } finally {
      calloc.free(rutaPtr);
    }
  }

  bool cargarArchivo(String rutaArchivo) {
    if (_esMock || _motorPtr == null) {
      return false;
    }
    final rutaResuelta = resolverRutaArchivo(rutaArchivo) ?? rutaArchivo;
    final rutaPtr = rutaResuelta.toNativeUtf8();
    try {
      return _motorCargarArchivo(_motorPtr!, rutaPtr);
    } finally {
      calloc.free(rutaPtr);
    }
  }

  bool cargarGeojson(String rutaArchivo) {
    if (_esMock || _motorPtr == null) {
      return false;
    }
    final rutaResuelta = resolverRutaArchivo(rutaArchivo) ?? rutaArchivo;
    final rutaPtr = rutaResuelta.toNativeUtf8();
    try {
      return _motorCargarGeojson(_motorPtr!, rutaPtr);
    } finally {
      calloc.free(rutaPtr);
    }
  }

  void agregarEsquina(int id, String nombre) {
    _mockEsquinas[id] = nombre;
    if (!_esMock && _motorPtr != null) {
      final nombrePtr = nombre.toNativeUtf8();
      try {
        _motorAgregarEsquina(_motorPtr!, id, nombrePtr);
      } finally {
        calloc.free(nombrePtr);
      }
    }
  }

  void agregarCalle(int origen, int destino, double metros, String nombreJiron, {int flagsVia = 0}) {
    final flagIda = (flagsVia & flagViaPeatonal) != 0 ? flagCalleSoloPeatonal : 0;
    final flagVuelta =
        flagIda | ((flagsVia & flagViaSentidoUnico) != 0 ? flagCalleContramano : 0);

    _mockAristasBaseEliminadas.remove(_claveArista(origen, destino));
    _mockAdyacencias.putIfAbsent(origen, () => []).add(
          _MockCalleInterna(
            destino: destino,
            distancia: metros,
            nombreJiron: nombreJiron,
            flags: flagIda,
          ),
        );
    _mockAdyacencias.putIfAbsent(destino, () => []).add(
          _MockCalleInterna(
            destino: origen,
            distancia: metros,
            nombreJiron: nombreJiron,
            flags: flagVuelta,
          ),
        );

    if (!_esMock && _motorPtr != null) {
      final jironPtr = nombreJiron.toNativeUtf8();
      try {
        if (_motorAgregarCalleFlags != null && flagsVia != 0) {
          _motorAgregarCalleFlags!(_motorPtr!, origen, destino, metros, jironPtr, flagsVia);
        } else {
          _motorAgregarCalle(_motorPtr!, origen, destino, metros, jironPtr);
        }
      } finally {
        calloc.free(jironPtr);
      }
    }
  }

  void eliminarCalle(int a, int b) {
    _mockAristasBaseEliminadas.add(_claveArista(a, b));
    _mockAdyacencias[a]?.removeWhere((c) => c.destino == b);
    _mockAdyacencias[b]?.removeWhere((c) => c.destino == a);
    if (!_esMock && _motorPtr != null && _motorEliminarCalle != null) {
      _motorEliminarCalle!(_motorPtr!, a, b);
    }
  }

  void bloquearCalle(int a, int b, bool estado) {
    final clave = _claveArista(a, b);
    if (estado) {
      _mockCallesBloqueadas.add(clave);
    } else {
      _mockCallesBloqueadas.remove(clave);
    }

    if (!_esMock && _motorPtr != null) {
      _motorBloquearCalle(_motorPtr!, a, b, estado);
    }
  }

  void bloquearEsquina(int id, bool estado) {
    if (estado) {
      _mockEsquinasBloqueadas.add(id);
    } else {
      _mockEsquinasBloqueadas.remove(id);
    }

    if (!_esMock && _motorPtr != null) {
      _motorBloquearEsquina(_motorPtr!, id, estado);
    }
  }

  void bloquearJiron(String nombreJiron, bool estado) {
    if (estado) {
      _mockJironesBloqueados.add(nombreJiron);
    } else {
      _mockJironesBloqueados.remove(nombreJiron);
    }

    if (!_esMock && _motorPtr != null) {
      final jironPtr = nombreJiron.toNativeUtf8();
      try {
        _motorBloquearJiron(_motorPtr!, jironPtr, estado);
      } finally {
        calloc.free(jironPtr);
      }
    }
  }

  void reiniciarMotor() {
    _mockEsquinas.clear();
    _mockAdyacencias.clear();
    _mockAristasBaseEliminadas.clear();
    _mockEsquinasBloqueadas.clear();
    _mockCallesBloqueadas.clear();
    _mockJironesBloqueados.clear();
    if (!_esMock && _dylib != null) {
      if (_motorPtr != null) {
        _motorDestruir(_motorPtr!);
      }
      _motorPtr = _motorCrear();
      if (_motorPtr != null && _motorFijarModo != null) {
        _motorFijarModo!(_motorPtr!, _mascaraModo);
      }
    }
  }

  RutaResultado calcularRecorrido(
    int inicio,
    List<int> entregas,
    Map<int, EsquinaNode> mapaEsquinas, {
    Map<String, CalleEdge>? indiceCalles,
  }) {
    if (entregas.isEmpty) {
      return RutaResultado.vacio();
    }

    if (!_esMock && _motorPtr != null) {
      return _calcularRecorridoNativo(
        inicio,
        entregas,
        mapaEsquinas,
        indiceCalles: indiceCalles,
      );
    } else {
      return _calcularRecorridoMock(
        inicio,
        entregas,
        mapaEsquinas,
        indiceCalles: indiceCalles,
      );
    }
  }

  LatLng? _posicionDeNodo(int id, Map<int, EsquinaNode> mapaEsquinas) {
    final esq = mapaEsquinas[id];
    if (esq != null) return esq.posicion;
    return null;
  }

  CalleEdge? _resolverArista(int u, int v, Map<String, CalleEdge>? indiceCalles) {
    final clave = _claveArista(u, v);
    return indiceCalles?[clave];
  }

  List<LatLng> _construirGeometriaExacta(
    List<int> camino,
    Map<int, EsquinaNode> mapaEsquinas,
    Map<String, CalleEdge>? indiceCalles,
  ) {
    if (camino.isEmpty) return const [];
    if (indiceCalles == null || indiceCalles.isEmpty) {
      return camino
          .map((id) => _posicionDeNodo(id, mapaEsquinas))
          .whereType<LatLng>()
          .toList();
    }

    final puntos = <LatLng>[];
    for (int i = 0; i + 1 < camino.length; i++) {
      final u = camino[i];
      final v = camino[i + 1];
      final calle = _resolverArista(u, v, indiceCalles);
      if (calle != null && calle.geometria.length >= 2) {
        final trazo = (calle.origen == u)
            ? calle.geometria
            : calle.geometria.reversed.toList();
        if (puntos.isEmpty) {
          puntos.addAll(trazo);
        } else {
          puntos.addAll(trazo.skip(1));
        }
      } else {
        final pu = _posicionDeNodo(u, mapaEsquinas);
        final pv = _posicionDeNodo(v, mapaEsquinas);
        if (puntos.isEmpty && pu != null) puntos.add(pu);
        if (pv != null) puntos.add(pv);
      }
    }
    if (puntos.isEmpty) {
      final p0 = _posicionDeNodo(camino.first, mapaEsquinas);
      if (p0 != null) puntos.add(p0);
    }
    return puntos;
  }

  List<InstruccionVial> _construirInstrucciones(
    List<int> camino,
    Map<String, CalleEdge>? indiceCalles,
  ) {
    if (camino.length < 2 && indiceCalles == null) {
      return const [];
    }
    if (camino.length < 2) return const [];
    final instrucciones = <InstruccionVial>[];
    String? jironActual;
    double metrosAcum = 0.0;
    int cuadrasAcum = 0;
    int claseActual = 6;

    for (int i = 0; i + 1 < camino.length; i++) {
      final u = camino[i];
      final v = camino[i + 1];
      final calle = _resolverArista(u, v, indiceCalles);
      final rawNombre = calle?.nombreJiron.trim() ?? '';
      final nombre = (rawNombre.isEmpty ||
              rawNombre.toLowerCase() == 'vía local puno' ||
              rawNombre.toLowerCase() == 'via local puno')
          ? 'Vía local'
          : rawNombre;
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

  RutaResultado _calcularRecorridoNativo(
    int inicio,
    List<int> entregas,
    Map<int, EsquinaNode> mapaEsquinas, {
    Map<String, CalleEdge>? indiceCalles,
  }) {
    final sw = Stopwatch()..start();
    final numEntregas = entregas.length;
    final pEntregas = calloc<ffi.Int32>(numEntregas);
    for (int i = 0; i < numEntregas; i++) {
      pEntregas[i] = entregas[i];
    }

    const int maxCamino = 65536;
    final pOutCamino = calloc<ffi.Int32>(maxCamino);
    final pOutNumCamino = calloc<ffi.Int32>(1);

    final int maxInalc = numEntregas + 1;
    final pOutInalcanzables = calloc<ffi.Int32>(maxInalc);
    final pOutNumInalc = calloc<ffi.Int32>(1);

    final pOutDistancia = calloc<ffi.Double>(1);

    try {
      if (_motorCalcularRecorridoModo != null) {
        _motorCalcularRecorridoModo!(
          _motorPtr!,
          inicio,
          pEntregas,
          numEntregas,
          pOutCamino,
          maxCamino,
          pOutNumCamino,
          pOutInalcanzables,
          pOutNumInalc,
          pOutDistancia,
        );
      } else {
        _motorCalcularRecorrido(
          _motorPtr!,
          inicio,
          pEntregas,
          numEntregas,
          pOutCamino,
          pOutNumCamino,
          pOutInalcanzables,
          pOutNumInalc,
          pOutDistancia,
        );
      }
      sw.stop();

      final camino = <int>[];
      final totalCamino = pOutNumCamino.value.clamp(0, maxCamino);
      for (int i = 0; i < totalCamino; i++) {
        camino.add(pOutCamino[i]);
      }

      final inalcanzables = <int>[];
      final totalInalc = pOutNumInalc.value.clamp(0, maxInalc);
      for (int i = 0; i < totalInalc; i++) {
        inalcanzables.add(pOutInalcanzables[i]);
      }

      final distanciaTotal = pOutDistancia.value;

      final ordenEntregas = <int>[];
      final setEntregas = entregas.toSet();
      for (final nodo in camino) {
        if (setEntregas.contains(nodo) && !ordenEntregas.contains(nodo)) {
          ordenEntregas.add(nodo);
        }
      }

      final puntos = _construirGeometriaExacta(camino, mapaEsquinas, indiceCalles);
      final instrucciones = _construirInstrucciones(camino, indiceCalles);

      return RutaResultado(
        camino: camino,
        ordenEntregas: ordenEntregas,
        inalcanzables: inalcanzables,
        distanciaTotal: distanciaTotal,
        puntosPolilinea: puntos,
        instrucciones: instrucciones,
        tiempoCalculoMs: sw.elapsedMicroseconds / 1000.0,
      );
    } finally {
      calloc.free(pEntregas);
      calloc.free(pOutCamino);
      calloc.free(pOutNumCamino);
      calloc.free(pOutInalcanzables);
      calloc.free(pOutNumInalc);
      calloc.free(pOutDistancia);
    }
  }

  RutaResultado _calcularRecorridoMock(
    int inicio,
    List<int> entregas,
    Map<int, EsquinaNode> mapaEsquinas, {
    Map<String, CalleEdge>? indiceCalles,
  }) {
    final sw = Stopwatch()..start();
    final List<int> camino = [inicio];
    final List<int> ordenEntregas = [];
    final List<bool> visitado = List.filled(entregas.length, false);
    final List<int> inalcanzables = [];
    double distanciaTotal = 0.0;
    int actual = inicio;

    for (int paso = 0; paso < entregas.length; paso++) {
      final objetivos = <int>{};
      for (int j = 0; j < entregas.length; j++) {
        if (!visitado[j]) objetivos.add(entregas[j]);
      }

      final distancias = <int, double>{};
      final padres = <int, int>{};
      _dijkstraMock(actual, objetivos, distancias, padres);

      double minima = double.infinity;
      int siguiente = -1;

      for (int j = 0; j < entregas.length; j++) {
        if (visitado[j]) continue;
        final d = distancias[entregas[j]];
        if (d != null && d < minima) {
          minima = d;
          siguiente = j;
        }
      }

      if (siguiente == -1) break;

      visitado[siguiente] = true;
      final destino = entregas[siguiente];
      final tramo = _reconstruirCaminoMock(actual, destino, padres);
      if (tramo.isNotEmpty) {
        camino.addAll(tramo.skip(1));
      }
      ordenEntregas.add(destino);
      distanciaTotal += minima;
      actual = destino;
    }

    for (int j = 0; j < entregas.length; j++) {
      if (!visitado[j]) {
        inalcanzables.add(entregas[j]);
      }
    }
    sw.stop();

    final puntos = _construirGeometriaExacta(camino, mapaEsquinas, indiceCalles);
    final instrucciones = _construirInstrucciones(camino, indiceCalles);

    return RutaResultado(
      camino: camino,
      ordenEntregas: ordenEntregas,
      inalcanzables: inalcanzables,
      distanciaTotal: distanciaTotal,
      puntosPolilinea: puntos,
      instrucciones: instrucciones,
      tiempoCalculoMs: sw.elapsedMicroseconds / 1000.0,
    );
  }

  void _dijkstraMock(
    int inicio,
    Set<int> objetivos,
    Map<int, double> distancias,
    Map<int, int> padres,
  ) {
    if (_mockEsquinasBloqueadas.contains(inicio)) {
      return;
    }

    final pendientes = Set<int>.from(objetivos)..remove(inicio);
    distancias[inicio] = 0.0;
    final heap = _MinHeapPlano();
    heap.push(inicio, 0.0);

    while (!heap.isEmpty) {
      final minDist = heap.topPriority;
      final u = heap.popNode();

      if (minDist > (distancias[u] ?? double.infinity)) continue;
      if (pendientes.isNotEmpty && pendientes.remove(u) && pendientes.isEmpty) {
        break;
      }

      // Aristas dinámicas / GeoJSON sintético en tests
      final adyacentes = _mockAdyacencias[u];
      if (adyacentes == null) continue;

      for (int i = 0; i < adyacentes.length; i++) {
        final calle = adyacentes[i];
        if ((calle.flags & _mascaraModo) != 0) continue;
        final v = calle.destino;
        if (_mockEsquinasBloqueadas.contains(v)) continue;
        if (_mockJironesBloqueados.contains(calle.nombreJiron)) continue;
        if (_mockCallesBloqueadas.contains(_claveArista(u, v))) continue;

        final nueva = minDist + calle.distancia;
        final dActual = distancias[v] ?? double.infinity;
        if (nueva < dActual) {
          distancias[v] = nueva;
          padres[v] = u;
          heap.push(v, nueva);
        }
      }
    }
  }

  List<int> _reconstruirCaminoMock(
    int inicio,
    int destino,
    Map<int, int> padres,
  ) {
    final camino = <int>[destino];
    int v = destino;
    while (v != inicio) {
      final padre = padres[v];
      if (padre == null) return [];
      v = padre;
      camino.add(v);
    }
    return camino.reversed.toList();
  }

  void dispose() {
    if (!_esMock && _motorPtr != null) {
      _motorDestruir(_motorPtr!);
      _motorPtr = null;
    }
  }
}

/// Min-Heap binario sobre arreglos tipados (Float64List / Int32List) sin allocs por nodo.
class _MinHeapPlano {
  Int32List _nodos = Int32List(1024);
  Float64List _costos = Float64List(1024);
  int _size = 0;

  bool get isEmpty => _size == 0;
  double get topPriority => _costos[0];

  void push(int nodo, double costo) {
    if (_size == _nodos.length) {
      final newCap = _nodos.length * 2;
      final nNodos = Int32List(newCap)..setRange(0, _size, _nodos);
      final nCostos = Float64List(newCap)..setRange(0, _size, _costos);
      _nodos = nNodos;
      _costos = nCostos;
    }
    int i = _size++;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_costos[parent] <= costo) break;
      _nodos[i] = _nodos[parent];
      _costos[i] = _costos[parent];
      i = parent;
    }
    _nodos[i] = nodo;
    _costos[i] = costo;
  }

  int popNode() {
    final top = _nodos[0];
    _size--;
    if (_size > 0) {
      final lastNodo = _nodos[_size];
      final lastCosto = _costos[_size];
      int i = 0;
      final half = _size >> 1;
      while (i < half) {
        int child = (i << 1) + 1;
        final right = child + 1;
        if (right < _size && _costos[right] < _costos[child]) {
          child = right;
        }
        if (lastCosto <= _costos[child]) break;
        _nodos[i] = _nodos[child];
        _costos[i] = _costos[child];
        i = child;
      }
      _nodos[i] = lastNodo;
      _costos[i] = lastCosto;
    }
    return top;
  }
}
