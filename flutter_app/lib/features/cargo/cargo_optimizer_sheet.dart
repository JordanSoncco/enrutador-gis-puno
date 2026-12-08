import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/engine/routing_engine_client.dart';
import '../../core/grafo_vial_puno.dart';
import '../../ui/theme/tema_organic.dart';

class _PaqueteCargoUi {
  final int stopId;
  final String etiqueta;
  final double weightKg;
  final double value;

  const _PaqueteCargoUi({
    required this.stopId,
    required this.etiqueta,
    required this.weightKg,
    required this.value,
  });
}

/// Hoja modal para optimización de carga vehicular usando Knapsack 0/1 (DP) o Fraccional en C++20.
class CargoOptimizerSheet extends StatefulWidget {
  final GrafoVialPuno grafo;

  const CargoOptimizerSheet({
    super.key,
    required this.grafo,
  });

  @override
  State<CargoOptimizerSheet> createState() => _CargoOptimizerSheetState();
}

class _CargoOptimizerSheetState extends State<CargoOptimizerSheet> {
  double _capacidadKg = 120.0;
  bool _fraccional = false;
  bool _calculando = false;
  int _calcEpoch = 0;
  List<_PaqueteCargoUi> _items = const [];
  KnapsackOutput? _resultado;

  @override
  void initState() {
    super.initState();
    _sincronizarDesdeEntregas();
    unawaited(_recalcularMochila());
  }

  void _sincronizarDesdeEntregas() {
    final ids = widget.grafo.entregasSeleccionadas;
    if (ids.isEmpty) {
      _items = const [];
      return;
    }
    const pesosDemo = [14.5, 28.0, 9.5, 42.0, 19.0, 33.5, 12.0, 24.5, 16.0, 31.0];
    const valoresDemo = [85.0, 140.0, 62.0, 195.0, 120.0, 155.0, 95.0, 130.0, 75.0, 165.0];
    _items = [
      for (int i = 0; i < ids.length; i++)
        _PaqueteCargoUi(
          stopId: ids[i],
          etiqueta: widget.grafo.obtenerEsquina(ids[i])?.nombre ?? 'Entrega #${ids[i]}',
          weightKg: pesosDemo[i % pesosDemo.length] + ((ids[i].abs() % 5) * 1.5),
          value: valoresDemo[i % valoresDemo.length] + ((ids[i].abs() % 4) * 10.0),
        ),
    ];
  }

  Future<void> _recalcularMochila() async {
    final int myEpoch = ++_calcEpoch;
    if (_items.isEmpty) {
      setState(() {
        _calculando = false;
        _resultado = null;
      });
      return;
    }
    setState(() => _calculando = true);
    final res = await widget.grafo.optimizarCargaMochila(
      items: _items
          .map((e) => CargoItemInput(itemId: e.stopId, weightKg: e.weightKg, value: e.value))
          .toList(),
      capacityKg: _capacidadKg,
      fractional: _fraccional,
    );
    if (!mounted || myEpoch != _calcEpoch) return;
    setState(() {
      _calculando = false;
      _resultado = res;
    });
  }

  void _cargarLoteDemo() {
    widget.grafo.cargarPresetCargaOchoParadas();
    Future<void>.delayed(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      _sincronizarDesdeEntregas();
      unawaited(_recalcularMochila());
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final selMap = <int, CargoSelectionOutput>{
      for (final s in _resultado?.selected ?? const <CargoSelectionOutput>[]) s.itemId: s,
    };
    final double pesoTotal = _resultado?.totalWeightKg ?? 0.0;
    final double ratioUso = _capacidadKg > 0 ? (pesoTotal / _capacidadKg).clamp(0.0, 1.0) : 0.0;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.86,
      ),
      decoration: BoxDecoration(
        color: p.fondoHoja,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: p.divisor,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Row(
              children: [
                Icon(Icons.inventory_2_outlined, color: p.acentoPrimario, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Optimización de Carga (Mochila C++20)',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: p.textoPrincipal,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close, color: p.textoSecundario, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Selecciona los pedidos de mayor valor dentro de la capacidad del vehículo antes de optimizar la ruta multi-parada.',
              style: TextStyle(fontSize: 12, color: p.textoSecundario),
            ),
            const SizedBox(height: 12),

            // Perfiles rápidos de vehículo
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final preset in const [
                  (label: 'Moto 25 kg', cap: 25.0),
                  (label: 'Mototaxi 90 kg', cap: 90.0),
                  (label: 'Furgón 120 kg', cap: 120.0),
                  (label: 'Camión 350 kg', cap: 350.0),
                ])
                  ChoiceChip(
                    label: Text(
                      preset.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: (_capacidadKg - preset.cap).abs() < 0.5
                            ? Colors.white
                            : p.textoPrincipal,
                      ),
                    ),
                    selected: (_capacidadKg - preset.cap).abs() < 0.5,
                    selectedColor: p.acentoPrimario,
                    backgroundColor: p.superficie,
                    side: BorderSide(color: p.divisor),
                    onSelected: (_) {
                      setState(() => _capacidadKg = preset.cap);
                      unawaited(_recalcularMochila());
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),

            Row(
              children: [
                Text(
                  'Capacidad: ${_capacidadKg.toStringAsFixed(0)} kg',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: p.textoPrincipal,
                  ),
                ),
                const Spacer(),
                FilterChip(
                  selected: _fraccional,
                  showCheckmark: false,
                  label: Text(
                    _fraccional ? 'Fraccional O(N log N)' : '0/1 DP Exacta',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _fraccional ? Colors.white : p.textoPrincipal,
                    ),
                  ),
                  selectedColor: p.acentoRuta,
                  backgroundColor: p.superficie,
                  side: BorderSide(color: _fraccional ? p.acentoRuta : p.divisor),
                  onSelected: (val) {
                    setState(() => _fraccional = val);
                    unawaited(_recalcularMochila());
                  },
                ),
              ],
            ),
            Slider(
              min: 10,
              max: 400,
              divisions: 78,
              value: _capacidadKg.clamp(10.0, 400.0),
              activeColor: p.acentoPrimario,
              onChanged: (v) {
                setState(() => _capacidadKg = v.roundToDouble());
              },
              onChangeEnd: (_) => unawaited(_recalcularMochila()),
            ),

            if (_items.isEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.superficie,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.divisor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No tienes paradas de entrega asignadas aún.',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: p.textoPrincipal,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Agrega entregas en el mapa o carga un lote de 8 pedidos en Puno para probar Mochila + Held-Karp.',
                      style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      onPressed: _cargarLoteDemo,
                      icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                      label: const Text('Cargar lote demo (8 entregas Puno)'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: p.acentoPrimario,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              // Resumen KPI
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.superficie,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.divisor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Carga: ${pesoTotal.toStringAsFixed(1)} / ${_capacidadKg.toStringAsFixed(0)} kg',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: p.textoPrincipal,
                            ),
                          ),
                        ),
                        Text(
                          'Valor: S/ ${(_resultado?.totalValue ?? 0.0).toStringAsFixed(1)}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: p.acentoRuta,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: ratioUso,
                        minHeight: 7,
                        backgroundColor: p.divisor,
                        valueColor: AlwaysStoppedAnimation<Color>(p.acentoPrimario),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _calculando
                          ? 'Calculando en Isolate C++20...'
                          : '${selMap.length} de ${_items.length} pedidos elegidos • ${(_resultado?.computeTimeUs ?? 0.0).toStringAsFixed(1)} µs',
                      style: TextStyle(fontSize: 11, color: p.textoSecundario),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              for (final pkg in _items) ...[
                Builder(
                  builder: (context) {
                    final sel = selMap[pkg.stopId];
                    final bool elegido = sel != null;
                    final int pct = elegido ? (sel.fraction * 100).round() : 0;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                      decoration: BoxDecoration(
                        color: elegido
                            ? p.acentoRuta.withValues(alpha: 0.12)
                            : p.superficie.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: elegido ? p.acentoRuta : p.divisor,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            elegido ? Icons.check_circle_rounded : Icons.remove_circle_outline,
                            size: 18,
                            color: elegido ? p.acentoRuta : p.textoSecundario,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  pkg.etiqueta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: elegido ? p.textoPrincipal : p.textoSecundario,
                                  ),
                                ),
                                Text(
                                  '${pkg.weightKg.toStringAsFixed(1)} kg • Valor S/ ${pkg.value.toStringAsFixed(0)}',
                                  style: TextStyle(fontSize: 11, color: p.textoSecundario),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: elegido ? p.acentoRuta : p.divisor,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              elegido ? '$pct%' : 'Excluido',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: elegido ? Colors.white : p.textoSecundario,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: selMap.isEmpty
                      ? null
                      : () {
                          final ids = _resultado!.selected.map((s) => s.itemId).toList();
                          widget.grafo.aplicarEntregasSeleccionadas(ids);
                          Navigator.of(context).pop();
                        },
                  icon: const Icon(Icons.route_rounded, size: 18),
                  label: Text(
                    'Aplicar ${selMap.length} entregas a la ruta (${_fraccional ? 'Fraccional' : '0/1'})',
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.acentoPrimario,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
