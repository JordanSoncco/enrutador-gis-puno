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
  final VoidCallback? onAbrirOptimizadorCarga;
  final bool navegacionActiva;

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
    this.onAbrirOptimizadorCarga,
    this.navegacionActiva = false,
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

  String _nombreNodo(int id) {
    return widget.esquinas[id]?.nombre ?? 'Intersección #$id';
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

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final metros = widget.rutaResultado.distanciaTotal;
    final tieneParadas = widget.entregasSeleccionadas.isNotEmpty;
    final tieneInalcanzables = widget.rutaResultado.tieneInalcanzables;
    final entregasOrdenadas = _entregasOrdenadasTsp();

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
                                    ? modo.formatearTiempo(metros)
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
              onPressed: tieneParadas ? widget.onLimpiarRuta : null,
              tooltip: 'Limpiar ruta activa',
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: p.superficie,
                disabledBackgroundColor: p.superficie.withValues(alpha: 0.4),
              ),
              icon: Icon(
                Icons.close_rounded,
                size: 19,
                color: tieneParadas ? p.textoPrincipal : p.textoSecundario.withValues(alpha: 0.4),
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
                          ? widget.modoTransporte.resumenEtaDistancia(
                              metros,
                              ruta: widget.rutaResultado,
                            )
                          : (tieneInalcanzables
                              ? 'Sin paso disponible'
                              : (widget.origenSeleccionado == null
                                  ? 'Explorar Puno'
                                  : 'Elige tu destino')),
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
                          ? '${widget.modoTransporte.etiqueta} • ${widget.entregasSeleccionadas.length} ${widget.entregasSeleccionadas.length == 1 ? 'parada' : 'paradas'}'
                          : (widget.origenSeleccionado == null
                              ? 'Toca una calle en el mapa para fijar tu punto de partida'
                              : 'Toca otro punto en el mapa o usa + Agregar parada'),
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

        // Alerta de destino inalcanzable por bloqueos viales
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
                        'Destino inalcanzable por bloqueos viales',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: p.rojoBloqueo,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Aislado: ${widget.rutaResultado.inalcanzables.map(_nombreNodo).join(', ')}',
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

        const SizedBox(height: 12),
        Divider(color: p.divisor, height: 1),
        const SizedBox(height: 10),

        // 3. Lista de Paradas estilo Organic Maps
        Row(
          children: [
            Expanded(
              child: Text(
                'TU RUTA Y PARADAS',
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
                          : 'Toque: + Parada',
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
                    // Ícono de estado: Flecha azul (origen), 1..N (intermedias), 🏁 (destino final)
                    _buildIconoParada(
                      p: p,
                      esOrigen: esOrigen,
                      esDestinoFinal: esDestinoFinal,
                      esInalcanzable: esInalcanzable,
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
                                  ? 'Punto de partida'
                                  : (esInalcanzable
                                      ? 'Inalcanzable por bloqueos viales'
                                      : (esDestinoFinal
                                          ? 'Destino final'
                                          : 'Parada $index')),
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
                    // Botón X para quitar fila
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

        // Botón + Agregar parada y Optimizador de carga (Mochila C++20)
        Row(
          children: [
            Expanded(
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
            if (widget.onAbrirOptimizadorCarga != null) ...[
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: widget.onAbrirOptimizadorCarga,
                icon: Icon(Icons.inventory_2_outlined, size: 17, color: p.acentoRuta),
                label: Text(
                  'Carga',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: p.acentoRuta,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  side: BorderSide(color: p.acentoRuta.withValues(alpha: 0.6)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ],
        ),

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

  Widget _buildIconoParada({
    required PaletaOrganic p,
    required bool esOrigen,
    required bool esDestinoFinal,
    required bool esInalcanzable,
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
