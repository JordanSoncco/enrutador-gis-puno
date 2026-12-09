import 'dart:convert';
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/calle_edge.dart';

/// Caja delimitadora geografica pura en Dart (reemplaza `LatLngBounds` de `flutter_map`).
class GeoBounds {
  final double south;
  final double west;
  final double north;
  final double east;

  const GeoBounds({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  static const GeoBounds punoRegion = GeoBounds(
    south: -17.4000,
    west: -71.2000,
    north: -12.9000,
    east: -68.7000,
  );

  static const GeoBounds peru = GeoBounds(
    south: -18.8000,
    west: -81.8000,
    north: 0.5000,
    east: -68.2000,
  );

  LatLng get center => LatLng((south + north) * 0.5, (west + east) * 0.5);

  bool contains(LatLng pt) =>
      pt.latitude >= south &&
      pt.latitude <= north &&
      pt.longitude >= west &&
      pt.longitude <= east;

  static GeoBounds? fromPoints(Iterable<LatLng> points) {
    final it = points.iterator;
    if (!it.moveNext()) return null;
    double s = it.current.latitude;
    double n = s;
    double w = it.current.longitude;
    double e = w;
    while (it.moveNext()) {
      final p = it.current;
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
    }
    return GeoBounds(south: s, west: w, north: n, east: e);
  }
}

/// Resultado de proyectar un punto sobre una polilínea.
class ProyeccionSegmento {
  /// Punto de la polilínea más cercano al punto original.
  final LatLng punto;

  /// Índice del tramo (pts[indiceTramo] -> pts[indiceTramo + 1]).
  final int indiceTramo;

  /// Distancia en metros entre el punto original y su proyección.
  final double distanciaMetros;

  /// Metros acumulados desde el inicio de la polilínea hasta la proyección.
  final double metrosDesdeInicio;

  /// Longitud total de la polilínea en metros.
  final double metrosTotales;

  const ProyeccionSegmento({
    required this.punto,
    required this.indiceTramo,
    required this.distanciaMetros,
    required this.metrosDesdeInicio,
    required this.metrosTotales,
  });

  /// Posición relativa 0..1 a lo largo de la polilínea.
  double get fraccion =>
      metrosTotales <= 0 ? 0.0 : (metrosDesdeInicio / metrosTotales).clamp(0.0, 1.0);
}

double distanciaHaversine(LatLng a, LatLng b) {
  const double r = 6371000.0;
  const double rad = math.pi / 180.0;
  final dLat = (b.latitude - a.latitude) * rad;
  final dLon = (b.longitude - a.longitude) * rad;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(a.latitude * rad) *
          math.cos(b.latitude * rad) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return 2.0 * r * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
}

/// Longitud total en metros de una polilínea.
double longitudPolilineaMetros(List<LatLng> pts) {
  double total = 0.0;
  for (int i = 0; i + 1 < pts.length; i++) {
    total += distanciaHaversine(pts[i], pts[i + 1]);
  }
  return total;
}

/// Metros por píxel de pantalla (proyección Web Mercator, tiles de 256 px).
double metrosPorPixel(double latitud, double zoom) {
  return 156543.03392 * math.cos(latitud * math.pi / 180.0) / math.pow(2, zoom);
}

/// Proyecta [p] sobre el segmento AB. Devuelve (t, punto proyectado, distancia m).
({double t, LatLng punto, double metros}) _proyectarEnSegmento(LatLng p, LatLng a, LatLng b) {
  final cosLat = math.cos(p.latitude * math.pi / 180.0);
  const double mPorGradoLat = 111320.0;
  final double mPorGradoLon = 111320.0 * cosLat;

  final px = (p.longitude - a.longitude) * mPorGradoLon;
  final py = (p.latitude - a.latitude) * mPorGradoLat;
  final bx = (b.longitude - a.longitude) * mPorGradoLon;
  final by = (b.latitude - a.latitude) * mPorGradoLat;

  final segLenSq = bx * bx + by * by;
  if (segLenSq <= 1e-6) {
    return (t: 0.0, punto: a, metros: math.sqrt(px * px + py * py));
  }
  final t = ((px * bx + py * by) / segLenSq).clamp(0.0, 1.0);
  final dx = px - t * bx;
  final dy = py - t * by;
  final punto = LatLng(
    a.latitude + (b.latitude - a.latitude) * t,
    a.longitude + (b.longitude - a.longitude) * t,
  );
  return (t: t, punto: punto, metros: math.sqrt(dx * dx + dy * dy));
}

/// Distancia mínima en metros desde un punto P a un segmento geográfico AB.
double distanciaPuntoASegmentoMetros(LatLng p, LatLng a, LatLng b) {
  return _proyectarEnSegmento(p, a, b).metros;
}

/// Proyecta [p] sobre la polilínea [pts] y devuelve el punto más cercano.
ProyeccionSegmento? proyectarPuntoEnPolilinea(LatLng p, List<LatLng> pts) {
  if (pts.length < 2) return null;
  double mejorDist = double.infinity;
  int mejorTramo = 0;
  double mejorT = 0.0;
  LatLng mejorPunto = pts.first;

  for (int i = 0; i + 1 < pts.length; i++) {
    final r = _proyectarEnSegmento(p, pts[i], pts[i + 1]);
    if (r.metros < mejorDist) {
      mejorDist = r.metros;
      mejorTramo = i;
      mejorT = r.t;
      mejorPunto = r.punto;
    }
  }

  double acumulado = 0.0;
  for (int i = 0; i < mejorTramo; i++) {
    acumulado += distanciaHaversine(pts[i], pts[i + 1]);
  }
  acumulado += distanciaHaversine(pts[mejorTramo], pts[mejorTramo + 1]) * mejorT;

  return ProyeccionSegmento(
    punto: mejorPunto,
    indiceTramo: mejorTramo,
    distanciaMetros: mejorDist,
    metrosDesdeInicio: acumulado,
    metrosTotales: longitudPolilineaMetros(pts),
  );
}

/// Sub-trazo de [pts] entre dos proyecciones [a] y [b] (en cualquier orden).
/// El resultado va de la proyección con menor recorrido a la de mayor recorrido.
List<LatLng> cortarPolilinea(
  List<LatLng> pts,
  ProyeccionSegmento a,
  ProyeccionSegmento b,
) {
  final ini = a.metrosDesdeInicio <= b.metrosDesdeInicio ? a : b;
  final fin = identical(ini, a) ? b : a;

  final resultado = <LatLng>[ini.punto];
  for (int i = ini.indiceTramo + 1; i <= fin.indiceTramo; i++) {
    resultado.add(pts[i]);
  }
  resultado.add(fin.punto);

  // Elimina duplicados consecutivos (proyecciones sobre un vértice).
  final limpio = <LatLng>[];
  for (final pt in resultado) {
    if (limpio.isEmpty ||
        limpio.last.latitude != pt.latitude ||
        limpio.last.longitude != pt.longitude) {
      limpio.add(pt);
    }
  }
  if (limpio.length < 2) return [ini.punto, fin.punto];
  return limpio;
}

/// Devuelve la primera calle bajo el segmento AB si éste se solapa con calles
/// existentes (>= [ratioMinimo] de las muestras a menos de [tolM] metros).
/// Devuelve null si el trazo es libre.
CalleEdge? calleSolapadaPorSegmento(
  LatLng a,
  LatLng b,
  Iterable<CalleEdge> calles,
  List<LatLng> Function(CalleEdge) geometria, {
  double tolM = 6.0,
  double pasoM = 5.0,
  double ratioMinimo = 0.7,
  double margenExtremosM = 3.0,
}) {
  final largo = distanciaHaversine(a, b);
  if (largo <= 0) return null;

  final muestras = <LatLng>[];
  final n = math.max(2, (largo / pasoM).ceil());
  for (int i = 0; i <= n; i++) {
    final t = i / n;
    muestras.add(LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    ));
  }
  // Se descartan las muestras muy cercanas a los extremos (empalmes legítimos).
  final interiores = muestras.where((m) {
    return distanciaHaversine(m, a) > margenExtremosM &&
        distanciaHaversine(m, b) > margenExtremosM;
  }).toList();
  if (interiores.isEmpty) return null;

  // Prefiltro por caja envolvente.
  const double margenGrados = 0.0004;
  final minLat = math.min(a.latitude, b.latitude) - margenGrados;
  final maxLat = math.max(a.latitude, b.latitude) + margenGrados;
  final minLon = math.min(a.longitude, b.longitude) - margenGrados;
  final maxLon = math.max(a.longitude, b.longitude) + margenGrados;

  final conteo = <CalleEdge, int>{};
  int cubiertas = 0;
  final candidatas = <CalleEdge>[];
  for (final c in calles) {
    final pts = geometria(c);
    if (pts.length < 2) continue;
    bool cerca = false;
    for (final pt in pts) {
      if (pt.latitude >= minLat &&
          pt.latitude <= maxLat &&
          pt.longitude >= minLon &&
          pt.longitude <= maxLon) {
        cerca = true;
        break;
      }
    }
    if (!cerca) {
      // Un tramo largo puede cruzar la caja sin tener vértices dentro.
      for (int i = 0; i + 1 < pts.length && !cerca; i++) {
        cerca = _segmentoCruzaCaja(pts[i], pts[i + 1], minLat, maxLat, minLon, maxLon);
      }
    }
    if (cerca) candidatas.add(c);
  }
  if (candidatas.isEmpty) return null;

  for (final m in interiores) {
    CalleEdge? cubridora;
    for (final c in candidatas) {
      final pts = geometria(c);
      for (int i = 0; i + 1 < pts.length; i++) {
        if (distanciaPuntoASegmentoMetros(m, pts[i], pts[i + 1]) < tolM) {
          cubridora = c;
          break;
        }
      }
      if (cubridora != null) break;
    }
    if (cubridora != null) {
      cubiertas++;
      conteo[cubridora] = (conteo[cubridora] ?? 0) + 1;
    }
  }

  if (cubiertas / interiores.length < ratioMinimo) return null;
  CalleEdge? mejor;
  int mejorN = -1;
  conteo.forEach((c, n) {
    if (n > mejorN) {
      mejorN = n;
      mejor = c;
    }
  });
  return mejor;
}

bool _segmentoCruzaCaja(
  LatLng p,
  LatLng q,
  double minLat,
  double maxLat,
  double minLon,
  double maxLon,
) {
  // Cajas muy pequeñas: basta con comprobar si la caja de AB se intersecta.
  final sMinLat = math.min(p.latitude, q.latitude);
  final sMaxLat = math.max(p.latitude, q.latitude);
  final sMinLon = math.min(p.longitude, q.longitude);
  final sMaxLon = math.max(p.longitude, q.longitude);
  return sMaxLat >= minLat && sMinLat <= maxLat && sMaxLon >= minLon && sMinLon <= maxLon;
}

/// Parsea anillos exteriores/interiores desde cualquier GeoJSON (Polygon, MultiPolygon, Feature o FeatureCollection).
List<List<List<LatLng>>> extraerPoligonosGeoJson(String jsonStr) {
  final poligonos = <List<List<LatLng>>>[];
  if (jsonStr.trim().isEmpty) return poligonos;
  final decoded = jsonDecode(jsonStr);

  void procesarGeometria(dynamic geom) {
    if (geom is! Map) return;
    final tipo = geom['type'];
    final coords = geom['coordinates'];
    if (tipo == 'Polygon' && coords is List) {
      poligonos.add(_parsearAnillos(coords));
    } else if (tipo == 'MultiPolygon' && coords is List) {
      for (final p in coords) {
        if (p is List) poligonos.add(_parsearAnillos(p));
      }
    }
  }

  if (decoded is Map) {
    final tipo = decoded['type'];
    if (tipo == 'FeatureCollection') {
      final feats = decoded['features'];
      if (feats is List) {
        for (final f in feats) {
          if (f is Map) procesarGeometria(f['geometry']);
        }
      }
    } else if (tipo == 'Feature') {
      procesarGeometria(decoded['geometry']);
    } else {
      procesarGeometria(decoded);
    }
  }
  return poligonos;
}

List<List<LatLng>> _parsearAnillos(List coords) {
  final anillos = <List<LatLng>>[];
  for (final ring in coords) {
    if (ring is! List) continue;
    final pts = <LatLng>[];
    for (final c in ring) {
      if (c is List && c.length >= 2) {
        final lon = (c[0] as num).toDouble();
        final lat = (c[1] as num).toDouble();
        pts.add(LatLng(lat, lon));
      }
    }
    if (pts.length >= 3) anillos.add(pts);
  }
  return anillos;
}

/// Prueba ray-casting exacta punto-en-polígono (incluye huecos interiores GeoJSON).
bool puntoEnPoligonos(LatLng pt, List<List<List<LatLng>>> poligonos) {
  for (final poly in poligonos) {
    if (poly.isEmpty) continue;
    if (!_puntoEnAnillo(pt, poly.first)) continue;
    bool enHueco = false;
    for (int i = 1; i < poly.length; i++) {
      if (_puntoEnAnillo(pt, poly[i])) {
        enHueco = true;
        break;
      }
    }
    if (!enHueco) return true;
  }
  return false;
}

bool _puntoEnAnillo(LatLng pt, List<LatLng> ring) {
  bool inside = false;
  final n = ring.length;
  for (int i = 0, j = n - 1; i < n; j = i++) {
    final yi = ring[i].latitude;
    final xi = ring[i].longitude;
    final yj = ring[j].latitude;
    final xj = ring[j].longitude;
    final intersecta = ((yi > pt.latitude) != (yj > pt.latitude)) &&
        (pt.longitude < (xj - xi) * (pt.latitude - yi) / ((yj - yi) == 0 ? 1e-12 : (yj - yi)) + xi);
    if (intersecta) inside = !inside;
  }
  return inside;
}
