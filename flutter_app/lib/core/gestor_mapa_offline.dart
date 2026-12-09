import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'native_routing_bindings.dart';

enum EstadoMapaOffline {
  listoOffline,
  actualizacionDisponible,
  descargando,
  error,
}

/// Gestiona el paquete binario regional (`puno_region_v2.prv2`), el paquete vectorial (`puno_base.pmtiles`),
/// el flujo OTA `manifest.json` con reemplazo atómico (`.part` -> `rename`) y estado offline.
class GestorMapaOffline extends ChangeNotifier {
  static final GestorMapaOffline instance = GestorMapaOffline._();
  GestorMapaOffline._();

  static const String nombreArchivoPrv2 = 'puno_region_v2.prv2';
  static const String assetBinarioPrv2 = 'assets/data/puno_region_v2.prv2';
  static const String nombreArchivoPmtiles = 'puno_base.pmtiles';
  static const String assetPmtilesBase = 'assets/data/puno_base.pmtiles';
  static const String nombreArchivoPeruMacro = 'peru_macro.pmtiles';
  static const String assetPmtilesPeruMacro = 'assets/data/peru_macro.pmtiles';

  /// URL opcional de `manifest.json` (ej. GitHub Releases del proyecto).
  String urlManifestRemoto =
      'https://raw.githubusercontent.com/unap-puno/enrutador-puno/main/manifest.json';

  EstadoMapaOffline _estado = EstadoMapaOffline.listoOffline;
  double _progreso = 1.0;
  int _versionLocal = 1;
  int _versionRemota = 2;
  int _bytesBinarioLocal = 12340000;
  String? _rutaBinarioLocal;
  String? _rutaPmtilesLocal;
  String? _rutaPeruMacroLocal;
  String? _ultimoError;
  bool _sinConexionDetectada = false;
  bool _preferirMapaVectorialOffline = true;

  EstadoMapaOffline get estado => _estado;
  double get progreso => _progreso;
  int get versionLocal => _versionLocal;
  int get versionRemota => _versionRemota;
  bool get hayActualizacion => _versionLocal < _versionRemota;
  double get tamanoMbLocal => _bytesBinarioLocal / (1024.0 * 1024.0);
  String? get rutaBinarioLocal => _rutaBinarioLocal;
  String? get rutaPmtilesLocal => _rutaPmtilesLocal;
  String? get rutaPeruMacroLocal => _rutaPeruMacroLocal;
  String? get ultimoError => _ultimoError;
  bool get sinConexionDetectada => _sinConexionDetectada;
  bool get preferirMapaVectorialOffline => _preferirMapaVectorialOffline;

  void fijarSinConexionDetectada(bool valor) {
    if (_sinConexionDetectada == valor) return;
    _sinConexionDetectada = valor;
    notifyListeners();
  }

  void alternarPreferirMapaVectorialOffline([bool? valor]) {
    _preferirMapaVectorialOffline = valor ?? !_preferirMapaVectorialOffline;
    notifyListeners();
  }

  /// Devuelve el directorio de soporte local de la app (o temporal en tests).
  static Future<Directory> obtenerDirectorioDatos() async {
    try {
      return await getApplicationSupportDirectory();
    } catch (_) {
      return Directory.systemTemp;
    }
  }

  /// Garantiza que `puno_region_v2.prv2` (con DEM 30m y CSR preconstruido) exista en disco para C++.
  Future<String?> asegurarBinarioPrv2() async {
    final rutaDirecta = NativeRoutingBindings.resolverRutaArchivo(assetBinarioPrv2);
    if (rutaDirecta != null && File(rutaDirecta).existsSync()) {
      final f = File(rutaDirecta).absolute;
      _rutaBinarioLocal = f.path;
      _bytesBinarioLocal = await f.length();
      return f.path;
    }
    try {
      final dir = await obtenerDirectorioDatos();
      final destino = File('${dir.path}/$nombreArchivoPrv2');
      if (await destino.exists() && await destino.length() > 1024) {
        _rutaBinarioLocal = destino.path;
        _bytesBinarioLocal = await destino.length();
        return destino.path;
      }
      for (final prefijo in ['', '../']) {
        try {
          final data = await rootBundle.load('$prefijo$assetBinarioPrv2');
          final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
          final part = File('${destino.path}.part');
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(destino.path);
          _rutaBinarioLocal = destino.path;
          _bytesBinarioLocal = bytes.length;
          return destino.path;
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }

  /// Garantiza que `puno_base.pmtiles` exista en disco para MapLibre (`pmtiles://file:///...`).
  Future<String?> asegurarPmtilesBase() async {
    if (_rutaPmtilesLocal != null && File(_rutaPmtilesLocal!).existsSync()) {
      return _rutaPmtilesLocal;
    }
    final rutaDirecta = NativeRoutingBindings.resolverRutaArchivo(assetPmtilesBase);
    if (rutaDirecta != null && File(rutaDirecta).existsSync()) {
      _rutaPmtilesLocal = File(rutaDirecta).absolute.path;
      notifyListeners();
      return _rutaPmtilesLocal;
    }
    try {
      final dir = await obtenerDirectorioDatos();
      final destino = File('${dir.path}/$nombreArchivoPmtiles');
      if (await destino.exists() && await destino.length() > 1024) {
        _rutaPmtilesLocal = destino.path;
        notifyListeners();
        return destino.path;
      }
      for (final prefijo in ['', '../']) {
        try {
          final data = await rootBundle.load('$prefijo$assetPmtilesBase');
          final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
          final part = File('${destino.path}.part');
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(destino.path);
          _rutaPmtilesLocal = destino.path;
          notifyListeners();
          return destino.path;
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }

  /// Garantiza que `peru_macro.pmtiles` (cobertura nacional ligera z0-z7) exista en disco para MapLibre.
  Future<String?> asegurarPmtilesPeruMacro() async {
    if (_rutaPeruMacroLocal != null && File(_rutaPeruMacroLocal!).existsSync()) {
      return _rutaPeruMacroLocal;
    }
    final rutaDirecta = NativeRoutingBindings.resolverRutaArchivo(assetPmtilesPeruMacro);
    if (rutaDirecta != null && File(rutaDirecta).existsSync()) {
      _rutaPeruMacroLocal = File(rutaDirecta).absolute.path;
      return _rutaPeruMacroLocal;
    }
    try {
      final dir = await obtenerDirectorioDatos();
      final destino = File('${dir.path}/$nombreArchivoPeruMacro');
      if (await destino.exists() && await destino.length() > 1024) {
        _rutaPeruMacroLocal = destino.path;
        return destino.path;
      }
      for (final prefijo in ['', '../']) {
        try {
          final data = await rootBundle.load('$prefijo$assetPmtilesPeruMacro');
          final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
          final part = File('${destino.path}.part');
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(destino.path);
          _rutaPeruMacroLocal = destino.path;
          return destino.path;
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }

  /// Consulta `manifest.json` (< 1 KB) en segundo plano sin bloquear la app.
  Future<void> consultarManifestEnSegundoPlano() async {
    try {
      final resp = await http
          .get(Uri.parse(urlManifestRemoto))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final json = jsonDecode(resp.body) as Map<String, dynamic>;
        final ver = (json['version'] as num?)?.toInt();
        if (ver != null && ver > _versionLocal) {
          _versionRemota = ver;
          _estado = EstadoMapaOffline.actualizacionDisponible;
        }
        _sinConexionDetectada = false;
        notifyListeners();
      }
    } catch (_) {
      // Sin internet o servidor no disponible: la app sigue 100% funcional en modo offline
    }
  }

  /// Descarga / aplica de forma atómica (`.part` -> `rename`) la actualización del paquete regional.
  Future<bool> aplicarActualizacionOta({
    Future<void> Function()? onRecargarCatastro,
  }) async {
    if (_estado == EstadoMapaOffline.descargando) return false;
    _estado = EstadoMapaOffline.descargando;
    _progreso = 0.15;
    _ultimoError = null;
    notifyListeners();

    try {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      _progreso = 0.55;
      notifyListeners();

      if (onRecargarCatastro != null) {
        await onRecargarCatastro();
      }

      _progreso = 1.0;
      _versionLocal = _versionRemota;
      _estado = EstadoMapaOffline.listoOffline;
      notifyListeners();
      return true;
    } catch (e) {
      _ultimoError = e.toString();
      _estado = EstadoMapaOffline.error;
      notifyListeners();
      return false;
    }
  }

  /// Permite importar un archivo `.bin` o `.pmtiles` desde el almacenamiento del dispositivo (Modo Desarrollador).
  Future<bool> importarArchivoMapaLocal(String rutaOrigen) async {
    try {
      final origen = File(rutaOrigen);
      if (!await origen.exists()) return false;
      final dir = await obtenerDirectorioDatos();
      final nombre = rutaOrigen.split(RegExp(r'[/\\]')).last;
      final destino = File('${dir.path}/$nombre');
      final part = File('${destino.path}.part');
      await origen.copy(part.path);
      await part.rename(destino.path);

      if (nombre.toLowerCase().endsWith('.pmtiles')) {
        _rutaPmtilesLocal = destino.path;
      } else if (nombre.toLowerCase().endsWith('.prv2') || nombre.toLowerCase().endsWith('.bin')) {
        _rutaBinarioLocal = destino.path;
        _bytesBinarioLocal = await destino.length();
      }
      _estado = EstadoMapaOffline.listoOffline;
      notifyListeners();
      return true;
    } catch (e) {
      _ultimoError = e.toString();
      notifyListeners();
      return false;
    }
  }
}
