import 'dart:io';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../features/pois/poi_image_cache_service.dart';
import '../../features/pois/poi_model.dart';
import '../theme/tema_organic.dart';

/// Tarjeta flotante compacta (estilo callout) anclada encima de un lugar tocado en el mapa.
/// Muestra miniatura real desde caché/Wikimedia solo cuando hay conexión, o un placeholder
/// limpio de su categoría sin bloquear en modo offline.
class PoiCalloutCard extends StatefulWidget {
  final PoiPlace poi;
  final PoiImageCacheService imageCache;
  final ValueNotifier<int> repaintTick;
  final Offset? Function(LatLng point) projectToScreen;
  final Size viewportSize;
  final bool mostrarAgregarParada;
  final VoidCallback onCerrar;
  final VoidCallback onComoLlegar;
  final VoidCallback onIniciar;
  final VoidCallback? onAgregarParada;

  const PoiCalloutCard({
    super.key,
    required this.poi,
    required this.imageCache,
    required this.repaintTick,
    required this.projectToScreen,
    required this.viewportSize,
    this.mostrarAgregarParada = false,
    required this.onCerrar,
    required this.onComoLlegar,
    required this.onIniciar,
    this.onAgregarParada,
  });

  @override
  State<PoiCalloutCard> createState() => _PoiCalloutCardState();
}

class _PoiCalloutCardState extends State<PoiCalloutCard> {
  Future<File?>? _fotoFuture;

  @override
  void initState() {
    super.initState();
    _fotoFuture = widget.imageCache.obtenerMiniatura(widget.poi);
  }

  @override
  void didUpdateWidget(covariant PoiCalloutCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.poi.id != widget.poi.id) {
      _fotoFuture = widget.imageCache.obtenerMiniatura(widget.poi);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    const double cardW = 248.0;
    const double cardH = 224.0;

    return ValueListenableBuilder<int>(
      valueListenable: widget.repaintTick,
      builder: (context, _, _) {
        final raw = widget.projectToScreen(widget.poi.punto);
        final pos = raw ?? Offset(widget.viewportSize.width * 0.5, widget.viewportSize.height * 0.45);
        final left = (pos.dx - cardW / 2).clamp(
          12.0,
          (widget.viewportSize.width - cardW - 12.0).clamp(12.0, double.infinity),
        );
        final top = (pos.dy - cardH - 18.0).clamp(
          74.0,
          (widget.viewportSize.height - cardH - 120.0).clamp(74.0, double.infinity),
        );

        return Positioned(
          left: left,
          top: top,
          width: cardW,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: p.fondoHoja,
                elevation: 10,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: p.divisor, width: 1),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 92,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            FutureBuilder<File?>(
                              future: _fotoFuture,
                              builder: (context, snap) {
                                final file = snap.data;
                                if (file != null && file.existsSync()) {
                                  return Image.file(
                                    file,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => _buildPlaceholder(),
                                  );
                                }
                                return _buildPlaceholder();
                              },
                            ),
                            Positioned(
                              top: 6,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: widget.poi.category.color.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  widget.poi.category.etiqueta,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 4,
                              right: 4,
                              child: Material(
                                color: Colors.black54,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  key: const Key('poi_callout_close'),
                                  customBorder: const CircleBorder(),
                                  onTap: widget.onCerrar,
                                  child: const Padding(
                                    padding: EdgeInsets.all(4),
                                    child: Icon(Icons.close_rounded, color: Colors.white, size: 16),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.poi.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.textoPrincipal,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                height: 1.15,
                              ),
                            ),
                            if (widget.poi.address.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                widget.poi.address,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.textoSecundario, fontSize: 11),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    key: const Key('poi_callout_como_llegar'),
                                    onPressed: widget.onComoLlegar,
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(vertical: 6),
                                      visualDensity: VisualDensity.compact,
                                      side: BorderSide(color: p.acentoPrimario),
                                      foregroundColor: p.acentoPrimario,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    child: const Text(
                                      'Cómo llegar',
                                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: ElevatedButton.icon(
                                    key: const Key('poi_callout_iniciar'),
                                    onPressed: widget.onIniciar,
                                    icon: const Icon(Icons.navigation_rounded, size: 14),
                                    label: const Text(
                                      'Iniciar',
                                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(vertical: 6),
                                      visualDensity: VisualDensity.compact,
                                      elevation: 0,
                                      backgroundColor: p.acentoRuta,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (widget.mostrarAgregarParada && widget.onAgregarParada != null) ...[
                              const SizedBox(height: 6),
                              SizedBox(
                                width: double.infinity,
                                child: TextButton.icon(
                                  key: const Key('poi_callout_add_stop'),
                                  onPressed: widget.onAgregarParada,
                                  icon: const Icon(Icons.add_location_alt_outlined, size: 15),
                                  label: const Text(
                                    '+ Agregar parada',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                                  ),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              CustomPaint(
                size: const Size(18, 9),
                painter: _TrianguloCalloutPainter(fillColor: p.fondoHoja, borderColor: p.divisor),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPlaceholder() {
    final c = widget.poi.category.color;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.withValues(alpha: 0.85), c.withValues(alpha: 0.45)],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(widget.poi.category.icono, size: 36, color: Colors.white.withValues(alpha: 0.92)),
    );
  }
}

class _TrianguloCalloutPainter extends CustomPainter {
  final Color fillColor;
  final Color borderColor;

  const _TrianguloCalloutPainter({
    required this.fillColor,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = fillColor);
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _TrianguloCalloutPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor || oldDelegate.borderColor != borderColor;
}
