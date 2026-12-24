import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:maplibre/maplibre.dart';

/// Generador en memoria (escala 3x con `ui.PictureRecorder` + `Canvas`) de sprites HD
/// para POIs por categoría y flechas direccionales `oneway` en MapLibre.
class MapSpriteGenerator {
  MapSpriteGenerator._();

  static const double pixelRatio = 3.0;

  static const Map<String, ({Color color, IconData icon})> categoriasPoi = {
    'poi_hospital': (color: Color(0xFFEF4444), icon: Icons.local_hospital_rounded),
    'poi_farmacia': (color: Color(0xFFEC4899), icon: Icons.local_pharmacy_rounded),
    'poi_restaurante': (color: Color(0xFFF97316), icon: Icons.restaurant_rounded),
    'poi_mercado': (color: Color(0xFFF59E0B), icon: Icons.storefront_rounded),
    'poi_universidad': (color: Color(0xFF6366F1), icon: Icons.school_rounded),
    'poi_colegio': (color: Color(0xFF2563EB), icon: Icons.menu_book_rounded),
    'poi_banco': (color: Color(0xFF0EA5E9), icon: Icons.account_balance_rounded),
    'poi_grifo': (color: Color(0xFF06B6D4), icon: Icons.local_gas_station_rounded),
    'poi_hotel': (color: Color(0xFF8B5CF6), icon: Icons.hotel_rounded),
    'poi_transporte': (color: Color(0xFF14B8A6), icon: Icons.directions_bus_rounded),
    'poi_parque': (color: Color(0xFF10B981), icon: Icons.park_rounded),
    'poi_policia': (color: Color(0xFF1D4ED8), icon: Icons.local_police_rounded),
    'poi_turismo': (color: Color(0xFFA855F7), icon: Icons.photo_camera_rounded),
    'poi_default': (color: Color(0xFF64748B), icon: Icons.place_rounded),
  };

  static const String arrowSpriteId = 'oneway_arrow';

  static const int maxStopNumberSprite = 30;
  static const String stopOriginSpriteId = 'stop_badge_origin';
  static const String stopReturnSpriteId = 'stop_badge_return';
  static const String stopDoneSpriteId = 'stop_badge_done';
  static const String stopUnreachableSpriteId = 'stop_badge_unreachable';

  static String? stopNumberSpriteId(int numero) =>
      (numero >= 1 && numero <= maxStopNumberSprite) ? 'stop_badge_$numero' : null;

  static Future<Uint8List?> _renderizarInsigniaPng({
    required Color fondo,
    required IconData icono,
    double logicalSize = 26.0,
  }) async {
    final int px = (logicalSize * pixelRatio).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);

    final center = Offset(logicalSize / 2, logicalSize / 2);
    final radius = logicalSize / 2 - 2.0;

    // Sombra sutil
    canvas.drawCircle(
      center.translate(0, 0.8),
      radius,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 1.2),
    );

    // Relleno circular de la categoría
    canvas.drawCircle(center, radius, Paint()..color = fondo);

    // Borde blanco nítido
    canvas.drawCircle(
      center,
      radius - 0.6,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.95)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Ícono centrado usando glifo Material
    final iconSize = logicalSize * 0.52;
    final tp = TextPainter(textDirection: TextDirection.ltr)
      ..text = TextSpan(
        text: String.fromCharCode(icono.codePoint),
        style: TextStyle(
          fontSize: iconSize,
          fontFamily: icono.fontFamily,
          package: icono.fontPackage,
          color: Colors.white,
          height: 1.0,
        ),
      )
      ..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );

    final picture = recorder.endRecording();
    final img = await picture.toImage(px, px);
    picture.dispose();
    try {
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) return null;
      return Uint8List.fromList(
        bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes),
      );
    } finally {
      img.dispose();
    }
  }

  static Future<Uint8List?> _renderizarFlechaOnewayPng({
    double width = 18.0,
    double height = 12.0,
  }) async {
    final int pxW = (width * pixelRatio).ceil();
    final int pxH = (height * pixelRatio).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);

    // Flecha apuntando hacia +X (alineación natural de MapLibre symbol-placement: line)
    final double cy = height / 2.0;
    final path = ui.Path()
      ..moveTo(2.6, cy)
      ..lineTo(width - 4.8, cy)
      ..moveTo(width - 8.0, 2.5)
      ..lineTo(width - 2.6, cy)
      ..lineTo(width - 8.0, height - 2.5);

    // Halo oscuro sutil para contraste en Oscuro, Claro y Satélite
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x990F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.80)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final picture = recorder.endRecording();
    final img = await picture.toImage(pxW, pxH);
    picture.dispose();
    try {
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) return null;
      return Uint8List.fromList(
        bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes),
      );
    } finally {
      img.dispose();
    }
  }

  static Future<Uint8List?> _renderizarInsigniaTextoPng({
    required Color fondo,
    required String texto,
    double logicalSize = 28.0,
  }) async {
    final int px = (logicalSize * pixelRatio).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);

    final center = Offset(logicalSize / 2, logicalSize / 2);
    final radius = logicalSize / 2 - 2.2;

    // Sombra circular sutil para destacar sobre calles y POIs
    canvas.drawCircle(
      center.translate(0, 1.0),
      radius,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.38)
        ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 1.4),
    );

    // Relleno circular
    canvas.drawCircle(center, radius, Paint()..color = fondo);

    // Borde blanco nítido
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );

    final fontSize = texto.length >= 2 ? logicalSize * 0.43 : logicalSize * 0.50;
    final tp = TextPainter(textDirection: TextDirection.ltr)
      ..text = TextSpan(
        text: texto,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          color: Colors.white,
          height: 1.0,
        ),
      )
      ..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );

    final picture = recorder.endRecording();
    final img = await picture.toImage(px, px);
    picture.dispose();
    try {
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) return null;
      return Uint8List.fromList(
        bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes),
      );
    } finally {
      img.dispose();
    }
  }

  static Future<void> registrarTodosEnEstilo(StyleController style) async {
    for (final entry in categoriasPoi.entries) {
      final bytes = await _renderizarInsigniaPng(
        fondo: entry.value.color,
        icono: entry.value.icon,
      );
      if (bytes != null) {
        await style.addImage(entry.key, bytes, pixelRatio: pixelRatio);
      }
    }
    final arrowBytes = await _renderizarFlechaOnewayPng();
    if (arrowBytes != null) {
      await style.addImage(arrowSpriteId, arrowBytes, pixelRatio: pixelRatio);
    }

    final badgesFijos = <({String id, Color color, String texto, double size})>[
      (id: stopOriginSpriteId, color: const Color(0xFF2E7DF6), texto: 'O', size: 28.0),
      (id: stopReturnSpriteId, color: const Color(0xFFF59E0B), texto: 'O', size: 30.0),
      (id: stopDoneSpriteId, color: const Color(0xFF475569), texto: '✓', size: 25.0),
      (id: stopUnreachableSpriteId, color: const Color(0xFFFF1744), texto: '!', size: 28.0),
    ];
    for (final b in badgesFijos) {
      final bytes = await _renderizarInsigniaTextoPng(
        fondo: b.color,
        texto: b.texto,
        logicalSize: b.size,
      );
      if (bytes != null) {
        await style.addImage(b.id, bytes, pixelRatio: pixelRatio);
      }
    }
    for (int n = 1; n <= maxStopNumberSprite; n++) {
      final bytes = await _renderizarInsigniaTextoPng(
        fondo: const Color(0xFF059669),
        texto: '$n',
        logicalSize: 28.0,
      );
      if (bytes != null) {
        await style.addImage('stop_badge_$n', bytes, pixelRatio: pixelRatio);
      }
    }
  }
}
