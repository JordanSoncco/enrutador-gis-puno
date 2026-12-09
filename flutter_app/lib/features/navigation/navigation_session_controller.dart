import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../core/geo_utils.dart';
import '../../models/modo_transporte.dart';
import '../../models/ruta_resultado.dart';
import 'voice_guidance_service.dart';

/// Controlador de sesión de navegación activa giro a giro (GPS real + simulación discreta).
class NavigationSessionController extends ChangeNotifier {
  static const double umbralAvancePasoMetros = 18.0;
  static const double umbralFueraDeRutaMetros = 35.0;

  final VoiceGuidanceService voz;
  final Future<void> Function(LatLng posicion)? onFueraDeRuta;

  bool _activa = false;
  bool _enSimulacion = false;
  bool _camaraCentrada = true;
  bool _recalculando = false;
  bool _llegado = false;

  ModoTransporte _modo = ModoTransporte.auto;
  List<LatLng> _polilinea = const [];
  List<InstruccionVial> _pasos = const [];
  List<double> _metrosFinPaso = const [];
  double _metrosTotalesRuta = 0.0;
  double _duracionTotalRuta = 0.0;

  int _indiceManiobraActual = 0;
  double _distanciaSiguienteGiroMetros = 0.0;
  double _distanciaRestanteMetros = 0.0;
  double _tiempoRestanteSegundos = 0.0;
  LatLng? _posicionActual;
  double _rumboActualGrados = 0.0;

  int _lecturasFueraRuta = 0;
  DateTime? _ultimoRecalculo;

  Timer? _simTimer;
  double _simDistanciaRecorrida = 0.0;

  NavigationSessionController({
    required this.voz,
    this.onFueraDeRuta,
  });

  bool get activa => _activa;
  bool get enSimulacion => _enSimulacion;
  bool get camaraCentrada => _camaraCentrada;
  bool get recalculando => _recalculando;
  bool get llegado => _llegado;
  ModoTransporte get modo => _modo;
  List<LatLng> get polilinea => _polilinea;
  List<InstruccionVial> get pasos => _pasos;
  int get indiceManiobraActual => _indiceManiobraActual;
  double get distanciaSiguienteGiroMetros => _distanciaSiguienteGiroMetros;
  double get distanciaRestanteMetros => _distanciaRestanteMetros;
  double get tiempoRestanteSegundos => _tiempoRestanteSegundos;
  LatLng? get posicionActual => _posicionActual;
  double get rumboActualGrados => _rumboActualGrados;

  DateTime get horaEstimadaLlegada =>
      DateTime.now().add(Duration(seconds: _tiempoRestanteSegundos.round()));

  InstruccionVial? get pasoActual =>
      (_indiceManiobraActual >= 0 && _indiceManiobraActual < _pasos.length)
          ? _pasos[_indiceManiobraActual]
          : null;

  InstruccionVial? get siguientePaso =>
      (_indiceManiobraActual + 1 < _pasos.length) ? _pasos[_indiceManiobraActual + 1] : null;

  void marcarCamaraCentrada(bool centrada) {
    if (_camaraCentrada == centrada) return;
    _camaraCentrada = centrada;
    notifyListeners();
  }

  /// Inicia una sesión de navegación activa sobre la ruta calculada.
  void iniciar({
    required RutaResultado ruta,
    required ModoTransporte modo,
    List<LatLng>? polilineaActiva,
    List<InstruccionVial>? instruccionesActivas,
    double? distanciaOverride,
    double? duracionOverrideSegs,
  }) {
    detenerSimulacion(notificar: false);
    _cargarGeometriaYPasos(
      ruta: ruta,
      modo: modo,
      polilineaActiva: polilineaActiva,
      instruccionesActivas: instruccionesActivas,
      distanciaOverride: distanciaOverride,
      duracionOverrideSegs: duracionOverrideSegs,
    );
    _activa = true;
    _camaraCentrada = true;
    _llegado = false;
    _recalculando = false;
    _lecturasFueraRuta = 0;
    _ultimoRecalculo = null;

    voz.reiniciar();
    unawaited(voz.inicializar());
    if (_pasos.isNotEmpty) {
      unawaited(voz.anunciarInicio(_pasos.first));
    }
    notifyListeners();
  }

  /// Refresca la polilínea y maniobras después de un recálculo automático sin reiniciar la sesión.
  void actualizarRutaRecalculada({
    required RutaResultado ruta,
    required ModoTransporte modo,
    List<LatLng>? polilineaActiva,
    List<InstruccionVial>? instruccionesActivas,
    double? distanciaOverride,
    double? duracionOverrideSegs,
  }) {
    if (!_activa) return;
    _cargarGeometriaYPasos(
      ruta: ruta,
      modo: modo,
      polilineaActiva: polilineaActiva,
      instruccionesActivas: instruccionesActivas,
      distanciaOverride: distanciaOverride,
      duracionOverrideSegs: duracionOverrideSegs,
    );
    _recalculando = false;
    _lecturasFueraRuta = 0;
    _llegado = false;
    notifyListeners();
  }

  void _cargarGeometriaYPasos({
    required RutaResultado ruta,
    required ModoTransporte modo,
    List<LatLng>? polilineaActiva,
    List<InstruccionVial>? instruccionesActivas,
    double? distanciaOverride,
    double? duracionOverrideSegs,
  }) {
    _modo = modo;
    _polilinea = List<LatLng>.from(polilineaActiva ?? ruta.puntosPolilinea);
    final rawSteps = instruccionesActivas ?? ruta.instrucciones;

    _metrosTotalesRuta = distanciaOverride ??
        (ruta.distanciaTotal > 0 ? ruta.distanciaTotal : longitudPolilineaMetros(_polilinea));
    _duracionTotalRuta = duracionOverrideSegs ??
        ruta.etasPorModoSegundos[modo.index] ??
        (ruta.duracionSegundos > 0
            ? ruta.duracionSegundos
            : (_metrosTotalesRuta / (modo.velocidadKmh * 1000.0 / 3600.0)));

    if (rawSteps.isNotEmpty) {
      _pasos = List<InstruccionVial>.from(rawSteps);
    } else if (_polilinea.length >= 2) {
      _pasos = [
        InstruccionVial(
          nombreJiron: 'Destino seleccionado',
          metros: _metrosTotalesRuta,
          cuadras: 1,
          tipo: TipoManiobra.llegar,
          puntoGiro: _polilinea.last,
          duracionSegundos: _duracionTotalRuta,
        ),
      ];
    } else {
      _pasos = const [];
    }

    _metrosFinPaso = _calcularUmbralesPorPaso(_polilinea, _pasos, _metrosTotalesRuta);
    _indiceManiobraActual = 0;
    _distanciaRestanteMetros = _metrosTotalesRuta;
    _tiempoRestanteSegundos = _duracionTotalRuta;
    _distanciaSiguienteGiroMetros = _metrosFinPaso.isNotEmpty
        ? _metrosFinPaso.first
        : (_pasos.isNotEmpty ? _pasos.first.metros : _metrosTotalesRuta);

    if (_polilinea.length >= 2) {
      _posicionActual = _polilinea.first;
      _rumboActualGrados = calcularRumboGrados(_polilinea[0], _polilinea[1]);
    } else if (_polilinea.isNotEmpty) {
      _posicionActual = _polilinea.first;
    }
  }

  static List<double> _calcularUmbralesPorPaso(
    List<LatLng> pts,
    List<InstruccionVial> pasos,
    double totalMetros,
  ) {
    if (pasos.isEmpty) return const [];
    final out = <double>[];
    double acum = 0.0;
    for (int i = 0; i < pasos.length; i++) {
      final p = pasos[i];
      if (p.puntoGiro != null && pts.length >= 2) {
        final proj = proyectarPuntoEnPolilinea(p.puntoGiro!, pts);
        if (proj != null && proj.metrosDesdeInicio > acum + 4.0) {
          acum = proj.metrosDesdeInicio;
          out.add(acum);
          continue;
        }
      }
      acum = (acum + p.metros).clamp(0.0, totalMetros > 0 ? totalMetros : acum + p.metros);
      out.add(acum);
    }
    if (totalMetros > 0 && out.isNotEmpty) {
      out[out.length - 1] = totalMetros;
    }
    return out;
  }

  /// Actualiza la posición GPS en vivo y evalúa avance de maniobra o desvío fuera de ruta.
  void actualizarPosicionGps(LatLng pos, {double? heading}) {
    if (!_activa || _polilinea.length < 2) return;
    final proj = proyectarPuntoEnPolilinea(pos, _polilinea);
    if (proj == null) return;

    final tramo = proj.indiceTramo;
    final rumboTramo = calcularRumboGrados(_polilinea[tramo], _polilinea[tramo + 1]);
    _rumboActualGrados = (heading != null && heading.isFinite && heading >= 0) ? heading : rumboTramo;
    _posicionActual = proj.distanciaMetros <= 25.0 ? proj.punto : pos;

    final totalRef = proj.metrosTotales > 0 ? proj.metrosTotales : _metrosTotalesRuta;
    _distanciaRestanteMetros = (totalRef - proj.metrosDesdeInicio).clamp(0.0, totalRef);
    final ratio = totalRef > 1.0 ? (_distanciaRestanteMetros / totalRef).clamp(0.0, 1.0) : 0.0;
    _tiempoRestanteSegundos = _duracionTotalRuta * ratio;

    // Detección de desvío fuera de ruta (> 35 m) en GPS real (no durante simulación).
    if (!_enSimulacion && proj.distanciaMetros > umbralFueraDeRutaMetros) {
      _lecturasFueraRuta++;
      final ahora = DateTime.now();
      final cooldownOk = _ultimoRecalculo == null ||
          ahora.difference(_ultimoRecalculo!) >= const Duration(seconds: 6);
      if (!_recalculando &&
          cooldownOk &&
          (_lecturasFueraRuta >= 2 || proj.distanciaMetros > 45.0)) {
        _recalculando = true;
        _ultimoRecalculo = ahora;
        unawaited(voz.anunciarRecalculo());
        final cb = onFueraDeRuta;
        if (cb != null) {
          unawaited(cb(pos).whenComplete(() {
            if (_activa) _recalculando = false;
          }));
        } else {
          _recalculando = false;
        }
      }
    } else if (proj.distanciaMetros <= 25.0) {
      _lecturasFueraRuta = 0;
    }

    // Avanzar al siguiente paso conforme nos acercamos al punto de giro (< 18 m).
    while (_indiceManiobraActual + 1 < _pasos.length &&
        _indiceManiobraActual < _metrosFinPaso.length &&
        proj.metrosDesdeInicio >= (_metrosFinPaso[_indiceManiobraActual] - umbralAvancePasoMetros)) {
      _indiceManiobraActual++;
    }

    final finPasoActual = (_indiceManiobraActual < _metrosFinPaso.length)
        ? _metrosFinPaso[_indiceManiobraActual]
        : totalRef;
    _distanciaSiguienteGiroMetros =
        (finPasoActual - proj.metrosDesdeInicio).clamp(0.0, _distanciaRestanteMetros);

    if (_distanciaRestanteMetros < umbralAvancePasoMetros &&
        proj.distanciaMetros <= umbralFueraDeRutaMetros) {
      _llegado = true;
      _distanciaSiguienteGiroMetros = 0.0;
      _tiempoRestanteSegundos = 0.0;
      detenerSimulacion(notificar: false);
      unawaited(voz.anunciarLlegada());
    } else if (_pasos.isNotEmpty) {
      final idxEvaluar = (_indiceManiobraActual + 1 < _pasos.length &&
              _distanciaSiguienteGiroMetros <= 120.0)
          ? _indiceManiobraActual + 1
          : _indiceManiobraActual;
      unawaited(voz.evaluarYAnunciar(
        indicePaso: idxEvaluar,
        paso: _pasos[idxEvaluar],
        distanciaMetros: _distanciaSiguienteGiroMetros,
      ));
    }

    notifyListeners();
  }

  /// Activa una simulación continua sobre la polilínea (para pruebas en interiores o exposición).
  void iniciarSimulacion({Duration tick = const Duration(milliseconds: 250)}) {
    if (!_activa || _polilinea.length < 2) return;
    _simTimer?.cancel();
    _enSimulacion = true;
    _llegado = false;
    _simDistanciaRecorrida = 0.0;
    final total = longitudPolilineaMetros(_polilinea);
    final velMps = (_modo.velocidadKmh * 1000.0 / 3600.0) * 2.5;
    final pasoMetros = math.max(8.0, velMps * (tick.inMilliseconds / 1000.0));

    _simTimer = Timer.periodic(tick, (_) {
      if (!_activa || !_enSimulacion) return;
      _simDistanciaRecorrida = (_simDistanciaRecorrida + pasoMetros).clamp(0.0, total);
      final pt = _interpolarEnPolilinea(_polilinea, _simDistanciaRecorrida);
      actualizarPosicionGps(pt.punto, heading: pt.rumbo);
      if (_simDistanciaRecorrida >= total - 1.0) {
        detenerSimulacion();
      }
    });
    notifyListeners();
  }

  void detenerSimulacion({bool notificar = true}) {
    _simTimer?.cancel();
    _simTimer = null;
    if (_enSimulacion) {
      _enSimulacion = false;
      if (notificar) notifyListeners();
    }
  }

  void detener() {
    detenerSimulacion(notificar: false);
    _activa = false;
    _recalculando = false;
    _llegado = false;
    unawaited(voz.detener());
    notifyListeners();
  }

  @override
  void dispose() {
    _simTimer?.cancel();
    unawaited(voz.detener());
    super.dispose();
  }

  static ({LatLng punto, double rumbo}) _interpolarEnPolilinea(
    List<LatLng> pts,
    double targetMetros,
  ) {
    if (pts.length < 2) return (punto: pts.first, rumbo: 0.0);
    double acum = 0.0;
    for (int i = 0; i + 1 < pts.length; i++) {
      final d = distanciaHaversine(pts[i], pts[i + 1]);
      if (d <= 0.01) continue;
      if (acum + d >= targetMetros) {
        final t = ((targetMetros - acum) / d).clamp(0.0, 1.0);
        final lat = pts[i].latitude + (pts[i + 1].latitude - pts[i].latitude) * t;
        final lon = pts[i].longitude + (pts[i + 1].longitude - pts[i].longitude) * t;
        return (punto: LatLng(lat, lon), rumbo: calcularRumboGrados(pts[i], pts[i + 1]));
      }
      acum += d;
    }
    return (
      punto: pts.last,
      rumbo: calcularRumboGrados(pts[pts.length - 2], pts.last),
    );
  }

  static double calcularRumboGrados(LatLng a, LatLng b) {
    final lat1 = a.latitude * math.pi / 180.0;
    final lat2 = b.latitude * math.pi / 180.0;
    final dLon = (b.longitude - a.longitude) * math.pi / 180.0;
    final y = math.sin(dLon) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
    final deg = math.atan2(y, x) * 180.0 / math.pi;
    return (deg + 360.0) % 360.0;
  }
}
