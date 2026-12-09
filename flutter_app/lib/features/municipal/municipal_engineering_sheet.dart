import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/engine/routing_engine_client.dart';
import '../../core/geo_utils.dart';
import '../../core/grafo_vial_puno.dart';
import '../../ui/theme/tema_organic.dart';

/// Modal de Ingeniería Municipal Fase 4: MST (Kruskal/Prim), Bellman-Ford Energético y Asfaltado (Mochila).
class MunicipalEngineeringSheet extends StatefulWidget {
  final GrafoVialPuno grafo;
  final GeoBounds boundsVisibles;

  const MunicipalEngineeringSheet({
    super.key,
    required this.grafo,
    required this.boundsVisibles,
  });

  @override
  State<MunicipalEngineeringSheet> createState() => _MunicipalEngineeringSheetState();
}

class _MunicipalEngineeringSheetState extends State<MunicipalEngineeringSheet> {
  // Tab 1: MST
  bool _mstUsePrim = false;
  bool _mstCargando = false;
  MstSectorOutput? _mstRes;

  // Tab 2: Bellman-Ford EV
  double _massKg = 1600.0;
  double _regenPct = 65.0;
  bool _usarRutaActiva = false;
  bool _energyCargando = false;
  EnergyRouteOutput? _energyRes;

  // Tab 3: Asfaltado Knapsack
  double _presupuestoSoles = 1500000.0;
  bool _pavingCargando = false;
  PavingBudgetOutput? _pavingRes;

  Future<void> _ejecutarMst() async {
    setState(() => _mstCargando = true);
    final res = await widget.grafo.calcularMstSectorAsync(
      widget.boundsVisibles,
      usePrim: _mstUsePrim,
    );
    if (!mounted) return;
    setState(() {
      _mstCargando = false;
      _mstRes = res;
    });
  }

  Future<void> _ejecutarEnergia() async {
    setState(() => _energyCargando = true);
    final bool tieneRuta = widget.grafo.origenSeleccionado != null &&
        widget.grafo.entregasSeleccionadas.isNotEmpty;
    final bool usarActiva = _usarRutaActiva && tieneRuta;
    final res = await widget.grafo.calcularRutaEnergeticaAsync(
      origen: usarActiva ? null : const LatLng(-15.8140, -70.0420),
      destino: usarActiva ? null : const LatLng(-15.8400, -70.0190),
      massKg: _massKg,
      regenEfficiency: _regenPct / 100.0,
      useSpfa: true,
    );
    if (!mounted) return;
    setState(() {
      _energyCargando = false;
      _energyRes = res;
    });
  }

  Future<void> _ejecutarAsfaltado() async {
    setState(() => _pavingCargando = true);
    final res = await widget.grafo.optimizarAsfaltadoSectorAsync(
      widget.boundsVisibles,
      budgetSoles: _presupuestoSoles,
    );
    if (!mounted) return;
    setState(() {
      _pavingCargando = false;
      _pavingRes = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final bool tieneRutaActiva = widget.grafo.origenSeleccionado != null &&
        widget.grafo.entregasSeleccionadas.isNotEmpty;

    return DefaultTabController(
      length: 3,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.86,
        ),
        decoration: BoxDecoration(
          color: p.fondoHoja,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: p.divisor,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Row(
              children: [
                Icon(Icons.engineering_rounded, color: p.acentoPrimario, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Ingeniería Municipal (Fase 4)',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: p.textoPrincipal,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: widget.grafo.limpiarOverlaysIngenieria,
                  icon: Icon(Icons.layers_clear_rounded, size: 16, color: p.rojoBloqueo),
                  label: Text(
                    'Limpiar mapa',
                    style: TextStyle(fontSize: 11.5, color: p.rojoBloqueo),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close, color: p.textoSecundario, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            TabBar(
              labelColor: p.acentoPrimario,
              unselectedLabelColor: p.textoSecundario,
              indicatorColor: p.acentoPrimario,
              labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              tabs: const [
                Tab(text: 'MST Red'),
                Tab(text: 'Energía EV'),
                Tab(text: 'Asfaltado'),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: TabBarView(
                children: [
                  _buildMstTab(p),
                  _buildEnergyTab(p, tieneRutaActiva),
                  _buildPavingTab(p),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMstTab(PaletaOrganic p) {
    final res = _mstRes;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Calcula el Árbol de Expansión Mínima sobre el sector visible para conectividad eléctrica, fibra óptica o desagüe pluvial.',
            style: TextStyle(fontSize: 12, color: p.textoSecundario),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Kruskal (Union-Find)'),
                selected: !_mstUsePrim,
                onSelected: (_) => setState(() => _mstUsePrim = false),
              ),
              ChoiceChip(
                label: const Text('Prim (Min-Heap)'),
                selected: _mstUsePrim,
                onSelected: (_) => setState(() => _mstUsePrim = true),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _mstCargando ? null : _ejecutarMst,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF06B6D4),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _mstCargando
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.hub_rounded, size: 18),
              label: const Text('Calcular MST en sector visible'),
            ),
          ),
          if (res != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _metricCard(p, 'Red original', '${(res.originalLengthM / 1000).toStringAsFixed(2)} km'),
                _metricCard(p, 'Red MST', '${(res.totalLengthM / 1000).toStringAsFixed(2)} km'),
                _metricCard(p, 'Ahorro lineal', '${res.ahorroPct.toStringAsFixed(1)} %'),
                _metricCard(p, 'Componentes', '${res.components}'),
                _metricCard(p, 'Costo est.', 'S/ ${res.estimatedCostSoles.toStringAsFixed(0)}'),
                _metricCard(p, 'Tiempo C++', '${res.computeTimeUs.toStringAsFixed(0)} µs'),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEnergyTab(PaletaOrganic p, bool tieneRutaActiva) {
    final res = _energyRes;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Bellman-Ford (SPFA) sobre elevación DEM SRTM 30 m: modela frenado regenerativo con pesos negativos en bajadas de Puno.',
            style: TextStyle(fontSize: 12, color: p.textoSecundario),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Descenso Alto Puno → Lago'),
                selected: !_usarRutaActiva || !tieneRutaActiva,
                onSelected: (_) => setState(() => _usarRutaActiva = false),
              ),
              ChoiceChip(
                label: const Text('Ruta activa del Conductor'),
                selected: _usarRutaActiva && tieneRutaActiva,
                onSelected: tieneRutaActiva
                    ? (_) => setState(() => _usarRutaActiva = true)
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Masa del vehículo: ${_massKg.toStringAsFixed(0)} kg',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textoPrincipal),
          ),
          Slider(
            min: 800,
            max: 3500,
            divisions: 27,
            value: _massKg,
            onChanged: (v) => setState(() => _massKg = v),
          ),
          Text(
            'Eficiencia regenerativa: ${_regenPct.toStringAsFixed(0)} %',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textoPrincipal),
          ),
          Slider(
            min: 0,
            max: 90,
            divisions: 18,
            value: _regenPct,
            onChanged: (v) => setState(() => _regenPct = v),
          ),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _energyCargando ? null : _ejecutarEnergia,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF65A30D),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _energyCargando
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.electric_car_rounded, size: 18),
              label: const Text('Calcular ruta óptima en energía (Wh)'),
            ),
          ),
          if (res != null) ...[
            const SizedBox(height: 12),
            if (res.negativeCycleDetected)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Alerta: ciclo energético negativo detectado en parámetros físicos.',
                  style: TextStyle(color: p.rojoBloqueo, fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _metricCard(p, 'Consumo neto', '${res.totalEnergyWh.toStringAsFixed(1)} Wh'),
                _metricCard(p, 'Regeneración', '${res.regenRecoveredWh.toStringAsFixed(1)} Wh'),
                _metricCard(p, 'Aristas negativas', '${res.negativeEdgesTraversed}'),
                _metricCard(
                  p,
                  'Desnivel +/-',
                  '+${res.elevationGainM.toStringAsFixed(0)} / -${res.elevationLossM.toStringAsFixed(0)} m',
                ),
                _metricCard(p, 'Distancia', '${(res.totalDistanceM / 1000).toStringAsFixed(2)} km'),
                _metricCard(p, 'Tiempo C++', '${(res.computeTimeUs / 1000).toStringAsFixed(2)} ms'),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPavingTab(PaletaOrganic p) {
    final res = _pavingRes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Mochila 0/1 (DP) comparada contra cota superior Fraccional para priorizar jirones según impacto y presupuesto municipal.',
          style: TextStyle(fontSize: 12, color: p.textoSecundario),
        ),
        const SizedBox(height: 8),
        Text(
          'Presupuesto disponible: S/ ${(_presupuestoSoles / 1000).toStringAsFixed(0)}k',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textoPrincipal),
        ),
        Slider(
          min: 100000,
          max: 5000000,
          divisions: 49,
          value: _presupuestoSoles,
          onChanged: (v) => setState(() => _presupuestoSoles = v),
        ),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _pavingCargando ? null : _ejecutarAsfaltado,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD97706),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: _pavingCargando
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.payments_rounded, size: 18),
            label: const Text('Optimizar plan de asfaltado (Knapsack)'),
          ),
        ),
        if (res != null) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _metricCard(p, 'Usado', 'S/ ${res.usedBudgetSoles.toStringAsFixed(0)}'),
              _metricCard(
                p,
                'Impacto DP / LP',
                '${res.totalImpact.toStringAsFixed(0)} / ${res.fractionalUpperBound.toStringAsFixed(0)}',
              ),
              _metricCard(p, 'Proyectos', '${res.selected.length}/${res.totalCandidates}'),
              _metricCard(p, 'Tiempo C++', '${res.computeTimeUs.toStringAsFixed(0)} µs'),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.separated(
              itemCount: res.selected.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: p.divisor),
              itemBuilder: (_, idx) {
                final pr = res.selected[idx];
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    pr.jironName,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textoPrincipal),
                  ),
                  subtitle: Text(
                    '${pr.lengthM.toStringAsFixed(0)} m • ${pr.edgeCount} cuadras',
                    style: TextStyle(fontSize: 11, color: p.textoSecundario),
                  ),
                  trailing: Text(
                    'S/ ${pr.costSoles.toStringAsFixed(0)}',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.acentoPrimario),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _metricCard(PaletaOrganic p, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: p.superficie,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.divisor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 10, color: p.textoSecundario)),
          Text(
            value,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textoPrincipal),
          ),
        ],
      ),
    );
  }
}
