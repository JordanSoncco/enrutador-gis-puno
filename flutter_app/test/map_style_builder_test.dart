import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/core/servicio_ubicacion.dart';
import 'package:flutter_app/map/map_style_builder.dart';
import 'package:flutter_app/models/esquina_node.dart';

void main() {
  test('construirUrlPmtiles normaliza rutas Windows y POSIX a pmtiles://file:///', () {
    expect(
      MapStyleBuilder.construirUrlPmtiles(r'C:\Users\Jordan\puno_base.pmtiles'),
      'pmtiles://file:///C:/Users/Jordan/puno_base.pmtiles',
    );
    expect(
      MapStyleBuilder.construirUrlPmtiles('/data/user/0/app/puno_base.pmtiles'),
      'pmtiles://file:///data/user/0/app/puno_base.pmtiles',
    );
  });

  test('construirFiltroSupresionOsm apaga calles OSM dentro de polígono catastral', () {
    final sinCatastro = MapStyleBuilder.construirFiltroSupresionOsm('minor_road', null);
    expect(sinCatastro, ['==', ['get', 'kind'], 'minor_road']);

    final polygon = {
      'type': 'Polygon',
      'coordinates': [
        [
          [-70.03, -15.84],
          [-70.02, -15.84],
          [-70.02, -15.83],
          [-70.03, -15.84],
        ],
      ],
    };
    final conCatastro = MapStyleBuilder.construirFiltroSupresionOsm('minor_road', polygon);
    expect(conCatastro[0], 'all');
    expect(conCatastro[2], ['!', ['within', polygon]]);
  });

  test('construirRutaGeoJson y construirMarcadoresGeoJson generan GeoJSON válido', () {
    final ruta = MapStyleBuilder.construirRutaGeoJson(const [
      LatLng(-15.825, -70.017),
      LatLng(-15.840, -70.021),
    ]);
    expect(ruta['type'], 'FeatureCollection');
    final rFeatures = ruta['features'] as List;
    expect(rFeatures.length, 1);

    final esquinas = {
      1: const EsquinaNode(id: 1, nombre: 'UNAP', posicion: LatLng(-15.825, -70.017)),
      2: const EsquinaNode(id: 2, nombre: 'Plaza', posicion: LatLng(-15.840, -70.021)),
    };
    final markers = MapStyleBuilder.construirMarcadoresGeoJson(
      esquinas: esquinas,
      origenSeleccionado: 1,
      entregasSeleccionadas: [2],
      ordenEntregas: [2],
      inalcanzables: const [],
      esquinasBloqueadas: const {},
    );
    final mFeatures = markers['features'] as List;
    expect(mFeatures.length, 2);
  });

  test('estilos vectoriales oscuro, claro y satelite incluyen capas symbol de calles y omiten pois_label duplicado', () {
    for (final path in const [
      'assets/styles/puno_vector_dark.json',
      'assets/styles/puno_vector_light.json',
    ]) {
      final raw = File(path).readAsStringSync();
      final jsonStyle = jsonDecode(raw) as Map<String, dynamic>;
      final layers = (jsonStyle['layers'] as List).cast<Map<String, dynamic>>();
      final byId = {for (final l in layers) l['id'] as String: l};

      for (final id in const ['osm_road_major_label', 'osm_road_minor_label']) {
        final layer = byId[id];
        expect(layer, isNotNull, reason: 'Falta $id en $path');
        expect(layer!['type'], 'symbol');
        expect(layer['source-layer'], 'roads');
        final layout = layer['layout'] as Map<String, dynamic>;
        expect(layout['symbol-placement'], 'line');
      }

      expect(byId['pois_label'], isNull);
      expect(byId['peru_dept_borders'], isNotNull);
      expect(byId['peru_dept_labels'], isNotNull);
      expect(byId['osm_road_major_casing'], isNotNull);
      expect(byId['osm_road_highway_casing'], isNotNull);
    }

    final satJson =
        jsonDecode(File('assets/styles/puno_vector_satellite.json').readAsStringSync())
            as Map<String, dynamic>;
    final satLayers = (satJson['layers'] as List).cast<Map<String, dynamic>>();
    expect(satLayers.any((l) => l['id'] == 'pois_label'), isFalse);
  });

  test('ServicioUbicacion valida poligono real de Puno vs ciudades fuera de Puno', () {
    final raw = File('assets/data/puno_region.geojson').readAsStringSync();
    final polys = extraerPoligonosGeoJson(raw);
    expect(polys, isNotEmpty);
    ServicioUbicacion.fijarPoligonoPunoPrueba(polys);
    addTearDown(() => ServicioUbicacion.fijarPoligonoPunoPrueba(null));

    expect(ServicioUbicacion.estaEnRegionPuno(const LatLng(-15.8385, -70.0219)), isTrue); // Puno ciudad
    expect(ServicioUbicacion.estaEnRegionPuno(const LatLng(-15.4900, -70.1300)), isTrue); // Juliaca
    expect(ServicioUbicacion.estaEnRegionPuno(const LatLng(-12.0464, -77.0428)), isFalse); // Lima
    expect(ServicioUbicacion.estaEnRegionPuno(const LatLng(-16.4090, -71.5375)), isFalse); // Arequipa
    expect(ServicioUbicacion.estaEnRegionPuno(const LatLng(-13.5319, -71.9675)), isFalse); // Cusco
  });
}
