import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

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

  test('estilos vectoriales oscuro y claro incluyen capas symbol de calles y POIs', () {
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

      expect(byId['pois_label'], isNotNull);
    }
  });
}
