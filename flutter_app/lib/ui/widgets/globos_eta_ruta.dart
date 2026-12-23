import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/geo_utils.dart';
import '../../models/modo_transporte.dart';
import '../theme/tema_organic.dart';

class GloboEtaData {
  final String texto;
  final LatLng posicion;
  final bool esActiva;
  final VoidCallback onTap;

  const GloboEtaData({
    required this.texto,
    required this.posicion,
    required this.esActiva,
    required this.onTap,
  });
}

/// Globos flotantes de tiempo (ETA) sobre la ruta principal y alternativa,
/// proyectados con `toScreenLocation` sin reconstruir toda la pantalla.
class GlobosEtaRuta extends StatelessWidget {
  final ValueListenable<int> repaintTick;
  final Offset? Function(LatLng pt) projectToScreen;
  final List<GloboEtaData> globos;
  final Size viewportSize;

  const GlobosEtaRuta({
    super.key,
    required this.repaintTick,
    required this.projectToScreen,
    required this.globos,
    required this.viewportSize,
  });

  static String formatearSegundos(double segs, double metrosFallback, ModoTransporte modo) {
    if (segs > 0) {
      final mins = (segs / 60.0).ceil().clamp(1, 99999);
      if (mins < 60) return '$mins min';
      final h = mins ~/ 60;
      final m = mins % 60;
      return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
    }
    return modo.formatearTiempo(metrosFallback);
  }

  /// Devuelve el punto exacto al 50% de la longitud acumulada (Haversine) de [pts].
  static LatLng puntoMedioPorDistancia(List<LatLng> pts) {
    if (pts.isEmpty) return const LatLng(-15.8385, -70.0219);
    if (pts.length == 1) return pts.first;
    if (pts.length == 2) {
      return LatLng(
        (pts[0].latitude + pts[1].latitude) * 0.5,
        (pts[0].longitude + pts[1].longitude) * 0.5,
      );
    }
    final acum = List<double>.filled(pts.length, 0.0);
    for (int i = 1; i < pts.length; i++) {
      acum[i] = acum[i - 1] + distanciaHaversine(pts[i - 1], pts[i]);
    }
    final total = acum.last;
    if (total <= 1e-6) return pts[pts.length ~/ 2];
    final objetivo = total * 0.5;
    for (int i = 1; i < pts.length; i++) {
      if (acum[i] >= objetivo) {
        final seg = acum[i] - acum[i - 1];
        final t = seg > 1e-6 ? ((objetivo - acum[i - 1]) / seg).clamp(0.0, 1.0) : 0.0;
        return LatLng(
          pts[i - 1].latitude + (pts[i].latitude - pts[i - 1].latitude) * t,
          pts[i - 1].longitude + (pts[i].longitude - pts[i - 1].longitude) * t,
        );
      }
    }
    return pts[pts.length ~/ 2];
  }

  /// Ubica el globo de la ruta alternativa en el tramo donde más diverge de [priPts],
  /// evitando extremos cercanos a origen/destino (12%..88%) y ponderando hacia el centro del desvío.
  static LatLng puntoAnclaAlternativa(List<LatLng> altPts, List<LatLng> priPts) {
    if (altPts.isEmpty) return const LatLng(-15.8385, -70.0219);
    if (altPts.length < 2 || priPts.length < 2) {
      return puntoMedioPorDistancia(altPts);
    }

    final acum = List<double>.filled(altPts.length, 0.0);
    for (int i = 1; i < altPts.length; i++) {
      acum[i] = acum[i - 1] + distanciaHaversine(altPts[i - 1], altPts[i]);
    }
    final total = acum.last;
    if (total <= 1e-6) return puntoMedioPorDistancia(altPts);

    // Remuestrear priPts a máximo 80 puntos para evaluación rápida O(N * 80)
    const int maxSamples = 80;
    final List<LatLng> priSample;
    if (priPts.length <= maxSamples) {
      priSample = priPts;
    } else {
      final step = (priPts.length - 1) / (maxSamples - 1);
      priSample = List<LatLng>.generate(
        maxSamples,
        (i) => priPts[(i * step).round().clamp(0, priPts.length - 1)],
      );
    }

    LatLng? mejor;
    double mejorScore = -1.0;

    void evaluarRango(double minFrac, double maxFrac) {
      for (int i = 0; i < altPts.length; i++) {
        final frac = acum[i] / total;
        if (frac < minFrac || frac > maxFrac) continue;
        double minD = double.infinity;
        final cand = altPts[i];
        for (final p in priSample) {
          final d = distanciaHaversine(cand, p);
          if (d < minD) minD = d;
        }
        final score = minD * (1.0 - 0.5 * (frac - 0.5).abs());
        if (score > mejorScore) {
          mejorScore = score;
          mejor = cand;
        }
      }
    }

    evaluarRango(0.12, 0.88);
    if (mejor == null || mejorScore <= 1e-3) {
      evaluarRango(0.0, 1.0);
    }
    return mejor ?? puntoMedioPorDistancia(altPts);
  }

  @override
  Widget build(BuildContext context) {
    if (globos.isEmpty) return const SizedBox.shrink();
    final p = PaletaOrganic.of(context);

    return ValueListenableBuilder<int>(
      valueListenable: repaintTick,
      builder: (context, _, _) {
        final proyectados = <({GloboEtaData globo, Offset pos})>[];
        for (final g in globos) {
          final pos = projectToScreen(g.posicion);
          if (pos == null) continue;
          if (pos.dx < 12 ||
              pos.dy < 56 ||
              pos.dx > viewportSize.width - 12 ||
              pos.dy > viewportSize.height - 96) {
            continue;
          }
          proyectados.add((globo: g, pos: pos));
        }

        if (proyectados.isEmpty) return const SizedBox.shrink();

        final maxLeft = math.max(8.0, viewportSize.width - 96.0);
        final maxTop = math.max(54.0, viewportSize.height - 120.0);
        final coords = proyectados
            .map((e) => Offset(
                  (e.pos.dx - 38).clamp(8.0, maxLeft),
                  (e.pos.dy - 18).clamp(54.0, maxTop),
                ))
            .toList();

        // Separación anticolisión si dos globos quedan superpuestos en pantalla
        if (coords.length >= 2) {
          for (int i = 0; i < coords.length; i++) {
            for (int j = i + 1; j < coords.length; j++) {
              final dx = (coords[i].dx - coords[j].dx).abs();
              final dy = (coords[i].dy - coords[j].dy).abs();
              if (dx < 62.0 && dy < 30.0) {
                final moverIdx = proyectados[i].globo.esActiva ? j : i;
                final fijoIdx = moverIdx == j ? i : j;
                final haciaArriba = coords[moverIdx].dy <= coords[fijoIdx].dy;
                double nuevoY = haciaArriba ? coords[fijoIdx].dy - 30.0 : coords[fijoIdx].dy + 30.0;
                if (nuevoY < 54.0) nuevoY = coords[fijoIdx].dy + 30.0;
                if (nuevoY > maxTop) nuevoY = coords[fijoIdx].dy - 30.0;
                coords[moverIdx] = Offset(coords[moverIdx].dx, nuevoY.clamp(54.0, maxTop));
              }
            }
          }
        }

        final children = <Widget>[];
        for (int i = 0; i < proyectados.length; i++) {
          final g = proyectados[i].globo;
          final c = coords[i];
          children.add(
            Positioned(
              left: c.dx,
              top: c.dy,
              child: GestureDetector(
                onTap: g.onTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: g.esActiva ? p.acentoRuta : p.superficie,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: g.esActiva ? Colors.white.withValues(alpha: 0.7) : p.divisor,
                      width: 1.2,
                    ),
                    boxShadow: const [
                      BoxShadow(color: Colors.black38, blurRadius: 8, offset: Offset(0, 2)),
                    ],
                  ),
                  child: Text(
                    g.texto,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: g.esActiva ? Colors.white : p.textoPrincipal,
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return Stack(children: children);
      },
    );
  }
}
