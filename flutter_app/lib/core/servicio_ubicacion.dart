import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'branding/app_assets.dart';
import 'geo_utils.dart';

enum EstadoUbicacionGps {
  inactivo,
  buscando,
  centrado,
  siguiendo,
  siguiendoConBrujula,
  servicioDesactivado,
  permisoDenegado,
  permisoDenegadoPermanente,
  error,
}

class LecturaGps {
  final LatLng posicion;
  final double precisionMetros;
  final double? rumboGrados;

  const LecturaGps({
    required this.posicion,
    this.precisionMetros = 12.0,
    this.rumboGrados,
  });
}

class ResultadoSolicitudGps {
  final EstadoUbicacionGps estado;
  final LecturaGps? lectura;
  final String? mensaje;

  const ResultadoSolicitudGps({
    required this.estado,
    this.lectura,
    this.mensaje,
  });

  bool get exito => lectura != null;
}

/// Proveedor abstracto para permitir inyección de pruebas en `widget_test.dart`.
abstract class ProveedorGps {
  Future<ResultadoSolicitudGps> obtenerUbicacionActual();
  Stream<LecturaGps> flujoUbicacion();
  Future<bool> abrirAjustesUbicacion();
  Future<bool> abrirAjustesApp();
}

class _ProveedorGeolocatorReal implements ProveedorGps {
  const _ProveedorGeolocatorReal();

  @override
  Future<ResultadoSolicitudGps> obtenerUbicacionActual() async {
    try {
      final habilitado = await Geolocator.isLocationServiceEnabled();
      if (!habilitado) {
        return const ResultadoSolicitudGps(
          estado: EstadoUbicacionGps.servicioDesactivado,
          mensaje: 'El GPS del dispositivo está desactivado.',
        );
      }

      LocationPermission permiso = await Geolocator.checkPermission();
      if (permiso == LocationPermission.denied) {
        permiso = await Geolocator.requestPermission();
      }
      if (permiso == LocationPermission.denied) {
        return const ResultadoSolicitudGps(
          estado: EstadoUbicacionGps.permisoDenegado,
          mensaje: 'Permiso de ubicación denegado.',
        );
      }
      if (permiso == LocationPermission.deniedForever) {
        return const ResultadoSolicitudGps(
          estado: EstadoUbicacionGps.permisoDenegadoPermanente,
          mensaje: 'Permiso de ubicación bloqueado permanentemente en Ajustes.',
        );
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 10),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }

      if (pos == null) {
        return const ResultadoSolicitudGps(
          estado: EstadoUbicacionGps.error,
          mensaje: 'No se pudo obtener señal GPS. Intenta al aire libre.',
        );
      }

      return ResultadoSolicitudGps(
        estado: EstadoUbicacionGps.centrado,
        lectura: LecturaGps(
          posicion: LatLng(pos.latitude, pos.longitude),
          precisionMetros: pos.accuracy > 0 ? pos.accuracy : 15.0,
          rumboGrados: pos.heading >= 0 ? pos.heading : null,
        ),
      );
    } catch (e) {
      return ResultadoSolicitudGps(
        estado: EstadoUbicacionGps.error,
        mensaje: 'No fue posible consultar la ubicación GPS.',
      );
    }
  }

  @override
  Stream<LecturaGps> flujoUbicacion() {
    return Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).map(
      (pos) => LecturaGps(
        posicion: LatLng(pos.latitude, pos.longitude),
        precisionMetros: pos.accuracy > 0 ? pos.accuracy : 15.0,
        rumboGrados: pos.heading >= 0 ? pos.heading : null,
      ),
    );
  }

  @override
  Future<bool> abrirAjustesUbicacion() => Geolocator.openLocationSettings();

  @override
  Future<bool> abrirAjustesApp() => Geolocator.openAppSettings();
}

/// Servicio de ubicación GPS real (funciona offline con el chip GPS del celular).
class ServicioUbicacion {
  static ProveedorGps _proveedor = const _ProveedorGeolocatorReal();
  static List<List<List<LatLng>>>? _poligonoPuno;
  static Future<void>? _cargaPoligonoFuture;

  static void fijarProveedorPrueba(ProveedorGps? mock) {
    _proveedor = mock ?? const _ProveedorGeolocatorReal();
  }

  /// Carga en memoria el polígono real de la Región Puno (`PE-PUN`) para validación exacta.
  static Future<void> inicializarPoligonoPuno() {
    if (_poligonoPuno != null) return Future.value();
    return _cargaPoligonoFuture ??= () async {
      for (final prefijo in ['', '../']) {
        try {
          final raw = await rootBundle.loadString('$prefijo${AppBranding.punoPolygonAsset}');
          if (raw.isNotEmpty) {
            final parsed = extraerPoligonosGeoJson(raw);
            if (parsed.isNotEmpty) {
              _poligonoPuno = parsed;
              return;
            }
          }
        } catch (_) {}
      }
    }();
  }

  /// Solo para pruebas unitarias: inyecta polígono sin asset bundle.
  static void fijarPoligonoPunoPrueba(List<List<List<LatLng>>>? poligonos) {
    _poligonoPuno = poligonos;
  }

  /// Verifica si una coordenada cae dentro de la Región Puno (`PE-PUN`).
  static bool estaEnRegionPuno(LatLng pos) {
    if (!GeoBounds.punoRegion.contains(pos)) return false;
    final poly = _poligonoPuno;
    if (poly != null && poly.isNotEmpty) {
      return puntoEnPoligonos(pos, poly);
    }
    return true;
  }

  static Future<ResultadoSolicitudGps> obtenerUbicacionActual() =>
      _proveedor.obtenerUbicacionActual();

  static Stream<LecturaGps> flujoUbicacion() => _proveedor.flujoUbicacion();

  static Future<bool> abrirAjustesUbicacion() => _proveedor.abrirAjustesUbicacion();

  static Future<bool> abrirAjustesApp() => _proveedor.abrirAjustesApp();
}
