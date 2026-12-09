import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../ui/theme/tema_organic.dart';

/// Botón circular flotante de brújula real sincronizado en tiempo real con el bearing de MapLibre.
class BotonBrujula extends StatelessWidget {
  final double bearingGrados;
  final VoidCallback onResetNorte;

  const BotonBrujula({
    super.key,
    required this.bearingGrados,
    required this.onResetNorte,
  });

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final rotado = bearingGrados.abs() >= 1.0 && (360.0 - bearingGrados.abs()) >= 1.0;
    final rad = -bearingGrados * math.pi / 180.0;

    return Material(
      color: rotado ? p.superficie : p.botonFlotante.withValues(alpha: 0.92),
      shape: CircleBorder(
        side: BorderSide(
          color: rotado ? p.acentoPrimario : p.divisor,
          width: rotado ? 1.4 : 1.0,
        ),
      ),
      elevation: 4,
      child: InkWell(
        onTap: onResetNorte,
        customBorder: const CircleBorder(),
        child: Tooltip(
          message: 'Orientar al Norte',
          child: SizedBox(
            width: 42,
            height: 42,
            child: Transform.rotate(
              angle: rad,
              child: CustomPaint(
                painter: _BrujulaNeedlePainter(
                  colorSur: p.textoSecundario.withValues(alpha: 0.65),
                  colorCentro: p.textoPrincipal,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrujulaNeedlePainter extends CustomPainter {
  final Color colorSur;
  final Color colorCentro;

  const _BrujulaNeedlePainter({
    required this.colorSur,
    required this.colorCentro,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;

    final norte = Path()
      ..moveTo(cx, cy - 11.5)
      ..lineTo(cx + 4.2, cy)
      ..lineTo(cx - 4.2, cy)
      ..close();
    canvas.drawPath(norte, Paint()..color = const Color(0xFFEF4444));

    final sur = Path()
      ..moveTo(cx, cy + 11.5)
      ..lineTo(cx + 4.2, cy)
      ..lineTo(cx - 4.2, cy)
      ..close();
    canvas.drawPath(sur, Paint()..color = colorSur);

    canvas.drawCircle(Offset(cx, cy), 2.1, Paint()..color = colorCentro);
  }

  @override
  bool shouldRepaint(covariant _BrujulaNeedlePainter oldDelegate) =>
      oldDelegate.colorSur != colorSur || oldDelegate.colorCentro != colorCentro;
}
