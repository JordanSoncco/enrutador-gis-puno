import 'dart:convert';

import 'package:latlong2/latlong.dart';

import '../core/geo_utils.dart';

enum TipoResaltadoBusqueda {
  jiron,
  catastro,
  lugar,
  poi,
  punto,
}

/// Instantánea inmutable del elemento resaltado en el mapa tras una búsqueda o toque de vía.
class ResaltadoBusqueda {
  static const String vacioGeoJson = '{"type":"FeatureCollection","features":[]}';

  final TipoResaltadoBusqueda tipo;
  final String titulo;
  final String subtitulo;
  final LatLng puntoAncla;
  final GeoBounds? limites;
  final String geoJsonLineas;
  final int cuadras;
  final double metrosTotales;
  final bool tieneBloqueos;
  final int cuadrasBloqueadas;

  const ResaltadoBusqueda({
    required this.tipo,
    required this.titulo,
    required this.subtitulo,
    required this.puntoAncla,
    this.limites,
    this.geoJsonLineas = vacioGeoJson,
    this.cuadras = 0,
    this.metrosTotales = 0.0,
    this.tieneBloqueos = false,
    this.cuadrasBloqueadas = 0,
  });

  bool get tieneGeometriaLineal =>
      cuadras > 0 && geoJsonLineas.contains('"LineString"');

  ResaltadoBusqueda copyWith({
    LatLng? puntoAncla,
    String? titulo,
    String? subtitulo,
    bool? tieneBloqueos,
  }) {
    return ResaltadoBusqueda(
      tipo: tipo,
      titulo: titulo ?? this.titulo,
      subtitulo: subtitulo ?? this.subtitulo,
      puntoAncla: puntoAncla ?? this.puntoAncla,
      limites: limites,
      geoJsonLineas: geoJsonLineas,
      cuadras: cuadras,
      metrosTotales: metrosTotales,
      tieneBloqueos: tieneBloqueos ?? this.tieneBloqueos,
      cuadrasBloqueadas: cuadrasBloqueadas,
    );
  }

  factory ResaltadoBusqueda.puntual({
    required TipoResaltadoBusqueda tipo,
    required String titulo,
    String subtitulo = '',
    required LatLng punto,
  }) {
    return ResaltadoBusqueda(
      tipo: tipo,
      titulo: titulo,
      subtitulo: subtitulo,
      puntoAncla: punto,
      geoJsonLineas: vacioGeoJson,
    );
  }

  static String formatearDistanciaVia(double metros) {
    if (!metros.isFinite || metros <= 0) return '0 m';
    if (metros < 1000.0) return '${metros.round()} m';
    return '${(metros / 1000.0).toStringAsFixed(2)} km';
  }

  static String formatearResumenVia({
    required int cuadras,
    required double metros,
    required bool bloqueada,
    int cuadrasBloqueadas = 0,
  }) {
    final partes = <String>[];
    if (cuadras > 0) {
      partes.add(cuadras == 1 ? '1 cuadra' : '$cuadras cuadras');
    }
    if (metros > 0) {
      partes.add(formatearDistanciaVia(metros));
    }
    if (bloqueada) {
      if (cuadrasBloqueadas > 0 && cuadrasBloqueadas < cuadras) {
        partes.add(
          cuadrasBloqueadas == 1
              ? '1 cuadra cerrada'
              : '$cuadrasBloqueadas cuadras cerradas',
        );
      } else {
        partes.add('Cerrada al tránsito');
      }
    } else {
      partes.add('Habilitada');
    }
    return partes.join(' • ');
  }

  /// Parsea el GeoJSON `FeatureCollection` emitido por `exportarJironGeoJson` / `exportarAristaGeoJson`.
  static ResaltadoBusqueda? desdeGeoJson(
    String rawJson, {
    required TipoResaltadoBusqueda tipo,
    String? tituloOverride,
    String? subtituloOverride,
    bool forzarBloqueado = false,
  }) {
    if (rawJson.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final features = decoded['features'];
      if (features is! List || features.isEmpty) return null;

      final props = (decoded['properties'] as Map?)?.cast<String, Object?>() ?? const {};
      final bboxRaw = decoded['bbox'];
      GeoBounds? limites;
      if (bboxRaw is List && bboxRaw.length >= 4) {
        final minLon = (bboxRaw[0] as num).toDouble();
        final minLat = (bboxRaw[1] as num).toDouble();
        final maxLon = (bboxRaw[2] as num).toDouble();
        final maxLat = (bboxRaw[3] as num).toDouble();
        if (minLat.isFinite && maxLat.isFinite && minLon.isFinite && maxLon.isFinite) {
          limites = GeoBounds(south: minLat, west: minLon, north: maxLat, east: maxLon);
        }
      }

      final segs = (props['segments'] as num?)?.toInt() ?? features.length;
      final totalM = (props['total_meters'] as num?)?.toDouble() ?? 0.0;
      final blockedSegs = (props['blocked_segments'] as num?)?.toInt() ?? 0;
      final anyBlocked = forzarBloqueado || (props['any_blocked'] == true) || blockedSegs > 0;

      LatLng? ancla;
      final cLat = (props['center_lat'] as num?)?.toDouble();
      final cLon = (props['center_lon'] as num?)?.toDouble();
      if (cLat != null && cLon != null && cLat.isFinite && cLon.isFinite) {
        ancla = LatLng(cLat, cLon);
      } else if (limites != null) {
        ancla = limites.center;
      } else {
        final firstGeom = (features.first as Map?)?['geometry'] as Map?;
        final coords = firstGeom?['coordinates'] as List?;
        if (coords != null && coords.isNotEmpty) {
          final mid = coords[coords.length ~/ 2] as List;
          ancla = LatLng((mid[1] as num).toDouble(), (mid[0] as num).toDouble());
        }
      }
      if (ancla == null) return null;

      final nombreJson = (props['name'] as String?)?.trim() ?? '';
      final titulo = (tituloOverride != null && tituloOverride.trim().isNotEmpty)
          ? tituloOverride.trim()
          : (nombreJson.isNotEmpty ? nombreJson : 'Vía seleccionada');

      final resumen = formatearResumenVia(
        cuadras: segs,
        metros: totalM,
        bloqueada: anyBlocked,
        cuadrasBloqueadas: blockedSegs,
      );
      final subtitulo = (subtituloOverride != null && subtituloOverride.trim().isNotEmpty)
          ? '${subtituloOverride.trim()} • $resumen'
          : resumen;

      return ResaltadoBusqueda(
        tipo: tipo,
        titulo: titulo,
        subtitulo: subtitulo,
        puntoAncla: ancla,
        limites: limites,
        geoJsonLineas: rawJson,
        cuadras: segs,
        metrosTotales: totalM,
        tieneBloqueos: anyBlocked,
        cuadrasBloqueadas: blockedSegs,
      );
    } catch (_) {
      return null;
    }
  }
}
