import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqf;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/geo_utils.dart';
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
      if (!dest.existsSync() || dest.lengthSync() != bytes.length) {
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

  /// Busca POIs por texto libre (FTS5 con fallback a `LIKE`) y categoría opcional.
  Future<List<PoiPlace>> buscar({
    String query = '',
    PoiCategoria? categoria,
    int limit = 40,
  }) async {
    if (!estaInicializado) {
      await inicializar();
    }
    final db = _db;
    if (db == null) return const [];

    final cleanQuery = query.trim();
    final catSlug = categoria?.slug;

    if (cleanQuery.isEmpty) {
      final where = catSlug != null ? 'WHERE category = ?' : '';
      final args = <Object?>[?catSlug, limit];
      final rows = await db.rawQuery(
        'SELECT * FROM pois $where ORDER BY importance DESC, LENGTH(wikidata) DESC, name ASC LIMIT ?',
        args,
      );
      return rows.map(PoiPlace.fromRow).toList();
    }

    final ftsExpr = _construirFtsQuery(cleanQuery);
    if (ftsExpr.isNotEmpty) {
      try {
        final whereCat = catSlug != null ? 'AND p.category = ?' : '';
        final args = <Object?>[ftsExpr, ?catSlug, limit];
        final rows = await db.rawQuery(
          '''
          SELECT p.*
          FROM pois_fts f
          JOIN pois p ON p.id = f.rowid
          WHERE pois_fts MATCH ? $whereCat
          ORDER BY p.importance DESC, bm25(pois_fts), p.name ASC
          LIMIT ?
          ''',
          args,
        );
        if (rows.isNotEmpty) {
          return rows.map(PoiPlace.fromRow).toList();
        }
      } catch (_) {
        // Fallback automático a LIKE si FTS5 rechaza un token
      }
    }

    final likeArg = '%$cleanQuery%';
    final whereCat = catSlug != null ? 'AND category = ?' : '';
    final rows = await db.rawQuery(
      '''
      SELECT * FROM pois
      WHERE (name LIKE ? OR category LIKE ? OR address LIKE ?) $whereCat
      ORDER BY importance DESC, name ASC
      LIMIT ?
      ''',
      [likeArg, likeArg, likeArg, ?catSlug, limit],
    );
    return rows.map(PoiPlace.fromRow).toList();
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
