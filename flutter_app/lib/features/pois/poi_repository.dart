import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqf;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/geo_utils.dart';
import '../../core/texto_utils.dart';
import 'poi_model.dart';

/// Repositorio offline de lugares de interés (POIs) de la Región Puno sobre SQLite + FTS5.
/// - En Android usa el SQLite nativo del sistema vía `sqflite` (sin inflar el APK).
/// - En Windows / Linux / pruebas headless usa `sqflite_common_ffi`.
class PoiRepository {
  static const String defaultAssetPath = 'assets/data/puno_pois.db';

  sqf.Database? _db;
  bool _inicializado = false;
  Future<void>? _initFuture;

  bool get estaInicializado => _inicializado && _db != null;

  Future<void> inicializar({String? dbPathOverride}) {
    if (_inicializado && _db != null) return Future.value();
    _initFuture ??= _inicializarInterno(dbPathOverride: dbPathOverride);
    return _initFuture!;
  }

  Future<void> _inicializarInterno({String? dbPathOverride}) async {
    try {
      final dbPath = dbPathOverride ?? await _asegurarArchivoDbLocal();
      if (dbPath == null || !File(dbPath).existsSync()) {
        _inicializado = false;
        return;
      }

      if (Platform.isAndroid || Platform.isIOS) {
        _db = await sqf.openDatabase(dbPath, readOnly: true);
      } else {
        sqfliteFfiInit();
        _db = await databaseFactoryFfi.openDatabase(
          dbPath,
          options: sqf.OpenDatabaseOptions(readOnly: true),
        );
      }
      _inicializado = true;
    } catch (e) {
      debugPrint('PoiRepository: error al inicializar SQLite ($e)');
      _inicializado = false;
    } finally {
      _initFuture = null;
    }
  }

  Future<String?> _asegurarArchivoDbLocal() async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final outDir = Directory('${supportDir.path}/puno_maps');
      if (!outDir.existsSync()) {
        outDir.createSync(recursive: true);
      }
      final dest = File('${outDir.path}/puno_pois.db');

      ByteData? data;
      for (final prefix in ['', '../']) {
        try {
          data = await rootBundle.load('$prefix$defaultAssetPath');
          break;
        } catch (_) {}
      }
      if (data == null) return dest.existsSync() ? dest.path : null;

      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      bool necesitaCopiar = !dest.existsSync() || dest.lengthSync() != bytes.length;
      if (!necesitaCopiar) {
        final existing = await dest.readAsBytes();
        necesitaCopiar = !listEquals(existing, bytes);
      }
      if (necesitaCopiar) {
        await dest.writeAsBytes(bytes, flush: true);
      }
      return dest.path;
    } catch (_) {
      // Fallback directo si corremos desde carpeta de tests o escritorio sin assets bundleados
      for (final candidato in [
        defaultAssetPath,
        'flutter_app/$defaultAssetPath',
      ]) {
        if (File(candidato).existsSync()) return File(candidato).absolute.path;
      }
      return null;
    }
  }

  /// Busca POIs por texto libre (FTS5 con fallback a `LIKE`), categoría opcional
  /// y re-ranking por cercanía cuando se proporciona [puntoReferencia].
  Future<List<PoiPlace>> buscar({
    String query = '',
    PoiCategoria? categoria,
    int limit = 40,
    LatLng? puntoReferencia,
  }) async {
    if (!estaInicializado) {
      await inicializar();
    }
    final db = _db;
    if (db == null) return const [];

    final cleanQuery = query.trim();
    final catSlug = categoria?.slug;

    if (cleanQuery.isEmpty) {
      if (puntoReferencia == null) {
        final where = catSlug != null ? 'WHERE category = ?' : '';
        final args = <Object?>[?catSlug, limit];
        final rows = await db.rawQuery(
          'SELECT * FROM pois $where ORDER BY importance DESC, LENGTH(wikidata) DESC, name ASC LIMIT ?',
          args,
        );
        return rows.map(PoiPlace.fromRow).toList();
      }

      final refLat = puntoReferencia.latitude;
      final refLon = puntoReferencia.longitude;
      if (catSlug != null) {
        final fetchLimit = math.max(limit * 3, 60);
        final rows = await db.rawQuery(
          '''
          SELECT * FROM pois
          WHERE category = ?
          ORDER BY ((lat - ?) * (lat - ?) + (lon - ?) * (lon - ?)) ASC, importance DESC, name ASC
          LIMIT ?
          ''',
          [catSlug, refLat, refLat, refLon, refLon, fetchLimit],
        );
        final list = rows.map(PoiPlace.fromRow).toList();
        list.sort((a, b) => distanciaHaversine(puntoReferencia, a.punto)
            .compareTo(distanciaHaversine(puntoReferencia, b.punto)));
        return list.take(limit).toList();
      }

      final fetchLimit = math.max(limit * 4, 80);
      var rows = await db.rawQuery(
        '''
        SELECT * FROM pois
        WHERE importance >= 3
        ORDER BY ((lat - ?) * (lat - ?) + (lon - ?) * (lon - ?)) ASC, importance DESC, name ASC
        LIMIT ?
        ''',
        [refLat, refLat, refLon, refLon, fetchLimit],
      );
      if (rows.length < limit) {
        rows = await db.rawQuery(
          '''
          SELECT * FROM pois
          ORDER BY ((lat - ?) * (lat - ?) + (lon - ?) * (lon - ?)) ASC, importance DESC, name ASC
          LIMIT ?
          ''',
          [refLat, refLat, refLon, refLon, fetchLimit],
        );
      }
      final list = rows.map(PoiPlace.fromRow).toList();
      list.sort((a, b) {
        final daKm = distanciaHaversine(puntoReferencia, a.punto) / 1000.0;
        final dbKm = distanciaHaversine(puntoReferencia, b.punto) / 1000.0;
        final sa = daKm - (a.importance * 0.18);
        final sb = dbKm - (b.importance * 0.18);
        final cmp = sa.compareTo(sb);
        if (cmp != 0) return cmp;
        return daKm.compareTo(dbKm);
      });
      return list.take(limit).toList();
    }

    final fetchLimit = puntoReferencia != null ? math.max(limit * 6, 240) : limit;
    final ftsExpr = _construirFtsQuery(cleanQuery);
    if (ftsExpr.isNotEmpty) {
      try {
        final whereCat = catSlug != null ? 'AND p.category = ?' : '';
        final List<Map<String, Object?>> rows;
        if (puntoReferencia != null) {
          final refLat = puntoReferencia.latitude;
          final refLon = puntoReferencia.longitude;
          rows = await db.rawQuery(
            '''
            SELECT p.*
            FROM pois_fts f
            JOIN pois p ON p.id = f.rowid
            WHERE pois_fts MATCH ? $whereCat
            ORDER BY ((p.lat - ?) * (p.lat - ?) + (p.lon - ?) * (p.lon - ?)) ASC, p.importance DESC, p.name ASC
            LIMIT ?
            ''',
            [ftsExpr, ?catSlug, refLat, refLat, refLon, refLon, fetchLimit],
          );
        } else {
          rows = await db.rawQuery(
            '''
            SELECT p.*
            FROM pois_fts f
            JOIN pois p ON p.id = f.rowid
            WHERE pois_fts MATCH ? $whereCat
            ORDER BY p.importance DESC, bm25(pois_fts), p.name ASC
            LIMIT ?
            ''',
            [ftsExpr, ?catSlug, fetchLimit],
          );
        }
        if (rows.isNotEmpty) {
          final list = rows.map(PoiPlace.fromRow).toList();
          if (puntoReferencia != null) {
            return ordenarPorRelevanciaYProximidad(
              list,
              query: cleanQuery,
              puntoReferencia: puntoReferencia,
              limit: limit,
            );
          }
          return list;
        }
      } catch (_) {
        // Fallback automático a LIKE si FTS5 rechaza un token
      }
    }

    final likeArg = '%$cleanQuery%';
    final whereCat = catSlug != null ? 'AND category = ?' : '';
    final List<Map<String, Object?>> rows;
    if (puntoReferencia != null) {
      final refLat = puntoReferencia.latitude;
      final refLon = puntoReferencia.longitude;
      rows = await db.rawQuery(
        '''
        SELECT * FROM pois
        WHERE (name LIKE ? OR category LIKE ? OR address LIKE ?) $whereCat
        ORDER BY ((lat - ?) * (lat - ?) + (lon - ?) * (lon - ?)) ASC, importance DESC, name ASC
        LIMIT ?
        ''',
        [likeArg, likeArg, likeArg, ?catSlug, refLat, refLat, refLon, refLon, fetchLimit],
      );
    } else {
      rows = await db.rawQuery(
        '''
        SELECT * FROM pois
        WHERE (name LIKE ? OR category LIKE ? OR address LIKE ?) $whereCat
        ORDER BY importance DESC, name ASC
        LIMIT ?
        ''',
        [likeArg, likeArg, likeArg, ?catSlug, fetchLimit],
      );
    }
    final list = rows.map(PoiPlace.fromRow).toList();
    if (puntoReferencia != null) {
      return ordenarPorRelevanciaYProximidad(
        list,
        query: cleanQuery,
        puntoReferencia: puntoReferencia,
        limit: limit,
      );
    }
    return list;
  }

  /// Re-rankea candidatos combinando coincidencia textual + proximidad geográfica (`distanciaHaversine`).
  static List<PoiPlace> ordenarPorRelevanciaYProximidad(
    List<PoiPlace> pois, {
    required String query,
    required LatLng puntoReferencia,
    int? limit,
  }) {
    if (pois.isEmpty) return const [];
    final qNorm = normalizarTexto(query);
    final qTokens = qNorm
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.isNotEmpty)
        .toList();

    double scorePoi(PoiPlace poi) {
      final nameNorm = normalizarTexto(poi.name);
      final nameWords = nameNorm
          .split(RegExp(r'[^a-z0-9]+'))
          .where((w) => w.isNotEmpty)
          .toList();

      double textScore = 18.0;
      if (qNorm.isNotEmpty) {
        if (nameNorm == qNorm) {
          textScore = 100.0;
        } else if (nameNorm.startsWith(qNorm)) {
          textScore = 75.0;
        } else if (qTokens.isNotEmpty) {
          int matched = 0;
          for (final qt in qTokens) {
            if (nameWords.any((w) => w.startsWith(qt)) || nameNorm.contains(qt)) {
              matched++;
            }
          }
          if (matched == qTokens.length) {
            textScore = 60.0;
          } else if (nameNorm.contains(qNorm)) {
            textScore = 48.0;
          } else if (matched > 0) {
            textScore = 25.0 * (matched / qTokens.length);
          }
        }
      }

      final distKm = distanciaHaversine(puntoReferencia, poi.punto) / 1000.0;
      final proxScore = 80.0 / (1.0 + distKm / 5.0);
      final impScore = poi.importance * 3.0;
      return textScore + proxScore + impScore;
    }

    final ranked = List<PoiPlace>.from(pois);
    ranked.sort((a, b) {
      final cmp = scorePoi(b).compareTo(scorePoi(a));
      if (cmp != 0) return cmp;
      final da = distanciaHaversine(puntoReferencia, a.punto);
      final db = distanciaHaversine(puntoReferencia, b.punto);
      final dCmp = da.compareTo(db);
      if (dCmp != 0) return dCmp;
      return a.name.compareTo(b.name);
    });
    if (limit != null && ranked.length > limit) {
      return ranked.sublist(0, limit);
    }
    return ranked;
  }

  /// Consulta rápida de POIs visibles dentro del viewport actual de MapLibre.
  Future<List<PoiPlace>> consultarEnLimites(
    GeoBounds bounds, {
    PoiCategoria? categoria,
    int minImportance = 1,
    int limit = 140,
  }) async {
    if (!estaInicializado) {
      await inicializar();
    }
    final db = _db;
    if (db == null) return const [];

    final catClause = categoria != null ? 'AND category = ?' : '';
    final rows = await db.rawQuery(
      '''
      SELECT * FROM pois
      WHERE lat BETWEEN ? AND ?
        AND lon BETWEEN ? AND ?
        AND importance >= ?
        $catClause
      ORDER BY importance DESC, LENGTH(wikidata) DESC, id ASC
      LIMIT ?
      ''',
      [
        bounds.south,
        bounds.north,
        bounds.west,
        bounds.east,
        minImportance,
        if (categoria != null) categoria.slug,
        limit,
      ],
    );
    return rows.map(PoiPlace.fromRow).toList();
  }

  /// Busca el POI más cercano al toque en el mapa dentro de [radioMetros].
  Future<PoiPlace?> buscarMasCercano(
    LatLng punto, {
    double radioMetros = 45.0,
    PoiCategoria? categoria,
  }) async {
    if (!estaInicializado) {
      await inicializar();
    }
    final db = _db;
    if (db == null) return null;

    final dLat = (radioMetros / 111000.0).clamp(0.0002, 0.05);
    final dLon = dLat * 1.15;
    final candidatos = await consultarEnLimites(
      GeoBounds(
        south: punto.latitude - dLat,
        north: punto.latitude + dLat,
        west: punto.longitude - dLon,
        east: punto.longitude + dLon,
      ),
      categoria: categoria,
      minImportance: 1,
      limit: 30,
    );

    PoiPlace? mejor;
    double mejorDist = radioMetros;
    for (final poi in candidatos) {
      final d = distanciaHaversine(punto, poi.punto);
      if (d <= mejorDist) {
        mejorDist = d;
        mejor = poi;
      }
    }
    return mejor;
  }

  static String _construirFtsQuery(String input) {
    final sanitized = input
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]+', unicode: true), ' ')
        .trim();
    if (sanitized.isEmpty) return '';
    final tokens = sanitized
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .map((t) => '"$t"*')
        .toList();
    return tokens.join(' ');
  }

  Future<void> cerrar() async {
    await _db?.close();
    _db = null;
    _inicializado = false;
  }
}
