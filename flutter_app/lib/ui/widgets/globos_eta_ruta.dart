import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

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
      final mins = (segs / 60.0).ceil().clamp(1, 999);
      if (mins < 60) return '$mins min';
      final h = mins ~/ 60;
      final m = mins % 60;
      return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
    }
    return modo.formatearTiempo(metrosFallback);
  }

  @override
  Widget build(BuildContext context) {
    if (globos.isEmpty) return const SizedBox.shrink();
    final p = PaletaOrganic.of(context);

    return ValueListenableBuilder<int>(
      valueListenable: repaintTick,
      builder: (context, _, _) {
        final children = <Widget>[];
        for (final g in globos) {
          final pos = projectToScreen(g.posicion);
          if (pos == null) continue;
          if (pos.dx < 12 ||
              pos.dy < 56 ||
              pos.dx > viewportSize.width - 12 ||
              pos.dy > viewportSize.height - 96) {
            continue;
          }
          children.add(
            Positioned(
              left: (pos.dx - 38).clamp(8.0, viewportSize.width - 96.0),
              top: (pos.dy - 18).clamp(54.0, viewportSize.height - 120.0),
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
