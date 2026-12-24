import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';

import '../core/branding/app_assets.dart';
import '../core/gestor_mapa_offline.dart';
import '../features/pois/poi_model.dart';
import '../models/esquina_node.dart';
import 'map_sprite_generator.dart';

enum EstiloMapa { oscuro, claro, satelite }

/// Constructor puro de estilos vectoriales Protomaps v4, filtros de supresión OSM
/// (sin líneas fantasma ni duplicadas) y capas GeoJSON para GPU MapLibre.
class MapStyleBuilder {
  static const String assetDarkStyle = 'assets/styles/puno_vector_dark.json';
  static const String assetLightStyle = 'assets/styles/puno_vector_light.json';
  static const String assetSatelliteStyle = 'assets/styles/puno_vector_satellite.json';

  static const List<String> capasOsmUrbanasASuprimir = [
    'osm_road_path',
    'osm_road_minor',
    'osm_road_major',
  ];

  static const String vacioFeatureCollectionJson =
      '{"type":"FeatureCollection","features":[]}';

  /// Convierte una ruta local a `pmtiles://file:///...` compatible con MapLibre Native en Windows y Android.
  static String construirUrlPmtiles(String rutaLocal) {
    final normalizada = rutaLocal.replaceAll('\\', '/');
    if (normalizada.startsWith('pmtiles://')) return normalizada;
    if (normalizada.startsWith('/')) {
      return 'pmtiles://file://$normalizada';
    }
    return 'pmtiles://file:///$normalizada';
  }

  /// Carga y resuelve el documento JSON de estilo MapLibre según tema oscuro/claro o satélite.
  static Future<String> cargarEstiloJson({
    bool esOscuro = true,
    EstiloMapa? estilo,
    String? rutaPmtilesLocal,
  }) async {
    final estiloEfectivo = estilo ?? (esOscuro ? EstiloMapa.oscuro : EstiloMapa.claro);
    final asset = switch (estiloEfectivo) {
      EstiloMapa.oscuro => assetDarkStyle,
      EstiloMapa.claro => assetLightStyle,
      EstiloMapa.satelite => assetSatelliteStyle,
    };
    String raw = '';
    for (final prefijo in ['', '../']) {
      try {
        raw = await rootBundle.loadString('$prefijo$asset');
        if (raw.isNotEmpty) break;
      } catch (_) {}
    }
    if (raw.isEmpty) {
      raw = jsonEncode({
        'version': 8,
        'name': switch (estiloEfectivo) {
          EstiloMapa.oscuro => 'Fallback Dark',
          EstiloMapa.claro => 'Fallback Light',
          EstiloMapa.satelite => 'Fallback Satellite',
        },
        'sources': {
          'protomaps': {'type': 'vector', 'url': '__PMTILES_URL__'},
        },
        'layers': [
          {
            'id': 'background',
            'type': 'background',
            'paint': {
              'background-color': estiloEfectivo == EstiloMapa.claro ? '#F1F5F9' : '#14181F',
            },
          },
        ],
      });
    }

    final rutaPmtiles =
        rutaPmtilesLocal ?? await GestorMapaOffline.instance.asegurarPmtilesBase();
    final url = rutaPmtiles != null && rutaPmtiles.isNotEmpty
        ? construirUrlPmtiles(rutaPmtiles)
        : 'https://build.protomaps.com/20261208.pmtiles';

    final rutaPeruMacro = await GestorMapaOffline.instance.asegurarPmtilesPeruMacro();
    final urlPeruMacro = rutaPeruMacro != null && rutaPeruMacro.isNotEmpty
        ? construirUrlPmtiles(rutaPeruMacro)
        : url;

    String deptGeoJson = vacioFeatureCollectionJson;
    for (final prefijo in ['', '../']) {
      try {
        final s = await rootBundle.loadString('$prefijo${AppBranding.peruDepartamentosAsset}');
        if (s.trim().isNotEmpty) {
          deptGeoJson = s;
          break;
        }
      } catch (_) {}
    }

    return raw
        .replaceAll('__PMTILES_URL__', url)
        .replaceAll('__PERU_PMTILES_URL__', urlPeruMacro)
        .replaceAll('"__PERU_DEPT_GEOJSON__"', deptGeoJson);
  }

  /// Construye la expresión MapLibre Style Spec `["all", ["==", ["get", "kind"], kind], ["!", ["within", polygon]]]`
  /// para apagar calles OSM desactualizadas dentro del polígono de catastro municipal.
  static List<Object?> construirFiltroSupresionOsm(
    String kind,
    Map<String, Object?>? mascaraPolygon,
  ) {
    final base = <Object?>[
      '==',
      <Object?>['get', 'kind'],
      kind,
    ];
    if (mascaraPolygon == null || mascaraPolygon['type'] != 'Polygon') {
      return base;
    }
    return <Object?>[
      'all',
      base,
      <Object?>[
        '!',
        <Object?>['within', mascaraPolygon],
      ],
    ];
  }

  static String? kindParaCapaOsm(String layerId) {
    switch (layerId) {
      case 'osm_road_path':
        return 'path';
      case 'osm_road_minor':
        return 'minor_road';
      case 'osm_road_major':
        return 'major_road';
      default:
        return null;
    }
  }

  /// Construye FeatureCollection GeoJSON de la ruta activa y vista previa de dibujo/hover.
  static Map<String, Object?> construirRutaGeoJson(List<LatLng> puntos) {
    if (puntos.length < 2) {
      return {'type': 'FeatureCollection', 'features': <Object?>[]};
    }
    return {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': {'kind': 'active_route'},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              for (final p in puntos) [p.longitude, p.latitude],
            ],
          },
        },
      ],
    };
  }

  static Map<String, Object?> construirPreviewGeoJson({
    List<LatLng>? trazoDibujo,
    List<LatLng>? calleHover,
  }) {
    final features = <Map<String, Object?>>[];
    if (calleHover != null && calleHover.length >= 2) {
      features.add({
        'type': 'Feature',
        'properties': {'kind': 'hover'},
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            for (final p in calleHover) [p.longitude, p.latitude],
          ],
        },
      });
    }
    if (trazoDibujo != null && trazoDibujo.length >= 2) {
      features.add({
        'type': 'Feature',
        'properties': {'kind': 'draft'},
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            for (final p in trazoDibujo) [p.longitude, p.latitude],
          ],
        },
      });
    }
    return {'type': 'FeatureCollection', 'features': features};
  }

  /// Construye FeatureCollection GeoJSON unificado de marcadores GPU (GPS, origen, entregas, ancla, bloqueos).
  static Map<String, Object?> construirMarcadoresGeoJson({
    required Map<int, EsquinaNode> esquinas,
    required int? origenSeleccionado,
    required List<int> entregasSeleccionadas,
    required List<int> ordenEntregas,
    required List<int> inalcanzables,
    required Set<int> esquinasBloqueadas,
    bool modoRepartidor = false,
    List<int> entregasCompletadas = const [],
    bool enRutaRegresoOrigen = false,
    int? origenInicialReparto,
    LatLng? ubicacionGps,
    double? rumboGpsGrados,
    LatLng? anclaNuevaCalle,
    LatLng? puntoResaltado,
  }) {
    final features = <Map<String, Object?>>[];

    void addPoint({
      required LatLng pt,
      required String kind,
      required String label,
      required Color color,
      required double radius,
      int? nodeId,
      double? heading,
      String? iconId,
    }) {
      final hex = '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
      features.add({
        'type': 'Feature',
        'properties': {
          'kind': kind,
          'label': label,
          'color': hex,
          'radius': radius,
          'node_id': ?nodeId,
          'heading': ?heading,
          'icon_id': ?iconId,
        },
        'geometry': {
          'type': 'Point',
          'coordinates': [pt.longitude, pt.latitude],
        },
      });
    }

    if (ubicacionGps != null) {
      addPoint(
        pt: ubicacionGps,
        kind: 'gps',
        label: '',
        color: const Color(0xFF2E7DF6),
        radius: 8.5,
      );
      if (rumboGpsGrados != null && rumboGpsGrados.isFinite) {
        addPoint(
          pt: ubicacionGps,
          kind: 'gps_heading',
          label: '▲',
          color: const Color(0xFF1D4ED8),
          radius: 0.0,
          heading: rumboGpsGrados,
        );
      }
    }

    for (final idBloq in esquinasBloqueadas) {
      final esq = esquinas[idBloq];
      if (esq != null) {
        addPoint(
          pt: esq.posicion,
          kind: 'blocked_corner',
          label: 'X',
          color: const Color(0xFFFF1744),
          radius: 9.0,
          nodeId: idBloq,
        );
      }
    }

    if (anclaNuevaCalle != null) {
      addPoint(
        pt: anclaNuevaCalle,
        kind: 'draft_anchor',
        label: '+',
        color: const Color(0xFF9333EA),
        radius: 9.0,
      );
    }

    if (puntoResaltado != null) {
      addPoint(
        pt: puntoResaltado,
        kind: 'search_pin',
        label: '',
        color: const Color(0xFFF59E0B),
        radius: 9.5,
      );
    }

    final mostrarMultiParada = modoRepartidor || entregasSeleccionadas.length > 1;

    if (origenSeleccionado != null) {
      final orig = esquinas[origenSeleccionado];
      if (orig != null) {
        addPoint(
          pt: orig.posicion,
          kind: 'origin',
          label: mostrarMultiParada ? (enRutaRegresoOrigen ? '✓' : 'O') : '',
          color: const Color(0xFF2E7DF6),
          radius: mostrarMultiParada ? 11.5 : 9.5,
          nodeId: origenSeleccionado,
          iconId: mostrarMultiParada
              ? (enRutaRegresoOrigen
                  ? MapSpriteGenerator.stopDoneSpriteId
                  : MapSpriteGenerator.stopOriginSpriteId)
              : null,
        );
      }
    }

    if (mostrarMultiParada) {
      if (!enRutaRegresoOrigen &&
          origenInicialReparto != null &&
          origenInicialReparto != origenSeleccionado) {
        final baseOrig = esquinas[origenInicialReparto];
        if (baseOrig != null) {
          addPoint(
            pt: baseOrig.posicion,
            kind: 'return_origin',
            label: 'O',
            color: const Color(0xFFF59E0B),
            radius: 10.5,
            nodeId: origenInicialReparto,
            iconId: MapSpriteGenerator.stopReturnSpriteId,
          );
        }
      }
      for (final idDone in entregasCompletadas) {
        if (enRutaRegresoOrigen && idDone == origenSeleccionado) continue;
        final esq = esquinas[idDone];
        if (esq == null) continue;
        addPoint(
          pt: esq.posicion,
          kind: 'delivered',
          label: '✓',
          color: const Color(0xFF475569),
          radius: 9.5,
          nodeId: idDone,
          iconId: MapSpriteGenerator.stopDoneSpriteId,
        );
      }
      for (int i = 0; i < entregasSeleccionadas.length; i++) {
        final id = entregasSeleccionadas[i];
        final esq = esquinas[id];
        if (esq == null) continue;
        final ordenVisita = ordenEntregas.indexOf(id);
        final inalc = inalcanzables.contains(id);
        final esRetornoBase =
            enRutaRegresoOrigen && (origenInicialReparto == null || id == origenInicialReparto);
        if (esRetornoBase) {
          addPoint(
            pt: esq.posicion,
            kind: inalc ? 'unreachable' : 'return_origin',
            label: inalc ? '!' : 'O',
            color: inalc ? const Color(0xFFFF1744) : const Color(0xFFF59E0B),
            radius: 13.0,
            nodeId: id,
            iconId: inalc
                ? MapSpriteGenerator.stopUnreachableSpriteId
                : MapSpriteGenerator.stopReturnSpriteId,
          );
          continue;
        }
        final numOrden = ordenVisita >= 0 ? ordenVisita + 1 : i + 1;
        addPoint(
          pt: esq.posicion,
          kind: inalc ? 'unreachable' : 'delivery',
          label: inalc ? '!' : '$numOrden',
          color: inalc ? const Color(0xFFFF1744) : const Color(0xFF059669),
          radius: 11.5,
          nodeId: id,
          iconId: inalc
              ? MapSpriteGenerator.stopUnreachableSpriteId
              : MapSpriteGenerator.stopNumberSpriteId(numOrden),
        );
      }
    } else if (entregasSeleccionadas.isNotEmpty) {
      // Modo Navegacion Normal A -> B (1 solo destino): destino limpio sin circulos numerados.
      final idDest = ordenEntregas.isNotEmpty ? ordenEntregas.last : entregasSeleccionadas.last;
      final dest = esquinas[idDest];
      if (dest != null) {
        final inalc = inalcanzables.contains(idDest);
        addPoint(
          pt: dest.posicion,
          kind: inalc ? 'unreachable' : 'destination',
          label: inalc ? '!' : '',
          color: inalc ? const Color(0xFFFF1744) : const Color(0xFF10B981),
          radius: 11.0,
          nodeId: idDest,
          iconId: inalc ? MapSpriteGenerator.stopUnreachableSpriteId : null,
        );
      }
    }

    return {'type': 'FeatureCollection', 'features': features};
  }

  /// Construye un GeoJSON de POIs locales (SQLite offline) para la capa interactiva de MapLibre.
  static Map<String, Object?> construirPoisGeoJson(
    List<PoiPlace> pois, {
    int? poiSeleccionadoId,
  }) {
    final features = <Map<String, Object?>>[];
    for (final poi in pois) {
      final selected = poiSeleccionadoId == poi.id;
      features.add({
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [poi.lon, poi.lat],
        },
        'properties': {
          'id': poi.id,
          'name': poi.name,
          'category': poi.category.slug,
          'icon_id': poi.spriteIconId,
          'icon_scale': selected ? 1.25 : 1.0,
          'color': poi.category.colorHex,
          'radius': selected ? 9.5 : (poi.importance >= 4 ? 6.5 : 5.0),
          'selected': selected,
        },
      });
    }
    return {'type': 'FeatureCollection', 'features': features};
  }
}
