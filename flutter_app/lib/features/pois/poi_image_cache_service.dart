import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/geo_utils.dart';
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
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -15.8402,
      lon: -70.0280,
      wikipedia: 'es:Plaza de Armas de Puno',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'catedral',
      categoria: PoiCategoria.turismo,
      lat: -15.8409,
      lon: -70.0290,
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
      lat: -15.8373,
      lon: -70.0277,
      radioMetros: 400.0,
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
      radioMetros: 1500.0,
      wikipedia: 'es:Sillustani',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'carlos dreyer',
      lat: -15.8405,
      lon: -70.0285,
      wikipedia: 'es:Museo Carlos Dreyer',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'inca uyu',
      lat: -15.8935,
      lon: -69.8888,
      radioMetros: 1200.0,
      wikipedia: 'es:Inca Uyo',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'aramu muru',
      lat: -16.1700,
      lon: -69.4700,
      radioMetros: 3500.0,
      wikipedia: 'es:Portal de Aramu Muru',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'pukara',
      lat: -15.0480,
      lon: -70.3710,
      radioMetros: 2000.0,
      wikipedia: 'es:Museo Lítico de Pukara',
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
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -15.4997,
      lon: -70.1333,
      radioMetros: 900.0,
      wikipedia: 'es:Juliaca',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -15.3638,
      lon: -70.3665,
      radioMetros: 900.0,
      wikipedia: 'es:Lampa (Perú)',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -14.9090,
      lon: -70.1965,
      radioMetros: 900.0,
      wikipedia: 'es:Azángaro',
    ),
    _LugarEmblematicoPuno(
      patronNombre: 'plaza de armas',
      categoria: PoiCategoria.plaza,
      lat: -14.8819,
      lon: -70.5900,
      radioMetros: 900.0,
      wikipedia: 'es:Ayaviri',
    ),
  ];

  final http.Client _client;
  final Directory? _cacheDirOverride;
  final Map<int, File?> _memoria = {};
  final Set<int> _fallosSesion = {};

  PoiImageCacheService({
    http.Client? client,
    Directory? cacheDirOverride,
  })  : _client = client ?? http.Client(),
        _cacheDirOverride = cacheDirOverride;

  static _LugarEmblematicoPuno? _buscarEnCatalogoCurado(PoiPlace poi) {
    if (poi.esInspeccionLibre) return null;
    final norm = poi.name.toLowerCase().trim();
    if (norm.isEmpty) return null;
    for (final entry in _catalogoEmblematicos) {
      if (entry.categoria != null && entry.categoria != poi.category) continue;
      if (!norm.contains(entry.patronNombre)) continue;
      final d = distanciaHaversine(poi.punto, LatLng(entry.lat, entry.lon));
      if (d <= entry.radioMetros) {
        return entry;
      }
    }
    return null;
  }

  /// Indica de forma síncrona si este POI tiene metadato real o curado para intentar foto.
  bool puedeTenerFoto(PoiPlace poi) {
    if (poi.esInspeccionLibre) return false;
    final hasFileCommons =
        poi.wikimediaCommons.isNotEmpty && !poi.wikimediaCommons.startsWith('Category:');
    if (hasFileCommons || poi.wikipedia.isNotEmpty || poi.wikidata.isNotEmpty) {
      return true;
    }
    return _buscarEnCatalogoCurado(poi) != null;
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
    final dir = Directory('${base.path}/poi_thumbs');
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

    return null;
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

  Future<String?> _consultarWikipediaSummary(String wikiTag) async {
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
