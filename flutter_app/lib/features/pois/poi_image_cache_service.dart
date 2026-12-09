import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'poi_model.dart';

/// Servicio bajo demanda (solo con internet) para obtener y cachear miniaturas reales
/// de lugares conocidos de Puno desde Wikimedia Commons / Wikipedia / Wikidata.
///
/// Offline: retorna `null` sin bloquear ni lanzar excepciones, para mostrar un
/// placeholder limpio por categoría. Mantiene un límite máximo estricto de 15 MB.
class PoiImageCacheService {
  static const int maxCacheBytes = 15 * 1024 * 1024;
  static const Duration _timeoutRed = Duration(seconds: 4);
  static const Map<String, String> _headers = {
    'User-Agent': 'PunoMaps/1.0 (https://github.com/unap-puno/punomaps; educational GIS)',
  };

  final http.Client _client;
  final Directory? _cacheDirOverride;
  final Map<int, File?> _memoria = {};
  final Set<int> _fallosSesion = {};

  PoiImageCacheService({
    http.Client? client,
    Directory? cacheDirOverride,
  })  : _client = client ?? http.Client(),
        _cacheDirOverride = cacheDirOverride;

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

  /// Devuelve el archivo de imagen local si ya existe en caché, o intenta descargarlo
  /// desde Wikimedia/Wikipedia si hay acceso a internet.
  Future<File?> obtenerMiniatura(PoiPlace poi) async {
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

    if (_fallosSesion.contains(poi.id) || !poi.tieneReferenciaFoto) {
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
    // 1. Etiqueta directa wikimedia_commons (ej. File:Plaza_de_Armas_Puno.jpg)
    if (poi.wikimediaCommons.isNotEmpty && !poi.wikimediaCommons.startsWith('Category:')) {
      final titulo = poi.wikimediaCommons.startsWith('File:')
          ? poi.wikimediaCommons
          : 'File:${poi.wikimediaCommons}';
      final url = await _consultarCommonsThumb(titulo);
      if (url != null) return url;
    }

    // 2. Wikipedia REST summary (es:Plaza de Armas de Puno)
    if (poi.wikipedia.isNotEmpty) {
      final url = await _consultarWikipediaSummary(poi.wikipedia);
      if (url != null) return url;
    }

    // 3. Wikidata propiedad P18 (imagen principal)
    if (poi.wikidata.isNotEmpty) {
      final url = await _consultarWikidataP18(poi.wikidata);
      if (url != null) return url;
    }

    // 4. Búsqueda ligera en es.wikipedia para lugares emblemáticos sin tags wiki
    if (poi.importance >= 4 && poi.name.length >= 5) {
      final url = await _buscarWikipediaPuno(poi.name);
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

  Future<String?> _buscarWikipediaPuno(String nombre) async {
    final uri = Uri.https('es.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'generator': 'search',
      'gsrsearch': '$nombre Puno Peru',
      'gsrlimit': '1',
      'prop': 'pageimages',
      'piprop': 'thumbnail',
      'pithumbsize': '480',
      'format': 'json',
    });
    final resp = await _client.get(uri, headers: _headers).timeout(_timeoutRed);
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final pages = (data['query'] as Map<String, dynamic>?)?['pages'] as Map<String, dynamic>?;
    if (pages == null) return null;
    for (final page in pages.values) {
      final p = page as Map<String, dynamic>;
      final thumb = p['thumbnail'] as Map<String, dynamic>?;
      final src = thumb?['source'] as String?;
      if (src != null && src.isNotEmpty) return src;
    }
    return null;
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
