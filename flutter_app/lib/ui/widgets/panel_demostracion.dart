import 'package:flutter/material.dart';

import '../../core/gestor_mapa_offline.dart';
import '../../core/grafo_vial_puno.dart';
import '../../features/diagnostics/diagnostics_widgets.dart';
import '../theme/tema_organic.dart';

class PanelDemostracion extends StatefulWidget {
  final GrafoVialPuno grafo;
  final bool mostrarNodosGrafo;
  final ValueChanged<bool> onMostrarNodosChanged;
  final bool mostrarMallaVial;
  final ValueChanged<bool> onMostrarMallaChanged;
  final VoidCallback onAjustarVistaRuta;
  final VoidCallback onSeleccionarArchivoCatastro;
  final VoidCallback onImportarCatastroGeoJson;
  final void Function(String capa) onCentrarCapaCatastro;
  final VoidCallback? onAbrirIngenieriaMunicipal;

  const PanelDemostracion({
    super.key,
    required this.grafo,
    required this.mostrarNodosGrafo,
    required this.onMostrarNodosChanged,
    required this.mostrarMallaVial,
    required this.onMostrarMallaChanged,
    required this.onAjustarVistaRuta,
    required this.onSeleccionarArchivoCatastro,
    required this.onImportarCatastroGeoJson,
    required this.onCentrarCapaCatastro,
    this.onAbrirIngenieriaMunicipal,
  });

  @override
  State<PanelDemostracion> createState() => _PanelDemostracionState();
}

class _PanelDemostracionState extends State<PanelDemostracion> {
  late bool _nodosActivo;
  late bool _mallaActiva;
  bool _modoDesarrolladorExpandido = true;

  @override
  void initState() {
    super.initState();
    _nodosActivo = widget.mostrarNodosGrafo;
    _mallaActiva = widget.mostrarMallaVial;
  }

  void _toggleNodos(bool val) {
    // 1. Cambia el estado visual del switch en el modal de inmediato (0 ms)
    setState(() => _nodosActivo = val);
    // 2. Aplica la capa en el mapa después de iniciar la animación del switch
    Future.delayed(const Duration(milliseconds: 90), () {
      if (mounted) widget.onMostrarNodosChanged(val);
    });
  }

  void _toggleMalla(bool val) {
    setState(() => _mallaActiva = val);
    Future.delayed(const Duration(milliseconds: 90), () {
      if (mounted) widget.onMostrarMallaChanged(val);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);

    return ListenableBuilder(
      listenable: widget.grafo,
      builder: (context, _) {
        final ruta = widget.grafo.rutaResultado;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.86,
          ),
          decoration: BoxDecoration(
            color: p.fondoHoja,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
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
                    Icon(Icons.developer_board_rounded, color: p.acentoRuta, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ajustes, Demostración y Modo Desarrollador',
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
                const SizedBox(height: 10),

                // 1. Apariencia y Capas Visuales con respuesta instantánea en el Switch
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  secondary: Icon(
                    p.esOscuro ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                    color: Colors.amber,
                  ),
                  title: Text(
                    'Tema Oscuro (Organic Maps)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: p.textoPrincipal,
                    ),
                  ),
                  subtitle: Text(
                    p.esOscuro
                        ? 'Pizarra oscura activa (#1C2026). Toca para Tema Claro.'
                        : 'Tema claro activo. Toca para Tema Oscuro.',
                    style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
                  ),
                  value: p.esOscuro,
                  onChanged: (_) {
                    alternarTemaApp();
                    setState(() {});
                  },
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  secondary: Icon(
                    Icons.offline_bolt_rounded,
                    color: p.acentoRuta,
                  ),
                  title: Text(
                    'Mapa Vectorial Offline — Región Puno (${GestorMapaOffline.instance.tamanoMbLocal.toStringAsFixed(1)} MB + PMTiles)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: p.textoPrincipal,
                    ),
                  ),
                  subtitle: Text(
                    'Motor GPU MapLibre + puno_base.pmtiles offline.',
                    style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
                  ),
                  value: GestorMapaOffline.instance.preferirMapaVectorialOffline,
                  onChanged: (val) {
                    GestorMapaOffline.instance.alternarPreferirMapaVectorialOffline(val);
                    setState(() {});
                  },
                ),

                Divider(color: p.divisor, height: 14),

                // 2. Escenarios Rápidos de Exposición
                Text(
                  'ESCENARIOS DE DEMOSTRACIÓN EN 1 CLIC',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: p.textoSecundario,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _buildBotonDemoRuta(
                      p: p,
                      icono: Icons.school_outlined,
                      label: 'Cargar Ruta UNAP -> Terminal',
                      onTap: () {
                        widget.grafo.cargarPresetUnapTerminal();
                        widget.onAjustarVistaRuta();
                        Navigator.of(context).pop();
                      },
                    ),
                    _buildBotonDemoRuta(
                      p: p,
                      icono: Icons.local_shipping_outlined,
                      label: 'Cargar Reparto Centro (4 paradas)',
                      onTap: () {
                        widget.grafo.cargarPresetRepartoCentro();
                        widget.onAjustarVistaRuta();
                        Navigator.of(context).pop();
                      },
                    ),
                    _buildBotonDemoRuta(
                      p: p,
                      icono: Icons.alt_route_rounded,
                      label: 'Ruta Regional: Puno -> Juliaca -> Azángaro',
                      onTap: () {
                        widget.grafo.cargarPresetRegionalPunoJuliaca();
                        widget.onAjustarVistaRuta();
                        Navigator.of(context).pop();
                      },
                    ),
                  ],
                ),

                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'SIMULACIÓN DE CIERRES Y EVENTOS EN PUNO',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: p.textoSecundario,
                        ),
                      ),
                    ),
                    if (widget.grafo.totalBloqueosActivos > 0)
                      TextButton.icon(
                        onPressed: widget.grafo.restablecerTodosLosBloqueos,
                        icon: Icon(Icons.restore, size: 15, color: p.rojoBloqueo),
                        label: Text(
                          'Limpiar (${widget.grafo.totalBloqueosActivos})',
                          style: TextStyle(fontSize: 11.5, color: p.rojoBloqueo),
                        ),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _buildChipCierreJiron(
                      p: p,
                      label: 'Simular Cierre Feria Sabatina (Av. Simón Bolívar)',
                      jiron: 'Av. Simon Bolivar',
                    ),
                    _buildChipCierreJiron(
                      p: p,
                      label: 'Paro Av. El Sol',
                      jiron: 'Av. El Sol',
                    ),
                    _buildChipCierreJiron(
                      p: p,
                      label: 'Peatonal Jr. Lima',
                      jiron: 'Jr. Lima',
                    ),
                    _buildChipCierreJiron(
                      p: p,
                      label: 'Obras Av. La Torre',
                      jiron: 'Av. La Torre',
                    ),
                  ],
                ),

                const SizedBox(height: 14),
                Divider(color: p.divisor, height: 1),
                const SizedBox(height: 8),

                // 3. Apartado "Modo Desarrollador" (Importación GeoJSON, Capas del Grafo y Telemetría)
                InkWell(
                  onTap: () => setState(
                    () => _modoDesarrolladorExpandido = !_modoDesarrolladorExpandido,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(Icons.code_rounded, size: 19, color: p.violetaCatastro),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'MODO DESARROLLADOR (GEOJSON Y TELEMETRÍA)',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: p.violetaCatastro,
                            ),
                          ),
                        ),
                        Icon(
                          _modoDesarrolladorExpandido
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: p.textoSecundario,
                        ),
                      ],
                    ),
                  ),
                ),

                if (_modoDesarrolladorExpandido) ...[
                  const SizedBox(height: 6),
                  // Tarjeta de Telemetría Técnica
                  Container(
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
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: widget.grafo.esMock ? Colors.amber : p.acentoRuta,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Estado del motor C++ FFI: ${widget.grafo.modoMotor}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: p.textoPrincipal,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _buildMetricaChip(
                              p: p,
                              icono: Icons.speed_rounded,
                              titulo: 'Tiempo de CPU',
                              valor: '${ruta.tiempoCalculoMs.toStringAsFixed(2)} ms',
                            ),
                            _buildMetricaChip(
                              p: p,
                              icono: Icons.hub_outlined,
                              titulo: 'Nodos/Esquinas evaluadas',
                              valor:
                                  '${widget.grafo.nodosEvaluadosUltimaRuta} / ${widget.grafo.totalEsquinasGrafo}',
                            ),
                            _buildMetricaChip(
                              p: p,
                              icono: Icons.route_outlined,
                              titulo: 'Red Vial Región Puno',
                              valor:
                                  '${widget.grafo.totalEsquinasGrafo} V • ${widget.grafo.totalCallesGrafo} E',
                            ),
                            if (widget.grafo.tiempoCargaIsolateMs > 0)
                              _buildMetricaChip(
                                p: p,
                                icono: Icons.bolt_rounded,
                                titulo: 'Carga Binaria Isolate',
                                valor: '${widget.grafo.tiempoCargaIsolateMs.toStringAsFixed(1)} ms',
                              ),
                            _buildMetricaChip(
                              p: p,
                              icono: Icons.auto_awesome_rounded,
                              titulo: 'Algoritmo activo',
                              valor: ruta.solverEtiqueta,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final op in const [
                              (mode: 0, label: 'A* Bidir + Held-Karp/SA (F3)'),
                              (mode: 3, label: 'CCH + Held-Karp/SA (F4)'),
                              (mode: 1, label: 'Dijkstra + Voraz (F1)'),
                            ])
                              ChoiceChip(
                                label: Text(
                                  op.label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: widget.grafo.algoritmoRuteo == op.mode
                                        ? Colors.white
                                        : p.textoPrincipal,
                                  ),
                                ),
                                selected: widget.grafo.algoritmoRuteo == op.mode,
                                selectedColor: p.acentoPrimario,
                                backgroundColor: p.fondoHoja,
                                side: BorderSide(color: p.divisor),
                                onSelected: (_) => widget.grafo.fijarAlgoritmoRuteo(op.mode),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (widget.grafo.cchStats.ready) ...[
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _buildMetricaChip(
                                p: p,
                                icono: Icons.account_tree_outlined,
                                titulo: 'CCH Aristas / Altura',
                                valor:
                                    '${widget.grafo.cchStats.cchEdges} E • h=${widget.grafo.cchStats.elimTreeHeight}',
                              ),
                              _buildMetricaChip(
                                p: p,
                                icono: Icons.timer_outlined,
                                titulo: 'CCH Topo / Custom',
                                valor:
                                    '${widget.grafo.cchStats.topologyBuildMs.toStringAsFixed(1)} / ${widget.grafo.cchStats.customizationMs.toStringAsFixed(1)} ms',
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (widget.onAbrirIngenieriaMunicipal != null) ...[
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Navigator.of(context).pop();
                                widget.onAbrirIngenieriaMunicipal!();
                              },
                              icon: Icon(Icons.engineering_rounded, size: 17, color: p.acentoPrimario),
                              label: Text(
                                'Abrir Ingeniería Municipal (MST • Asfaltado • Energía)',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textoPrincipal),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        SearchIndexMetricsCard(
                          stats: widget.grafo.estadisticasBusqueda,
                          ultimaBusquedaUs: widget.grafo.ultimaBusquedaUs,
                          pmtilesListo: GestorMapaOffline.instance.rutaPmtilesLocal != null,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),
                  // Switches de depuración con respuesta visual inmediata
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    secondary: Icon(Icons.grain_rounded, color: p.acentoPrimario),
                    title: Text(
                      'Ver nodos/esquinas del grafo sobre el mapa',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.textoPrincipal,
                      ),
                    ),
                    subtitle: Text(
                      'Renderiza los nodos visibles en la cámara actual.',
                      style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
                    ),
                    value: _nodosActivo,
                    onChanged: _toggleNodos,
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    secondary: Icon(Icons.polyline_rounded, color: p.acentoRuta),
                    title: Text(
                      'Ver malla de aristas del grafo vial',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.textoPrincipal,
                      ),
                    ),
                    subtitle: Text(
                      'Superpone los tramos vectoriales en la vista actual.',
                      style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
                    ),
                    value: _mallaActiva,
                    onChanged: _toggleMalla,
                  ),

                  const SizedBox(height: 8),
                  // Importación manual de GeoJSON (Herramienta exclusiva de Desarrollador)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: p.superficie,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.violetaCatastro.withValues(alpha: 0.45)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.science_outlined, size: 17, color: p.violetaCatastro),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Inyección Manual de GeoJSON (Experimental)',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: p.textoPrincipal,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Carga archivos .geojson locales para pruebas de laboratorio antes de compilarlos al paquete binario OTA.',
                          style: TextStyle(fontSize: 11, color: p.textoSecundario),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.of(context).pop();
                                widget.onSeleccionarArchivoCatastro();
                              },
                              icon: Icon(
                                Icons.upload_file_rounded,
                                size: 16,
                                color: p.violetaCatastro,
                              ),
                              label: Text(
                                'Importar GeoJSON',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: p.textoPrincipal,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(
                                  color: p.violetaCatastro.withValues(alpha: 0.6),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.of(context).pop();
                                widget.onImportarCatastroGeoJson();
                              },
                              icon: Icon(
                                Icons.layers_outlined,
                                size: 16,
                                color: p.acentoPrimario,
                              ),
                              label: Text(
                                'Cargar Catastro Puno',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: p.textoPrincipal,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: p.divisor),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (widget.grafo.capasCatastroCargadas.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ...widget.grafo.capasCatastroCargadas.map(
                            (capa) => Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.folder_zip_outlined,
                                    size: 15,
                                    color: p.violetaCatastro,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      capa,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: p.textoPrincipal,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      Icons.center_focus_strong,
                                      size: 16,
                                      color: p.acentoPrimario,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () {
                                      Navigator.of(context).pop();
                                      widget.onCentrarCapaCatastro(capa);
                                    },
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 16,
                                      color: p.rojoBloqueo,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => widget.grafo.quitarCapaCatastro(capa),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMetricaChip({
    required PaletaOrganic p,
    required IconData icono,
    required String titulo,
    required String valor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: p.superficieElevada,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, size: 15, color: p.acentoPrimario),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                titulo,
                style: TextStyle(fontSize: 10, color: p.textoSecundario),
              ),
              Text(
                valor,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: p.textoPrincipal,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBotonDemoRuta({
    required PaletaOrganic p,
    required IconData icono,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: p.acentoPrimario.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.acentoPrimario.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono, size: 17, color: p.acentoPrimario),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: p.textoPrincipal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChipCierreJiron({
    required PaletaOrganic p,
    required String label,
    required String jiron,
  }) {
    final cerrado = widget.grafo.jironesBloqueados.contains(jiron);
    return FilterChip(
      selected: cerrado,
      showCheckmark: false,
      avatar: Icon(
        cerrado ? Icons.block : Icons.warning_amber_rounded,
        size: 16,
        color: cerrado ? Colors.white : p.rojoBloqueo,
      ),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: cerrado ? Colors.white : p.textoPrincipal,
        ),
      ),
      backgroundColor: p.superficie,
      selectedColor: p.rojoBloqueo,
      side: BorderSide(
        color: cerrado ? p.rojoBloqueo : p.divisor,
      ),
      onSelected: (val) => widget.grafo.alternarBloqueoJiron(jiron, val),
    );
  }
}
