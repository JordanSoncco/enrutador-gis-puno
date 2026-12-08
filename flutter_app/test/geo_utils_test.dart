import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/models/calle_edge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  // Calle recta de ~222 m hacia el este en Puno (0.002° de longitud ≈ 214 m a -15.84°)
  const a = LatLng(-15.8400, -70.0240);
  const b = LatLng(-15.8400, -70.0220);

  test('metrosPorPixel en z15 ≈ 4.2-4.6 m/px a la latitud de Puno', () {
    final m = metrosPorPixel(-15.84, 15);
    expect(m, inInclusiveRange(4.0, 4.7));
  });

  test('proyección en medio de un segmento', () {
    final p = proyectarPuntoEnPolilinea(const LatLng(-15.8401, -70.0230), [a, b])!;
    expect(p.indiceTramo, 0);
    expect(p.fraccion, closeTo(0.5, 0.01));
    expect(p.distanciaMetros, closeTo(11.0, 1.5));
    expect(p.punto.latitude, closeTo(-15.8400, 1e-6));
  });

  test('proyección fuera del extremo se recorta al vértice', () {
    final p = proyectarPuntoEnPolilinea(const LatLng(-15.8400, -70.0260), [a, b])!;
    expect(p.fraccion, 0.0);
    expect(p.punto.longitude, closeTo(a.longitude, 1e-9));
  });

  test('proyección elige el tramo correcto en una polilínea quebrada', () {
    const c = LatLng(-15.8410, -70.0220);
    final p = proyectarPuntoEnPolilinea(const LatLng(-15.8405, -70.0219), [a, b, c])!;
    expect(p.indiceTramo, 1);
    expect(p.metrosDesdeInicio, greaterThan(distanciaHaversine(a, b)));
  });

  test('cortarPolilinea devuelve el sub-trazo entre dos proyecciones', () {
    const c = LatLng(-15.8410, -70.0220);
    final pts = [a, b, c];
    final p1 = proyectarPuntoEnPolilinea(const LatLng(-15.8400, -70.0230), pts)!;
    final p2 = proyectarPuntoEnPolilinea(const LatLng(-15.8405, -70.0220), pts)!;
    final sub = cortarPolilinea(pts, p2, p1); // orden invertido a propósito
    expect(sub.first.longitude, closeTo(-70.0230, 1e-6));
    expect(sub.length, 3); // p1, vértice b, p2
    expect(sub[1].latitude, b.latitude);
    expect(longitudPolilineaMetros(sub),
        closeTo(p2.metrosDesdeInicio - p1.metrosDesdeInicio, 0.5));
  });

  group('calleSolapadaPorSegmento', () {
    final existente = CalleEdge(
      origen: 1,
      destino: 2,
      metros: distanciaHaversine(a, b),
      nombreJiron: 'Jr. Prueba',
      geometria: const [a, b],
    );
    List<LatLng> geom(CalleEdge c) => c.geometria;

    test('segmento colineal con una calle existente se detecta', () {
      final r = calleSolapadaPorSegmento(
        const LatLng(-15.84001, -70.0237),
        const LatLng(-15.84001, -70.0223),
        [existente],
        geom,
      );
      expect(r?.nombreJiron, 'Jr. Prueba');
    });

    test('segmento perpendicular que solo cruza no se considera solapado', () {
      final r = calleSolapadaPorSegmento(
        const LatLng(-15.8390, -70.0230),
        const LatLng(-15.8410, -70.0230),
        [existente],
        geom,
      );
      expect(r, isNull);
    });

    test('segmento lejano es libre', () {
      final r = calleSolapadaPorSegmento(
        const LatLng(-15.8500, -70.0230),
        const LatLng(-15.8500, -70.0210),
        [existente],
        geom,
      );
      expect(r, isNull);
    });
  });
}
