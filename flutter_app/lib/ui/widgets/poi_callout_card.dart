import 'dart:io';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../features/pois/poi_image_cache_service.dart';
import '../../features/pois/poi_model.dart';
import '../theme/tema_organic.dart';

/// Tarjeta flotante compacta anclada exactamente encima de la coordenada proyectada
/// (`toScreenLocation`) del lugar seleccionado. Si el punto sale fuera del viewport
/// visible seguro, se oculta suavemente en lugar de quedarse flotando en pantalla.
class PoiCalloutCard extends StatefulWidget {
  final PoiPlace poi;
  final PoiImageCacheService imageCache;
  final ValueNotifier<int>? repaintTick;
  final Offset? Function(LatLng point) projectToScreen;
  final Size viewportSize;
  final double bottomSafeMargin;
  final bool mostrarAgregarParada;
  final VoidCallback onCerrar;
  final VoidCallback onComoLlegar;
  final VoidCallback onIniciar;
  final VoidCallback? onAgregarParada;

  const PoiCalloutCard({
    super.key,
    required this.poi,
    required this.imageCache,
    this.repaintTick,
    required this.projectToScreen,
    required this.viewportSize,
    this.bottomSafeMargin = 96.0,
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
    _prepararFoto();
  }

  @override
  void didUpdateWidget(covariant PoiCalloutCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.poi.id != widget.poi.id || oldWidget.poi.name != widget.poi.name) {
      _prepararFoto();
    }
  }

  void _prepararFoto() {
    if (widget.imageCache.puedeTenerFoto(widget.poi)) {
      _fotoFuture = widget.imageCache.obtenerMiniatura(widget.poi);
    } else {
      _fotoFuture = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.repaintTick != null) {
      return ValueListenableBuilder<int>(
        valueListenable: widget.repaintTick!,
        builder: (context, _, _) => _buildAnclado(context),
      );
    }
    return _buildAnclado(context);
  }

  Widget _buildAnclado(BuildContext context) {
    final raw = widget.projectToScreen(widget.poi.punto);
    final w = widget.viewportSize.width;
    final h = widget.viewportSize.height;

    // Ocultar suavemente si la coordenada sale fuera del viewport visible o invadiria
    // controles superiores o la barra inferior / atribucion © OpenStreetMap.
    if (raw == null ||
        !raw.dx.isFinite ||
        !raw.dy.isFinite ||
        raw.dx < 6.0 ||
        raw.dx > w - 6.0 ||
        raw.dy < 86.0 ||
        raw.dy > h - widget.bottomSafeMargin) {
      return const SizedBox.shrink();
    }

    const double cardW = 248.0;
    final double maxLeft = (w - cardW - 12.0).clamp(12.0, double.infinity);
    final double left = (raw.dx - cardW / 2).clamp(12.0, maxLeft);
    final double pointerDx = (raw.dx - left).clamp(18.0, cardW - 18.0);
    final double bottom = (h - raw.dy + 14.0).clamp(widget.bottomSafeMargin, double.infinity);

    return Positioned(
      left: left,
      bottom: bottom,
      width: cardW,
      child: _buildTarjeta(context, cardW, pointerDx),
    );
  }

  Widget _buildTarjeta(BuildContext context, double cardW, double pointerDx) {
    final p = PaletaOrganic.of(context);
    final catColor = widget.poi.category.color;
    final memCached = widget.imageCache.obtenerEnMemoria(widget.poi);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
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
                if (_fotoFuture != null)
                  FutureBuilder<File?>(
                    future: _fotoFuture,
                    initialData: memCached,
                    builder: (context, snap) {
                      final file = snap.data;
                      if (file != null && file.existsSync()) {
                        return SizedBox(
                          height: 92,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.file(
                                file,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Container(height: 5, color: catColor),
                              ),
                              Positioned(
                                top: 6,
                                left: 8,
                                child: _buildBadgeCategoria(catColor),
                              ),
                              Positioned(
                                top: 4,
                                right: 4,
                                child: _buildCloseBtn(darkBg: true, p: p),
                              ),
                            ],
                          ),
                        );
                      }
                      return _buildCabeceraCompacta(catColor, p);
                    },
                  )
                else
                  _buildCabeceraCompacta(catColor, p),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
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
                      const SizedBox(height: 9),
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
        Padding(
          padding: EdgeInsets.only(left: pointerDx - 9.0),
          child: CustomPaint(
            size: const Size(18, 9),
            painter: _TrianguloCalloutPainter(fillColor: p.fondoHoja, borderColor: p.divisor),
          ),
        ),
      ],
    );
  }

  Widget _buildCabeceraCompacta(Color catColor, PaletaOrganic p) {
    Color acento = catColor;
    IconData icono = widget.poi.iconoVisible;
    String etiqueta = widget.poi.etiquetaVisible;

    if (widget.poi.esInspeccionLibre) {
      switch (widget.poi.subcategory) {
        case 'jiron_resaltado':
          acento = const Color(0xFFF59E0B);
          icono = Icons.add_road_rounded;
          etiqueta = 'Jirón / Avenida';
          break;
        case 'jiron_bloqueado':
          acento = const Color(0xFFEF4444);
          icono = Icons.remove_road_rounded;
          etiqueta = 'Vía cerrada';
          break;
        case 'cadastre_resaltado':
          acento = p.violetaCatastro;
          icono = Icons.qr_code_2_rounded;
          etiqueta = 'Código Catastral';
          break;
        case 'ciudad_resaltada':
          acento = p.acentoPrimario;
          icono = Icons.location_city_rounded;
          etiqueta = 'Ciudad / Lugar';
          break;
        default:
          icono = Icons.alt_route_rounded;
          etiqueta = 'Vía / Punto';
          break;
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(height: 5, color: acento),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
          child: Row(
            children: [
              CircleAvatar(
                radius: 13,
                backgroundColor: acento.withValues(alpha: 0.16),
                child: Icon(
                  icono,
                  size: 15,
                  color: acento,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  etiqueta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: acento,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              _buildCloseBtn(darkBg: false, p: p),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBadgeCategoria(Color catColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: catColor.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        widget.poi.etiquetaVisible,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildCloseBtn({required bool darkBg, required PaletaOrganic p}) {
    return Material(
      color: darkBg ? Colors.black54 : p.superficieElevada,
      shape: const CircleBorder(),
      child: InkWell(
        key: const Key('poi_callout_close'),
        customBorder: const CircleBorder(),
        onTap: widget.onCerrar,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            Icons.close_rounded,
            color: darkBg ? Colors.white : p.textoSecundario,
            size: 16,
          ),
        ),
      ),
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
