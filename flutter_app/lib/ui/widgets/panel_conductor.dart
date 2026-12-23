import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/esquina_node.dart';
import '../../models/modo_transporte.dart';
import '../../models/ruta_resultado.dart';
import '../theme/tema_organic.dart';

enum ModoClicConductor {
  fijarOrigen,
  agregarEntrega,
}

class PanelConductor extends StatefulWidget {
  final Map<int, EsquinaNode> esquinas;
  final int? origenSeleccionado;
  final List<int> entregasSeleccionadas;
  final RutaResultado rutaResultado;
  final ModoTransporte modoTransporte;
  final ValueChanged<ModoTransporte> onModoTransporteChanged;
  final ModoClicConductor modoClic;
  final ValueChanged<ModoClicConductor> onModoClicChanged;
  final ValueChanged<int> onEliminarEntrega;
  final VoidCallback onLimpiarRuta;
  final VoidCallback onAbrirAgregarParada;
  final VoidCallback onAbrirMenuDemostracion;
  final ValueChanged<EsquinaNode> onCentrarEnNodo;
  final void Function(int oldIndex, int newIndex) onReordenarParadas;
  final VoidCallback? onUsarMiUbicacionComoOrigen;
  final bool navegacionActiva;
  final bool modoRepartidor;
  final bool enRutaRegresoOrigen;
  final ValueChanged<bool>? onModoRepartidorChanged;
  final List<int> entregasCompletadas;
  final ValueChanged<int>? onMarcarEntregada;
  final bool usarRutaAlternativa;
  final ValueChanged<bool>? onSeleccionarRutaAlternativa;
  final int bloqueosActivos;

  const PanelConductor({
    super.key,
    required this.esquinas,
    required this.origenSeleccionado,
    required this.entregasSeleccionadas,
    required this.rutaResultado,
    required this.modoTransporte,
    required this.onModoTransporteChanged,
    required this.modoClic,
    required this.onModoClicChanged,
    required this.onEliminarEntrega,
    required this.onLimpiarRuta,
    required this.onAbrirAgregarParada,
    required this.onAbrirMenuDemostracion,
    required this.onCentrarEnNodo,
    required this.onReordenarParadas,
    this.onUsarMiUbicacionComoOrigen,
    this.navegacionActiva = false,
    this.modoRepartidor = false,
    this.enRutaRegresoOrigen = false,
    this.onModoRepartidorChanged,
    this.entregasCompletadas = const [],
    this.onMarcarEntregada,
    this.usarRutaAlternativa = false,
    this.onSeleccionarRutaAlternativa,
    this.bloqueosActivos = 0,
  });

  @override
  State<PanelConductor> createState() => _PanelConductorState();
}

class _PanelConductorState extends State<PanelConductor> {
  Timer? _longPressTimer;

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  void _iniciarPulsacionLargaDemo() {
    _longPressTimer?.cancel();
    _longPressTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        widget.onAbrirMenuDemostracion();
      }
    });
  }

  void _cancelarPulsacionLargaDemo() {
    _longPressTimer?.cancel();
  }

  static final RegExp _reNombreTecnico = RegExp(
    r'^(Esquina\s+\d+|Intersecci[oó]n\s*#\d+|V[ií]a\s+Local\s+Puno)$',
    caseSensitive: false,
  );

  String _nombreNodo(int id) {
    final raw = widget.esquinas[id]?.nombre.replaceAll(' · Parada exacta', '').trim();
    if (raw == null || raw.isEmpty || _reNombreTecnico.hasMatch(raw)) {
      return id == widget.origenSeleccionado ? 'Punto de partida' : 'Ubicación seleccionada';
    }
    return raw;
  }

  /// Devuelve las entregas ordenadas según el TSP Voraz (seguidas por las inalcanzables).
  List<int> _entregasOrdenadasTsp() {
    final ordenadas = <int>[];
    for (final id in widget.rutaResultado.ordenEntregas) {
      if (widget.entregasSeleccionadas.contains(id) && !ordenadas.contains(id)) {
        ordenadas.add(id);
      }
    }
    for (final id in widget.entregasSeleccionadas) {
      if (!ordenadas.contains(id)) {
        ordenadas.add(id);
      }
    }
    return ordenadas;
  }

  String _formatearEtaSegs(double segs, double metrosFallback, ModoTransporte modo) {
    if (segs > 0) {
      final totalMin = (segs / 60.0).ceil().clamp(1, 99999);
      if (totalMin < 60) return '$totalMin min';
      final h = totalMin ~/ 60;
      final m = totalMin % 60;
      return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
    }
    return modo.formatearTiempo(metrosFallback, ruta: widget.rutaResultado);
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final alt = widget.usarRutaAlternativa ? widget.rutaResultado.alternativa : null;
    final metros = alt?.distanciaTotal ?? widget.rutaResultado.distanciaTotal;
    final durSegs = alt != null
        ? alt.duracionSegundos
        : (widget.rutaResultado.duracionSegundos > 0
            ? widget.rutaResultado.duracionSegundos
            : (widget.rutaResultado.etasPorModoSegundos[widget.modoTransporte.index] ?? 0.0));
    final tieneParadas = widget.entregasSeleccionadas.isNotEmpty;
    final tieneInalcanzables = widget.rutaResultado.tieneInalcanzables;
    final entregasOrdenadas = _entregasOrdenadasTsp();
    final totalReparto = widget.enRutaRegresoOrigen
        ? widget.entregasCompletadas.length
        : widget.entregasCompletadas.length + widget.entregasSeleccionadas.length;

    final itemsParadas = <int>[
      if (widget.origenSeleccionado != null) widget.origenSeleccionado!,
      ...entregasOrdenadas,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. Selector de Modo de Transporte (Fila superior) + botón X para limpiar ruta activa
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ModoTransporte.values.map((modo) {
                    final seleccionado = widget.modoTransporte == modo;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        onTap: () => widget.onModoTransporteChanged(modo),
                        borderRadius: BorderRadius.circular(20),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                          decoration: BoxDecoration(
                            color: seleccionado
                                ? p.acentoPrimario
                                : p.superficie,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: seleccionado ? p.acentoPrimario : p.divisor,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                modo.icono,
                                size: 17,
                                color: seleccionado ? Colors.white : p.textoSecundario,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                tieneParadas && metros > 0
                                    ? _formatearEtaSegs(
                                        widget.rutaResultado.etasPorModoSegundos[modo.index] ?? 0.0,
                                        metros,
                                        modo,
                                      )
                                    : switch (modo) {
                                        ModoTransporte.auto => 'Auto',
                                        ModoTransporte.moto => 'Moto',
                                        ModoTransporte.bicicleta => 'Bici',
                                        ModoTransporte.caminando => 'Pie',
                                      },
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: seleccionado ? Colors.white : p.textoSecundario,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              onPressed: (tieneParadas || widget.modoRepartidor) ? widget.onLimpiarRuta : null,
              tooltip: widget.modoRepartidor && !tieneParadas ? 'Salir de Modo Reparto' : 'Limpiar ruta activa',
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: p.superficie,
                disabledBackgroundColor: p.superficie.withValues(alpha: 0.4),
              ),
              icon: Icon(
                Icons.close_rounded,
                size: 19,
                color: (tieneParadas || widget.modoRepartidor)
                    ? p.textoPrincipal
                    : p.textoSecundario.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        // 2. Resumen de Tiempo (ETA) y Distancia + botón de engranaje ⚙️ (y pulsación 2s)
        Listener(
          onPointerDown: (_) => _iniciarPulsacionLargaDemo(),
          onPointerUp: (_) => _cancelarPulsacionLargaDemo(),
          onPointerCancel: (_) => _cancelarPulsacionLargaDemo(),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tieneParadas && metros > 0
                          ? '${_formatearEtaSegs(durSegs, metros, widget.modoTransporte)} • ${ModoTransporte.formatearDistancia(metros)}'
                          : (tieneInalcanzables
                              ? 'Sin paso disponible'
                              : (widget.modoRepartidor
                                  ? 'Modo Reparto'
                                  : 'Explorar Región Puno')),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.3,
                        color: tieneInalcanzables && metros <= 0
                            ? p.rojoBloqueo
                            : p.textoPrincipal,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tieneParadas
                          ? (widget.enRutaRegresoOrigen
                              ? 'Regreso al punto de partida • ${widget.modoTransporte.etiqueta}'
                              : (widget.modoRepartidor
                                  ? '${widget.modoTransporte.etiqueta} • $totalReparto ${totalReparto == 1 ? 'parada' : 'paradas'}'
                                  : '${widget.modoTransporte.etiqueta}${widget.usarRutaAlternativa ? ' • Ruta alternativa' : ''}'))
                          : (widget.origenSeleccionado == null
                              ? 'Toca una calle en el mapa para fijar tu punto de partida'
                              : (widget.modoRepartidor
                                  ? 'Agrega varias paradas para optimizar el reparto'
                                  : 'Toca tu destino en el mapa o busca un lugar')),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: p.textoSecundario,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: widget.onAbrirMenuDemostracion,
                tooltip: 'Ajustes y Modo Desarrollador',
                style: IconButton.styleFrom(
                  backgroundColor: p.superficie,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: p.divisor),
                  ),
                ),
                icon: Icon(Icons.settings_outlined, color: p.textoPrincipal, size: 20),
              ),
            ],
          ),
        ),

        // Alerta de destino inalcanzable (distingue bloqueo manual vs. vía sin conexión vehicular)
        if (tieneInalcanzables) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.rojoBloqueo.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.rojoBloqueo, width: 1.3),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: p.rojoBloqueo, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.bloqueosActivos > 0
                            ? 'Destino inalcanzable por bloqueos viales'
                            : 'Vía sin acceso vehicular directo',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: p.rojoBloqueo,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.bloqueosActivos > 0
                            ? 'Aislado: ${widget.rutaResultado.inalcanzables.map(_nombreNodo).join(', ')}'
                            : '${widget.rutaResultado.inalcanzables.map(_nombreNodo).join(', ')} · Prueba modo Pie o mueve el destino a una calle cercana',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: p.textoPrincipal,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 8),

        if (widget.enRutaRegresoOrigen) ...[
          Container(
            key: const Key('badge_regreso_origen'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: p.acentoPrimario.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.acentoPrimario.withValues(alpha: 0.75)),
            ),
            child: Row(
              children: [
                Icon(Icons.home_rounded, size: 19, color: p.acentoPrimario),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Regreso al punto de partida',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: p.textoPrincipal,
                        ),
                      ),
                      Text(
                        metros > 0
                            ? '${_formatearEtaSegs(durSegs, metros, widget.modoTransporte)} • ${ModoTransporte.formatearDistancia(metros)} · Pulsa INICIO para volver'
                            : 'Calculando ruta más corta de retorno...',
                        style: TextStyle(fontSize: 11, color: p.textoSecundario),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],

        // Encabezado compacto de Modo Repartidor (visible únicamente cuando el usuario lo activó)
        if (widget.modoRepartidor)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: p.acentoRuta.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.acentoRuta.withValues(alpha: 0.8)),
            ),
            child: Row(
              children: [
                Icon(Icons.local_shipping_outlined, size: 17, color: p.acentoRuta),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Modo Repartidor (Múltiples Paradas)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: p.textoPrincipal,
                        ),
                      ),
                      Text(
                        totalReparto > 0
                            ? '${widget.entregasCompletadas.length} de $totalReparto entregadas'
                            : 'Agrega varias paradas para ordenar tu ruta automáticamente',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: p.textoSecundario),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: widget.modoRepartidor,
                  onChanged: widget.onModoRepartidorChanged,
                  activeThumbColor: p.acentoRuta,
                ),
              ],
            ),
          ),

        if (!widget.modoRepartidor && widget.rutaResultado.alternativa != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildChipRutaOpcion(
                  p: p,
                  titulo: 'Más rápida (${_formatearEtaSegs(widget.rutaResultado.etasPorModoSegundos[widget.modoTransporte.index] ?? widget.rutaResultado.duracionSegundos, widget.rutaResultado.distanciaTotal, widget.modoTransporte)})',
                  subtitulo: ModoTransporte.formatearDistancia(widget.rutaResultado.distanciaTotal),
                  seleccionada: !widget.usarRutaAlternativa,
                  onTap: () => widget.onSeleccionarRutaAlternativa?.call(false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildChipRutaOpcion(
                  p: p,
                  titulo: 'Alternativa (${_formatearEtaSegs(widget.rutaResultado.alternativa!.duracionSegundos, widget.rutaResultado.alternativa!.distanciaTotal, widget.modoTransporte)})',
                  subtitulo: ModoTransporte.formatearDistancia(widget.rutaResultado.alternativa!.distanciaTotal),
                  seleccionada: widget.usarRutaAlternativa,
                  onTap: () => widget.onSeleccionarRutaAlternativa?.call(true),
                ),
              ),
            ],
          ),
        ],

        const SizedBox(height: 10),
        Divider(color: p.divisor, height: 1),
        const SizedBox(height: 10),

        // 3. Lista de Paradas estilo Organic Maps
        Row(
          children: [
            Expanded(
              child: Text(
                widget.enRutaRegresoOrigen
                    ? 'RUTA DE REGRESO AL ORIGEN'
                    : (widget.modoRepartidor ? 'PARADAS DEL REPARTO' : 'RUTA A → B'),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: p.textoSecundario,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            InkWell(
              onTap: () {
                final nuevoModo = widget.modoClic == ModoClicConductor.fijarOrigen
                    ? ModoClicConductor.agregarEntrega
                    : ModoClicConductor.fijarOrigen;
                widget.onModoClicChanged(nuevoModo);
              },
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: widget.modoClic == ModoClicConductor.fijarOrigen
                      ? p.acentoPrimario.withValues(alpha: 0.2)
                      : p.superficie,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: widget.modoClic == ModoClicConductor.fijarOrigen
                        ? p.acentoPrimario
                        : p.divisor,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.touch_app_outlined,
                      size: 13,
                      color: widget.modoClic == ModoClicConductor.fijarOrigen
                          ? p.acentoPrimario
                          : p.textoSecundario,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      widget.modoClic == ModoClicConductor.fijarOrigen
                          ? 'Toque: Cambiar origen'
                          : (widget.modoRepartidor ? 'Toque: + Parada' : 'Toque: Destino'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: widget.modoClic == ModoClicConductor.fijarOrigen
                            ? p.acentoPrimario
                            : p.textoSecundario,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (itemsParadas.isNotEmpty)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: itemsParadas.length,
            onReorderItem: widget.onReordenarParadas,
            itemBuilder: (context, index) {
              final idNodo = itemsParadas[index];
              final esOrigen = index == 0;
              final esDestinoFinal = !esOrigen && index == itemsParadas.length - 1;
              final esInalcanzable =
                  !esOrigen && widget.rutaResultado.inalcanzables.contains(idNodo);
              final nodo = widget.esquinas[idNodo];

              return Container(
                key: ValueKey('parada_item_$idNodo'),
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: esInalcanzable
                      ? p.rojoBloqueo.withValues(alpha: 0.12)
                      : p.superficie,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: esInalcanzable ? p.rojoBloqueo : p.divisor,
                  ),
                ),
                child: Row(
                  children: [
                    // Ícono de estado: Flecha azul (origen), 1..N (intermedias), 🏁 (destino final) o 🏠 (retorno)
                    _buildIconoParada(
                      p: p,
                      esOrigen: esOrigen,
                      esDestinoFinal: esDestinoFinal,
                      esInalcanzable: esInalcanzable,
                      esRetornoOrigen: esDestinoFinal && widget.enRutaRegresoOrigen,
                      numeroOrden: index,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: nodo != null ? () => widget.onCentrarEnNodo(nodo) : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _nombreNodo(idNodo),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: esInalcanzable ? p.rojoBloqueo : p.textoPrincipal,
                              ),
                            ),
                            Text(
                              esOrigen
                                  ? (widget.enRutaRegresoOrigen
                                      ? 'Última entrega completada'
                                      : 'Punto de partida')
                                  : (esInalcanzable
                                      ? (widget.bloqueosActivos > 0
                                          ? 'Bloqueado por cierre vial activo'
                                          : 'Sin acceso para ${widget.modoTransporte.etiqueta}')
                                      : (esDestinoFinal && widget.enRutaRegresoOrigen
                                          ? 'Punto de partida (retorno)'
                                          : (esDestinoFinal
                                              ? 'Destino final'
                                              : 'Parada $index'))),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: esInalcanzable ? p.rojoBloqueo : p.textoSecundario,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Botón Entregada (solo Modo Repartidor activo, no en ruta de retorno) + X para quitar fila
                    if (widget.modoRepartidor &&
                        !widget.enRutaRegresoOrigen &&
                        !esOrigen &&
                        !esInalcanzable &&
                        widget.onMarcarEntregada != null)
                      IconButton(
                        onPressed: () => widget.onMarcarEntregada!(idNodo),
                        tooltip: 'Marcar como entregada',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 30),
                        icon: Icon(
                          Icons.check_circle_outline_rounded,
                          size: 19,
                          color: p.acentoRuta,
                        ),
                      ),
                    IconButton(
                      onPressed: esOrigen
                          ? () => widget.onModoClicChanged(ModoClicConductor.fijarOrigen)
                          : () => widget.onEliminarEntrega(idNodo),
                      tooltip: esOrigen ? 'Toca el mapa para cambiar partida' : 'Quitar parada',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 17,
                        color: p.textoSecundario,
                      ),
                    ),
                    const SizedBox(width: 2),
                    // Manejador ≡
                    ReorderableDragStartListener(
                      index: index,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          size: 20,
                          color: p.textoSecundario,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

        if (widget.onUsarMiUbicacionComoOrigen != null) ...[
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: widget.onUsarMiUbicacionComoOrigen,
              icon: Icon(Icons.my_location_rounded, size: 17, color: p.acentoRuta),
              label: Text(
                'Usar mi ubicación GPS como origen',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: p.acentoRuta,
                ),
              ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 8),
                backgroundColor: p.acentoRuta.withValues(alpha: 0.12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],

        // Botón discreto "+ Agregar parada" durante previsualización de ruta A -> B
        if (!widget.modoRepartidor && tieneParadas)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('panel_btn_agregar_parada_discreto'),
              onPressed: () {
                widget.onModoRepartidorChanged?.call(true);
                widget.onAbrirAgregarParada();
              },
              icon: Icon(Icons.add_circle_outline_rounded, size: 17, color: p.acentoPrimario),
              label: Text(
                '+ Agregar parada',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: p.acentoPrimario,
                ),
              ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),

        // Botón + Agregar parada en Modo Repartidor
        if (widget.modoRepartidor) ...[
          if (widget.entregasCompletadas.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: widget.entregasCompletadas
                  .map(
                    (id) => Chip(
                      avatar: Icon(Icons.check_circle_rounded, size: 15, color: p.acentoRuta),
                      label: Text(_nombreNodo(id), style: TextStyle(fontSize: 11, color: p.textoSecundario)),
                      visualDensity: VisualDensity.compact,
                      backgroundColor: p.superficie,
                      side: BorderSide(color: p.divisor),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 6),
          ],
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: widget.onAbrirAgregarParada,
              icon: Icon(Icons.add_circle_outline_rounded, size: 18, color: p.acentoPrimario),
              label: Text(
                '+ Agregar parada',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: p.acentoPrimario,
                ),
              ),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 10),
                side: BorderSide(color: p.acentoPrimario.withValues(alpha: 0.55)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],

        // 4. Indicaciones calle por calle (al pulsar INICIO o si hay instrucciones)
        if (widget.rutaResultado.instrucciones.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(
                Icons.turn_right_rounded,
                size: 18,
                color: widget.navegacionActiva ? p.acentoRuta : p.textoSecundario,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.navegacionActiva
                      ? 'NAVEGACIÓN ACTIVA • INDICACIONES CALLE POR CALLE'
                      : 'INDICACIONES VIALES PASO A PASO (${widget.rutaResultado.instrucciones.length} TRAMOS)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: widget.navegacionActiva ? p.acentoRuta : p.textoSecundario,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...widget.rutaResultado.instrucciones.asMap().entries.map((entry) {
            final idx = entry.key;
            final inst = entry.value;
            final esUltimo = idx == widget.rutaResultado.instrucciones.length - 1;
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: p.superficie,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: idx == 0 && widget.navegacionActiva ? p.acentoRuta : p.divisor,
                ),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: esUltimo
                        ? p.acentoRuta.withValues(alpha: 0.2)
                        : p.acentoPrimario.withValues(alpha: 0.16),
                    child: Icon(
                      esUltimo ? Icons.flag_rounded : Icons.straight_rounded,
                      size: 16,
                      color: esUltimo ? p.acentoRuta : p.acentoPrimario,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          inst.nombreJiron,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.textoPrincipal,
                          ),
                        ),
                        Text(
                          'Avanzar ${inst.cuadras} ${inst.cuadras == 1 ? 'cuadra' : 'cuadras'}',
                          style: TextStyle(fontSize: 11, color: p.textoSecundario),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    ModoTransporte.formatearDistancia(inst.metros),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: p.acentoRuta,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _buildChipRutaOpcion({
    required PaletaOrganic p,
    required String titulo,
    required String subtitulo,
    required bool seleccionada,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: seleccionada ? p.acentoRuta.withValues(alpha: 0.16) : p.superficie,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: seleccionada ? p.acentoRuta : p.divisor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: seleccionada ? p.acentoRuta : p.textoPrincipal,
              ),
            ),
            Text(
              subtitulo,
              style: TextStyle(fontSize: 10.5, color: p.textoSecundario),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIconoParada({
    required PaletaOrganic p,
    required bool esOrigen,
    required bool esDestinoFinal,
    required bool esInalcanzable,
    bool esRetornoOrigen = false,
    required int numeroOrden,
  }) {
    if (esOrigen) {
      return Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: p.acentoPrimario,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.navigation_rounded, size: 16, color: Colors.white),
      );
    }
    if (esInalcanzable) {
      return Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: p.rojoBloqueo,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.priority_high_rounded, size: 16, color: Colors.white),
      );
    }
    if (esRetornoOrigen) {
      return Container(
        width: 28,
        height: 28,
        decoration: const BoxDecoration(
          color: Color(0xFFF59E0B),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.home_rounded, size: 16, color: Colors.white),
      );
    }
    if (esDestinoFinal) {
      return Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: p.acentoRuta,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const Text('🏁', style: TextStyle(fontSize: 13)),
      );
    }
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: p.acentoRuta,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        '$numeroOrden',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
