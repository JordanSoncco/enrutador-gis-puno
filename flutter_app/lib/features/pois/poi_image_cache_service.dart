import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/geo_utils.dart';
import '../../core/texto_utils.dart';
import 'poi_model.dart';

class _LugarEmblematicoPuno {
  final String patronNombre;
  final PoiCategoria? categoria;
  final double lat;
  final double lon;
  final double radioMetros;
  final String? wikipedia;
  final String? wikidata;

  const _LugarEmblematicoPuno({
    required this.patronNombre,
    this.categoria,
    required this.lat,
    required this.lon,
    this.radioMetros = 650.0,
    this.wikipedia,
    this.wikidata,
  });
}

/// Servicio bajo demanda (solo con internet) para obtener y cachear miniaturas reales
/// de lugares conocidos de Puno desde Wikimedia Commons / Wikipedia / Wikidata.
///
/// No realiza búsquedas de texto libre para negocios sin metadatos; para esos lugares
/// devuelve `null` de inmediato y muestra una tarjeta compacta sin cajas vacías.
class PoiImageCacheService {
  static const int maxCacheBytes = 15 * 1024 * 1024;
  static const Duration _timeoutRed = Duration(milliseconds: 2500);
  static const Map<String, String> _headers = {
    'User-Agent': 'EnrutadorPunoApp/1.0 (https://github.com/JordanSoncco/enrutador-gis-puno)',
  };

  static const List<_LugarEmblematicoPuno> _catalogoEmblematicos = [
    // --- Provincia de Puno ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -15.8406,
      lon: -70.0279,
      wikipedia: 'es:Plaza de Armas de Puno',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza mayor',
      categoria: PoiCategoria.plaza,
      lat: -15.8406,
      lon: -70.0279,
      wikipedia: 'es:Plaza de Armas de Puno',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'catedral',
      categoria: PoiCategoria.turismo,
      lat: -15.8409,
      lon: -70.0290,
      wikipedia: 'es:Catedral basílica de San Carlos Borromeo (Puno)',
      wikidata: 'Q2942317',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'universidad nacional del altiplano',
      categoria: PoiCategoria.universidad,
      lat: -15.8258,
      lon: -70.0161,
      radioMetros: 1200.0,
      wikipedia: 'es:Universidad Nacional del Altiplano de Puno',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'parque pino',
      categoria: PoiCategoria.plaza,
      lat: -15.8378,
      lon: -70.0280,
      wikipedia: 'es:Parque Pino',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'arco deustua',
      categoria: PoiCategoria.turismo,
      lat: -15.8346,
      lon: -70.0290,
      wikipedia: 'es:Arco Deustua',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'huajsapata',
      categoria: PoiCategoria.plaza,
      lat: -15.8415,
      lon: -70.0323,
      wikipedia: 'es:Cerro Huajsapata',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'san juan',
      lat: -15.8375,
      lon: -70.0282,
      radioMetros: 450.0,
      wikipedia: 'es:Iglesia de San Juan Bautista (Puno)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'yavari',
      lat: -15.8295,
      lon: -70.0132,
      radioMetros: 900.0,
      wikipedia: 'es:Yavarí (cañonero)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'uros',
      lat: -15.8200,
      lon: -69.9700,
      radioMetros: 3500.0,
      wikipedia: 'es:Islas flotantes de los uros',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'esteves',
      lat: -15.8220,
      lon: -70.0020,
      radioMetros: 1200.0,
      wikipedia: 'es:Lago Titicaca',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'sillustani',
      categoria: PoiCategoria.turismo,
      lat: -15.7217,
      lon: -70.1573,
      radioMetros: 1800.0,
      wikipedia: 'es:Sillustani',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'carlos dreyer',
      lat: -15.8405,
      lon: -70.0285,
      wikipedia: 'es:Museo Carlos Dreyer',
    ),
    // Chucuito (distrito, prov. Puno), Taquile, Amantaní, Capachica / Llachón
    _LugarEmblematicoPuno(
      patronNombre: 'inca uyu',
      lat: -15.8922,
      lon: -69.8886,
      radioMetros: 1200.0,
      wikipedia: 'es:Inca Uyo',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'asuncion',
      categoria: PoiCategoria.turismo,
      lat: -15.8949,
      lon: -69.8905,
      radioMetros: 900.0,
      wikipedia: 'es:Distrito de Chucuito',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza principal',
      categoria: PoiCategoria.plaza,
      lat: -15.8944,
      lon: -69.8899,
      radioMetros: 900.0,
      wikipedia: 'es:Chucuito',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'chucuito',
      lat: -15.8945,
      lon: -69.8898,
      radioMetros: 1500.0,
      wikipedia: 'es:Chucuito',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'taquile',
      lat: -15.7798,
      lon: -69.6813,
      radioMetros: 3000.0,
      wikipedia: 'es:Taquile',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'amantani',
      lat: -15.6650,
      lon: -69.7175,
      radioMetros: 3500.0,
      wikipedia: 'es:Isla de Amantaní',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'pachamama',
      categoria: PoiCategoria.turismo,
      lat: -15.6727,
      lon: -69.7169,
      radioMetros: 2500.0,
      wikipedia: 'es:Isla de Amantaní',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'capachica',
      lat: -15.6417,
      lon: -69.8306,
      radioMetros: 4000.0,
      wikipedia: 'es:Distrito de Capachica',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'llachon',
      lat: -15.6540,
      lon: -69.7800,
      radioMetros: 3500.0,
      wikipedia: 'es:Llachón',
    ),

    // --- Provincia de San Román (Juliaca) ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -15.4932,
      lon: -70.1356,
      radioMetros: 1200.0,
      wikipedia: 'es:Juliaca',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'huaynarroque',
      lat: -15.5004,
      lon: -70.1391,
      radioMetros: 1500.0,
      wikipedia: 'es:Cerro Huaynarroque',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'cristo blanco',
      categoria: PoiCategoria.turismo,
      lat: -15.5018,
      lon: -70.1394,
      radioMetros: 1200.0,
      wikipedia: 'es:Cerro Huaynarroque',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'santa catalina',
      categoria: PoiCategoria.turismo,
      lat: -15.4934,
      lon: -70.1346,
      radioMetros: 1200.0,
      wikipedia: 'es:Iglesia de Santa Catalina (Juliaca)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'convento franciscano',
      categoria: PoiCategoria.turismo,
      lat: -15.4923,
      lon: -70.1364,
      radioMetros: 1200.0,
      wikipedia: 'es:Convento Franciscano de Santa Bárbara',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'nestor caceres',
      lat: -15.5000,
      lon: -70.1300,
      radioMetros: 15000.0,
      wikipedia: 'es:Universidad Andina Néstor Cáceres Velásquez',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'manco capac',
      categoria: PoiCategoria.transporte,
      lat: -15.4671,
      lon: -70.1582,
      radioMetros: 3000.0,
      wikipedia: 'es:Aeropuerto Internacional Inca Manco Cápac',
    ),

    // --- Provincia de Azángaro ---
    _LugarEmblematicoPuno(
      patronNombre: 'asuncion',
      categoria: PoiCategoria.turismo,
      lat: -14.9091,
      lon: -70.1949,
      radioMetros: 1200.0,
      wikipedia: 'es:Iglesia de Nuestra Señora de la Asunción (Azángaro)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -14.9096,
      lon: -70.1956,
      radioMetros: 1000.0,
      wikipedia: 'es:Azángaro',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'vilcapaza',
      categoria: PoiCategoria.turismo,
      lat: -14.9095,
      lon: -70.1954,
      radioMetros: 1200.0,
      wikipedia: 'es:Pedro Vilca Apaza',
    ),

    // --- Provincia de Melgar (Ayaviri) ---
    _LugarEmblematicoPuno(
      patronNombre: 'tinajani',
      lat: -15.0202,
      lon: -70.5812,
      radioMetros: 4000.0,
      wikipedia: 'es:Cañón de Tinajani',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'catedral',
      categoria: PoiCategoria.turismo,
      lat: -14.8809,
      lon: -70.5898,
      radioMetros: 1200.0,
      wikipedia: 'es:Catedral de San Francisco de Asís (Ayaviri)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'san francisco',
      categoria: PoiCategoria.turismo,
      lat: -14.8809,
      lon: -70.5898,
      radioMetros: 1200.0,
      wikipedia: 'es:Catedral de San Francisco de Asís (Ayaviri)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -14.8819,
      lon: -70.5900,
      radioMetros: 1000.0,
      wikipedia: 'es:Ayaviri',
    ),

    // --- Provincia de Lampa y Pukara ---
    _LugarEmblematicoPuno(
      patronNombre: 'santiago',
      categoria: PoiCategoria.turismo,
      lat: -15.3650,
      lon: -70.3668,
      radioMetros: 1200.0,
      wikipedia: 'es:Iglesia de Santiago Apóstol (Lampa)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'piedad',
      categoria: PoiCategoria.turismo,
      lat: -15.3651,
      lon: -70.3670,
      radioMetros: 900.0,
      wikipedia: 'es:Iglesia de Santiago Apóstol (Lampa)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'catacumbas',
      categoria: PoiCategoria.turismo,
      lat: -15.3651,
      lon: -70.3666,
      radioMetros: 900.0,
      wikipedia: 'es:Iglesia de Santiago Apóstol (Lampa)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'puente',
      lat: -15.3620,
      lon: -70.3665,
      radioMetros: 1500.0,
      wikipedia: 'es:Lampa (Perú)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza',
      categoria: PoiCategoria.plaza,
      lat: -15.3638,
      lon: -70.3665,
      radioMetros: 1000.0,
      wikipedia: 'es:Lampa (Perú)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'museo',
      categoria: PoiCategoria.turismo,
      lat: -15.0425,
      lon: -70.3686,
      radioMetros: 1500.0,
      wikipedia: 'es:Museo Lítico de Pukara',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'pukara',
      categoria: PoiCategoria.turismo,
      lat: -15.0440,
      lon: -70.3710,
      radioMetros: 3000.0,
      wikipedia: 'es:Cultura pucará',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'pucara',
      categoria: PoiCategoria.turismo,
      lat: -15.0420,
      lon: -70.3680,
      radioMetros: 3000.0,
      wikipedia: 'es:Museo Lítico de Pukara',
    ),

    // --- Provincia de Chucuito (Juli y Pomata) ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -16.2133,
      lon: -69.4592,
      radioMetros: 1000.0,
      wikipedia: 'es:Juli',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'san pedro',
      categoria: PoiCategoria.turismo,
      lat: -16.2127,
      lon: -69.4605,
      radioMetros: 900.0,
      wikipedia: 'es:Iglesia de San Pedro Mártir (Juli)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'san juan',
      categoria: PoiCategoria.turismo,
      lat: -16.2107,
      lon: -69.4587,
      radioMetros: 900.0,
      wikipedia: 'es:Iglesia de San Juan de Letrán (Juli)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'asuncion',
      categoria: PoiCategoria.turismo,
      lat: -16.2151,
      lon: -69.4573,
      radioMetros: 900.0,
      wikipedia: 'es:Iglesia de Nuestra Señora de la Asunción (Juli)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'santa cruz',
      categoria: PoiCategoria.turismo,
      lat: -16.2103,
      lon: -69.4614,
      radioMetros: 900.0,
      wikipedia: 'es:Iglesia de la Santa Cruz de Jerusalén (Juli)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'santiago',
      categoria: PoiCategoria.turismo,
      lat: -16.2721,
      lon: -69.2921,
      radioMetros: 1500.0,
      wikipedia: 'es:Iglesia de Santiago Apóstol (Pomata)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'pomata',
      lat: -16.2650,
      lon: -69.2970,
      radioMetros: 3000.0,
      wikipedia: 'es:Pomata',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'aramu muru',
      lat: -16.1700,
      lon: -69.4700,
      radioMetros: 3500.0,
      wikipedia: 'es:Portal de Aramu Muru',
    ),

    // --- Provincia de El Collao (Ilave) ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -16.0868,
      lon: -69.6386,
      radioMetros: 1200.0,
      wikipedia: 'es:Ilave',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'santa barbara',
      categoria: PoiCategoria.plaza,
      lat: -16.0870,
      lon: -69.6364,
      radioMetros: 1200.0,
      wikipedia: 'es:Ilave',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'ilave',
      lat: -16.0868,
      lon: -69.6386,
      radioMetros: 2000.0,
      wikipedia: 'es:Ilave',
    ),

    // --- Provincia de Yunguyo ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -16.2443,
      lon: -69.0927,
      radioMetros: 1200.0,
      wikipedia: 'es:Yunguyo',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'asuncion',
      categoria: PoiCategoria.turismo,
      lat: -16.2434,
      lon: -69.0922,
      radioMetros: 1000.0,
      wikipedia: 'es:Yunguyo',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'kasani',
      lat: -16.2255,
      lon: -69.0957,
      radioMetros: 1800.0,
      wikipedia: 'es:Yunguyo',
    ),

    // --- Provincia de Carabaya (Macusani) ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -14.0685,
      lon: -70.4313,
      radioMetros: 1500.0,
      wikipedia: 'es:Macusani',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'san juan',
      categoria: PoiCategoria.turismo,
      lat: -14.0683,
      lon: -70.4311,
      radioMetros: 1200.0,
      wikipedia: 'es:Macusani',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'macusani',
      lat: -14.0685,
      lon: -70.4313,
      radioMetros: 3000.0,
      wikipedia: 'es:Macusani',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'carabaya',
      lat: -14.0685,
      lon: -70.4313,
      radioMetros: 4000.0,
      wikipedia: 'es:Provincia de Carabaya',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'jaylluwa',
      lat: -13.8982,
      lon: -70.6661,
      radioMetros: 5000.0,
      wikipedia: 'es:Provincia de Carabaya',
    ),

    // --- Provincia de Sandia ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -14.3225,
      lon: -69.4658,
      radioMetros: 1500.0,
      wikipedia: 'es:Sandia (Perú)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'sandia',
      lat: -14.3225,
      lon: -69.4658,
      radioMetros: 2500.0,
      wikipedia: 'es:Sandia (Perú)',
    ),

    // --- Provincia de Huancané ---
    _LugarEmblematicoPuno(
      patronNombre: 'santiago',
      categoria: PoiCategoria.turismo,
      lat: -15.2046,
      lon: -69.7607,
      radioMetros: 1500.0,
      wikipedia: 'es:Huancané',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'huancane',
      lat: -15.2020,
      lon: -69.7590,
      radioMetros: 2500.0,
      wikipedia: 'es:Huancané',
    ),

    // --- Provincia de Moho ---
    _LugarEmblematicoPuno(
      patronNombre: 'san pedro',
      categoria: PoiCategoria.turismo,
      lat: -15.3600,
      lon: -69.4993,
      radioMetros: 1500.0,
      wikipedia: 'es:Moho',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'moho',
      lat: -15.3600,
      lon: -69.4995,
      radioMetros: 2000.0,
      wikipedia: 'es:Moho',
    ),

    // --- Provincia de San Antonio de Putina ---
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -14.9141,
      lon: -69.8685,
      radioMetros: 1500.0,
      wikipedia: 'es:Putina (Perú)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'putina',
      lat: -14.9130,
      lon: -69.8690,
      radioMetros: 2000.0,
      wikipedia: 'es:Putina (Perú)',
    ),
  ];

  final http.Client _client;
  final Directory? _cacheDirOverride;
  final Map<int, File?> _memoria = {};
  final Set<int> _fallosSesion = {};
  bool _cacheLegadaPurgada = false;

  PoiImageCacheService({
    http.Client? client,
    Directory? cacheDirOverride,
  })  : _client = client ?? http.Client(),
        _cacheDirOverride = cacheDirOverride;

  static _LugarEmblematicoPuno? _buscarEnCatalogoCurado(PoiPlace poi) {
    if (poi.esInspeccionLibre) return null;
    final norm = normalizarTexto(poi.name);
    if (norm.isEmpty) return null;
    for (final entry in _catalogoEmblematicos) {
      if (entry.categoria != null && entry.categoria != poi.category) continue;
      if (!norm.contains(normalizarTexto(entry.patronNombre))) continue;
      final d = distanciaHaversine(poi.punto, LatLng(entry.lat, entry.lon));
      if (d <= entry.radioMetros) {
        return entry;
      }
    }
    return null;
  }

  /// Indica de forma síncrona si este POI puede resolver miniatura real (turismo/plazas de toda la región,
  /// metadato wiki directo o catálogo curado), excluyendo alojamientos sin tag explícito.
  bool puedeTenerFoto(PoiPlace poi) {
    if (poi.esInspeccionLibre) return false;
    final hasFileCommons =
        poi.wikimediaCommons.isNotEmpty && !poi.wikimediaCommons.startsWith('Category:');
    if (hasFileCommons || poi.wikipedia.isNotEmpty || poi.wikidata.isNotEmpty) {
      return true;
    }
    if (_buscarEnCatalogoCurado(poi) != null) {
      return true;
    }
    if (poi.esAlojamiento) {
      return false;
    }
    if (poi.category == PoiCategoria.turismo || poi.category == PoiCategoria.plaza) {
      return true;
    }
    return false;
  }

  File? obtenerEnMemoria(PoiPlace poi) {
    final f = _memoria[poi.id];
    if (f != null && f.existsSync()) return f;
    return null;
  }

  Future<Directory> _obtenerDirectorioCache() async {
    if (_cacheDirOverride != null) {
      if (!_cacheDirOverride.existsSync()) {
        _cacheDirOverride.createSync(recursive: true);
      }
      return _cacheDirOverride;
    }
    final base = await getTemporaryDirectory();
    if (!_cacheLegadaPurgada) {
      _cacheLegadaPurgada = true;
      try {
        final legacyDir = Directory('${base.path}/poi_thumbs');
        if (legacyDir.existsSync()) {
          legacyDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    }
    final dir = Directory('${base.path}/poi_thumbs_v2');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  /// Devuelve el archivo de imagen local si existe en caché, o lo descarga si hay
  /// metadato real/curado y acceso a internet (`timeout <= 2500 ms`).
  Future<File?> obtenerMiniatura(PoiPlace poi) async {
    if (!puedeTenerFoto(poi)) {
      return null;
    }
    if (_memoria.containsKey(poi.id)) {
      final cached = _memoria[poi.id];
      if (cached != null && cached.existsSync()) return cached;
    }

    final dir = await _obtenerDirectorioCache();
    final destino = File('${dir.path}/poi_${poi.id}.jpg');
    if (destino.existsSync() && destino.lengthSync() > 256) {
      try {
        await destino.setLastModified(DateTime.now());
      } catch (_) {}
      _memoria[poi.id] = destino;
      return destino;
    }

    if (_fallosSesion.contains(poi.id)) {
      return null;
    }

    try {
      final url = await _resolverUrlImagen(poi);
      if (url == null || url.isEmpty) {
        _fallosSesion.add(poi.id);
        return null;
      }

      final resp = await _client.get(Uri.parse(url), headers: _headers).timeout(_timeoutRed);
      if (resp.statusCode != 200 || resp.bodyBytes.length < 256) {
        _fallosSesion.add(poi.id);
        return null;
      }

      await destino.writeAsBytes(resp.bodyBytes, flush: true);
      await _aplicarLimiteLru(dir);
      _memoria[poi.id] = destino;
      return destino;
    } catch (e) {
      debugPrint('PoiImageCacheService: sin miniatura (${poi.name}): $e');
      _fallosSesion.add(poi.id);
      return null;
    }
  }

  Future<String?> _resolverUrlImagen(PoiPlace poi) async {
    final curado = _buscarEnCatalogoCurado(poi);
    final commons = poi.wikimediaCommons;
    final wiki = poi.wikipedia.isNotEmpty ? poi.wikipedia : (curado?.wikipedia ?? '');
    final qid = poi.wikidata.isNotEmpty ? poi.wikidata : (curado?.wikidata ?? '');

    if (commons.isNotEmpty && !commons.startsWith('Category:')) {
      final titulo = commons.startsWith('File:') ? commons : 'File:$commons';
      final url = await _consultarCommonsThumb(titulo);
      if (url != null) return url;
    }

    if (wiki.isNotEmpty) {
      final url = await _consultarWikipediaSummary(wiki);
      if (url != null) return url;
    }

    if (qid.isNotEmpty) {
      final url = await _consultarWikidataP18(qid);
      if (url != null) return url;
    }

    if (poi.category == PoiCategoria.turismo || poi.category == PoiCategoria.plaza) {
      final geoUrl = await _buscarWikipediaGeosearch(poi);
      if (geoUrl != null) return geoUrl;

      final searchUrl = await _buscarWikipediaTexto(poi);
      if (searchUrl != null) return searchUrl;
    }

    return null;
  }

  static const Set<String> _stopwordsWiki = {
    'de', 'del', 'la', 'las', 'el', 'los', 'en', 'y', 'para', 'con', 'por',
    'puno', 'peru', 'region', 'san', 'santa', 'santo', 'nuestra', 'senora',
  };

  static const Set<String> _tokensGenericosTurismo = {
    'plaza', 'armas', 'mayor', 'principal', 'parque', 'iglesia', 'templo',
    'capilla', 'catedral', 'mirador', 'museo', 'monumento', 'complejo',
    'arqueologico', 'turistico', 'cerro', 'puente', 'colonial', 'hotel',
    'hostal', 'hospedaje', 'casa', 'centro', 'cultural',
  };

  static List<String> _extraerTokensSignificativos(String texto) {
    return normalizarTexto(texto)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length >= 3 && !_stopwordsWiki.contains(t))
        .toList();
  }

  static bool _tokensCoinciden(String a, String b) {
    if (a == b) return true;
    if (a.length >= 5 && b.length >= 5) {
      if (a.startsWith(b.substring(0, 5)) || b.startsWith(a.substring(0, 5))) {
        return true;
      }
    }
    return false;
  }

  static const Set<String> _nombresGeograficosNoDiscriminativos = {
    'puno', 'peru', 'bolivia', 'region', 'altiplano', 'titicaca', 'lago',
    'azangaro', 'juliaca', 'ayaviri', 'lampa', 'ilave', 'juli', 'pomata',
    'yunguyo', 'macusani', 'sandia', 'huancane', 'moho', 'putina',
    'chucuito', 'capachica', 'copacabana', 'melgar', 'carabaya', 'collao',
    'roman', 'distrito', 'provincia', 'departamento', 'ciudad', 'municipalidad',
  };

  static bool _esTituloGeograficoGenerico(String wikiTitle) {
    final norm = normalizarTexto(wikiTitle);
    if (norm.isEmpty) return true;
    if (norm.startsWith('distrito de ') ||
        norm.startsWith('provincia de ') ||
        norm.startsWith('departamento de ') ||
        norm.startsWith('region ') ||
        norm.startsWith('lago titicaca') ||
        norm == 'peru' ||
        norm == 'bolivia') {
      return true;
    }
    final tokens = _extraerTokensSignificativos(wikiTitle);
    if (tokens.isEmpty) return true;
    return tokens.every(_nombresGeograficosNoDiscriminativos.contains);
  }

  static bool _esTokenDiscriminativo(String token) {
    return !_tokensGenericosTurismo.contains(token) &&
        !_nombresGeograficosNoDiscriminativos.contains(token);
  }

  static int _afinidadTokens(String poiName, String wikiTitle) {
    final pTokens = _extraerTokensSignificativos(poiName);
    final wTokens = _extraerTokensSignificativos(wikiTitle);
    if (pTokens.isEmpty || wTokens.isEmpty) return 0;
    int score = 0;
    for (final pt in pTokens) {
      if (wTokens.any((wt) => _tokensCoinciden(pt, wt))) {
        if (_esTokenDiscriminativo(pt)) {
          score += 3;
        } else if (_tokensGenericosTurismo.contains(pt)) {
          score += 1;
        }
      }
    }
    return score;
  }

  static bool _tieneAltaCoincidenciaTokens(String poiName, String wikiTitle) {
    if (_esTituloGeograficoGenerico(wikiTitle)) return false;
    final pTokens = _extraerTokensSignificativos(poiName);
    final wTokens = _extraerTokensSignificativos(wikiTitle);
    if (pTokens.isEmpty || wTokens.isEmpty) return false;
    int matched = 0;
    int matchedDiscriminativos = 0;
    for (final pt in pTokens) {
      if (wTokens.any((wt) => _tokensCoinciden(pt, wt))) {
        matched++;
        if (_esTokenDiscriminativo(pt)) {
          matchedDiscriminativos++;
        }
      }
    }
    if (matchedDiscriminativos < 1) return false;
    final recallPoi = matched / pTokens.length;
    final precisionWiki = matched / wTokens.length;
    return recallPoi >= 0.50 && precisionWiki >= 0.50;
  }

  Future<String?> _buscarWikipediaGeosearch(PoiPlace poi) async {
    try {
      if (poi.esAlojamiento) return null;
      final uri = Uri.https('es.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'list': 'geosearch',
        'gsradius': '1500',
        'gscoord': '${poi.lat}|${poi.lon}',
        'gslimit': '5',
        'format': 'json',
      });
      final resp = await _client.get(uri, headers: _headers).timeout(_timeoutRed);
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['query'] as Map<String, dynamic>?)?['geosearch'] as List<dynamic>?;
      if (list == null || list.isEmpty) return null;

      final candidatos = <({String title, int afinidad, double dist})>[];
      for (final raw in list) {
        final item = raw as Map<String, dynamic>;
        final title = (item['title'] as String?)?.trim() ?? '';
        final dist = (item['dist'] as num?)?.toDouble() ?? 99999.0;
        if (title.isEmpty || _esTituloGeograficoGenerico(title)) continue;
        final af = _afinidadTokens(poi.name, title);
        if (af >= 3 && dist <= 1500.0) {
          candidatos.add((title: title, afinidad: af, dist: dist));
        }
      }
      if (candidatos.isEmpty) return null;

      candidatos.sort((a, b) {
        final afCmp = b.afinidad.compareTo(a.afinidad);
        if (afCmp != 0) return afCmp;
        return a.dist.compareTo(b.dist);
      });

      final limite = candidatos.length < 2 ? candidatos.length : 2;
      for (int i = 0; i < limite; i++) {
        final url = await _consultarWikipediaSummary(
          'es:${candidatos[i].title}',
          puntoEsperado: poi.punto,
          maxDistanciaMetros: 2500.0,
        );
        if (url != null) return url;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _buscarWikipediaTexto(PoiPlace poi) async {
    try {
      if (poi.category != PoiCategoria.turismo || poi.esAlojamiento) {
        return null;
      }
      final pTokens = _extraerTokensSignificativos(poi.name);
      final tieneDiscriminativo = pTokens.any(_esTokenDiscriminativo);
      if (!tieneDiscriminativo) return null;

      final uri = Uri.https('es.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'list': 'search',
        'srsearch': '${poi.name} Puno',
        'srlimit': '3',
        'format': 'json',
      });
      final resp = await _client.get(uri, headers: _headers).timeout(_timeoutRed);
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['query'] as Map<String, dynamic>?)?['search'] as List<dynamic>?;
      if (list == null || list.isEmpty) return null;

      final primero = list.first as Map<String, dynamic>;
      final title = (primero['title'] as String?)?.trim() ?? '';
      if (title.isEmpty || !_tieneAltaCoincidenciaTokens(poi.name, title)) {
        return null;
      }
      return await _consultarWikipediaSummary(
        'es:$title',
        puntoEsperado: poi.punto,
        maxDistanciaMetros: 3000.0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _consultarCommonsThumb(String fileTitle) async {
    final uri = Uri.https('commons.wikimedia.org', '/w/api.php', {
      'action': 'query',
      'titles': fileTitle,
      'prop': 'imageinfo',
      'iiprop': 'url',
      'iiurlwidth': '480',
      'format': 'json',
    });
    final resp = await _client.get(uri, headers: _headers).timeout(_timeoutRed);
    if (resp.statusCode != 200) return null;
    final jsonMap = jsonDecode(resp.body) as Map<String, dynamic>;
    final pages = (jsonMap['query'] as Map<String, dynamic>?)?['pages'] as Map<String, dynamic>?;
    if (pages == null) return null;
    for (final entry in pages.values) {
      final infoList = (entry as Map<String, dynamic>)['imageinfo'] as List<dynamic>?;
      if (infoList != null && infoList.isNotEmpty) {
        final info = infoList.first as Map<String, dynamic>;
        return (info['thumburl'] as String?) ?? (info['url'] as String?);
      }
    }
    return null;
  }

  Future<String?> _consultarWikipediaSummary(
    String wikiTag, {
    LatLng? puntoEsperado,
    double? maxDistanciaMetros,
  }) async {
    var lang = 'es';
    var title = wikiTag.trim();
    final idx = title.indexOf(':');
    if (idx > 0 && idx <= 4) {
      lang = title.substring(0, idx).toLowerCase();
      title = title.substring(idx + 1).trim();
    }
    if (title.isEmpty) return null;
    final slug = Uri.encodeComponent(title.replaceAll(' ', '_'));
    final uri = Uri.parse('https://$lang.wikipedia.org/api/rest_v1/page/summary/$slug');
    final resp = await _client.get(uri, headers: _headers).timeout(_timeoutRed);
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (puntoEsperado != null && maxDistanciaMetros != null) {
      final coords = data['coordinates'] as Map<String, dynamic>?;
      final lat = (coords?['lat'] as num?)?.toDouble();
      final lon = (coords?['lon'] as num?)?.toDouble();
      if (lat != null && lon != null) {
        if (distanciaHaversine(puntoEsperado, LatLng(lat, lon)) > maxDistanciaMetros) {
          return null;
        }
      }
    }
    final thumb = data['thumbnail'] as Map<String, dynamic>?;
    return thumb?['source'] as String?;
  }

  Future<String?> _consultarWikidataP18(String qid) async {
    final uri = Uri.https('www.wikidata.org', '/w/api.php', {
      'action': 'wbgetclaims',
      'entity': qid.trim(),
      'property': 'P18',
      'format': 'json',
    });
    final resp = await _client.get(uri, headers: _headers).timeout(_timeoutRed);
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final claims = data['claims'] as Map<String, dynamic>?;
    final p18 = claims?['P18'] as List<dynamic>?;
    if (p18 == null || p18.isEmpty) return null;
    final first = p18.first as Map<String, dynamic>;
    final fileName = ((first['mainsnak'] as Map<String, dynamic>?)?['datavalue']
        as Map<String, dynamic>?)?['value'] as String?;
    if (fileName == null || fileName.isEmpty) return null;
    return _consultarCommonsThumb('File:$fileName');
  }

  Future<void> _aplicarLimiteLru(Directory dir) async {
    final archivos = dir.listSync().whereType<File>().toList();
    int totalBytes = 0;
    for (final f in archivos) {
      totalBytes += f.lengthSync();
    }
    if (totalBytes <= maxCacheBytes) return;

    archivos.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
    for (final f in archivos) {
      if (totalBytes <= maxCacheBytes) break;
      final len = f.lengthSync();
      try {
        f.deleteSync();
        totalBytes -= len;
      } catch (_) {}
    }
  }
}
