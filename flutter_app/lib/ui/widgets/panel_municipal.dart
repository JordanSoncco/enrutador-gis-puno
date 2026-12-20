import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/engine/routing_isolate.dart';
import '../../models/calle_edge.dart';
import '../../models/esquina_node.dart';
import '../theme/tema_organic.dart';

enum HerramientaMunicipal {
  ninguna,
  bloquearCuadra,
  bloquearJiron,
  bloquearEsquina,
  trazarNuevaCalle,
}

class PanelMunicipal extends StatefulWidget {
  final Map<int, EsquinaNode> esquinas;
  final List<CalleEdge> calles;
  final Set<String> jirones;
  final Set<String> jironesBloqueados;
  final Set<int> esquinasBloqueadas;
  final Set<String> callesBloqueadas;
  final HerramientaMunicipal herramientaActiva;
  final ValueChanged<HerramientaMunicipal> onHerramientaChanged;
  final void Function(int a, int b, bool estado) onToggleBloqueoCalle;
  final void Function(int id, bool estado) onToggleBloqueoEsquina;
  final void Function(String jiron, bool estado) onToggleBloqueoJiron;
  final VoidCallback onRestablecerBloqueos;
  final ValueChanged<String> onCentrarJiron;
  final Future<SearchBatchResult> Function(String query, int limit) onBuscarJironesAsync;
  final bool actualizacionCatastroDisponible;
  final int versionCatastroLocal;
  final VoidCallback onAplicarActualizacionCatastro;
  final void Function(CalleEdge calle)? onEliminarCalleManual;
  final VoidCallback? onDeshacer;

  const PanelMunicipal({
    super.key,
    required this.esquinas,
    required this.calles,
    required this.jirones,
    required this.jironesBloqueados,
    required this.esquinasBloqueadas,
    required this.callesBloqueadas,
    required this.herramientaActiva,
    required this.onHerramientaChanged,
    required this.onToggleBloqueoCalle,
    required this.onToggleBloqueoEsquina,
    required this.onToggleBloqueoJiron,
    required this.onRestablecerBloqueos,
    required this.onCentrarJiron,
    required this.onBuscarJironesAsync,
    required this.actualizacionCatastroDisponible,
    required this.versionCatastroLocal,
    required this.onAplicarActualizacionCatastro,
    this.onEliminarCalleManual,
    this.onDeshacer,
  });

  @override
  State<PanelMunicipal> createState() => _PanelMunicipalState();
}

class _PanelMunicipalState extends State<PanelMunicipal> {
  final TextEditingController _filtroJironCtrl = TextEditingController();
  String _queryJiron = '';
  int _limiteVisible = 15;
  Timer? _debounce;
  List<String> _jironesFiltrados = const [];

  @override
  void initState() {
    super.initState();
  }

  @override
  void didUpdateWidget(covariant PanelMunicipal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_queryJiron.trim().isNotEmpty &&
        (oldWidget.jirones.length != widget.jirones.length ||
            oldWidget.jironesBloqueados.length != widget.jironesBloqueados.length)) {
      _ejecutarBusquedaJirones(_queryJiron);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _filtroJironCtrl.dispose();
    super.dispose();
  }

  Future<void> _ejecutarBusquedaJirones(String q) async {
    final cleanQ = q.trim();
    if (cleanQ.isEmpty) {
      if (!mounted) return;
      setState(() {
        _jironesFiltrados = const [];
      });
      return;
    }
    final res = await widget.onBuscarJironesAsync(cleanQ, _limiteVisible + 15);
    if (!mounted) return;
    setState(() {
      _jironesFiltrados = res.hits.map((h) => h.nombre).toList();
    });
  }

  void _onQueryChanged(String v) {
    _debounce?.cancel();
    if (v.trim().isEmpty) {
      setState(() {
        _queryJiron = '';
        _limiteVisible = 15;
        _jironesFiltrados = const [];
      });
      return;
    }
    setState(() {
      _queryJiron = v;
      _limiteVisible = 15;
    });
    _debounce = Timer(const Duration(milliseconds: 55), () => _ejecutarBusquedaJirones(v));
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final totalBloqueos = widget.jironesBloqueados.length +
        widget.callesBloqueadas.length +
        widget.esquinasBloqueadas.length;

    final callesManuales = widget.calles.where((c) => c.fuente == 'manual').toList();

    final jironesOrdenados = _jironesFiltrados;
    final cantidadAMostrar =
        jironesOrdenados.length > _limiteVisible ? _limiteVisible : jironesOrdenados.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. Banner discreto de actualización catastral OTA (Flujo manifest.json -> binario)
        if (widget.actualizacionCatastroDisponible) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.acentoPrimario.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.acentoPrimario.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                Icon(Icons.cloud_download_outlined, color: p.acentoPrimario, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Nueva actualización de calles de Puno disponible',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: p.textoPrincipal,
                        ),
                      ),
                      Text(
                        'Paquete catastral municipal v2.0 (ligero • recarga inmediata)',
                        style: TextStyle(fontSize: 11, color: p.textoSecundario),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: widget.onAplicarActualizacionCatastro,
                  style: TextButton.styleFrom(
                    backgroundColor: p.acentoPrimario,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text(
                    'Actualizar',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ],

        // 2. Cabecera Herramientas de Gestión Vial
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'GESTIÓN DE TRÁNSITO Y NUEVAS VÍAS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: p.textoSecundario,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (widget.herramientaActiva != HerramientaMunicipal.ninguna)
              TextButton.icon(
                onPressed: () => widget.onHerramientaChanged(HerramientaMunicipal.ninguna),
                icon: Icon(Icons.close, size: 15, color: p.acentoPrimario),
                label: Text(
                  'Desactivar',
                  style: TextStyle(fontSize: 11.5, color: p.acentoPrimario),
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),

        // 3. Rejilla de 4 herramientas interactivas
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _buildBotonHerramienta(
              p: p,
              herramienta: HerramientaMunicipal.bloquearCuadra,
              icono: Icons.remove_road_rounded,
              titulo: 'Bloquear Cuadra',
              colorActivo: p.rojoBloqueo,
            ),
            _buildBotonHerramienta(
              p: p,
              herramienta: HerramientaMunicipal.bloquearJiron,
              icono: Icons.block_rounded,
              titulo: 'Cerrar Jirón/Av.',
              colorActivo: p.rojoBloqueo,
            ),
            _buildBotonHerramienta(
              p: p,
              herramienta: HerramientaMunicipal.bloquearEsquina,
              icono: Icons.wrong_location_rounded,
              titulo: 'Cerrar Esquina',
              colorActivo: p.rojoBloqueo,
            ),
            _buildBotonHerramienta(
              p: p,
              herramienta: HerramientaMunicipal.trazarNuevaCalle,
              icono: Icons.add_road_rounded,
              titulo: 'Dibujar Calle',
              colorActivo: p.violetaCatastro,
            ),
          ],
        ),

        // Resumen de bloqueos activos
        if (totalBloqueos > 0) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: p.rojoBloqueo.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.rojoBloqueo.withValues(alpha: 0.6)),
            ),
            child: Row(
              children: [
                Icon(Icons.traffic_rounded, color: p.rojoBloqueo, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$totalBloqueos cierres activos (${widget.jironesBloqueados.length} av., ${widget.callesBloqueadas.length} cuadras, ${widget.esquinasBloqueadas.length} esq.)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: p.textoPrincipal,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: widget.onRestablecerBloqueos,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(
                    'Reabrir todo',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: p.rojoBloqueo,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Calles nuevas dibujadas manualmente en la sesión
        if (callesManuales.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'NUEVAS CALLES REGISTRADAS (${callesManuales.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: p.textoSecundario,
                ),
              ),
              if (widget.onDeshacer != null)
                TextButton.icon(
                  onPressed: widget.onDeshacer,
                  icon: Icon(Icons.undo_rounded, size: 15, color: p.violetaCatastro),
                  label: Text(
                    'Deshacer',
                    style: TextStyle(fontSize: 11.5, color: p.violetaCatastro),
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                ),
            ],
          ),
          ...callesManuales.map((c) => Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: p.violetaCatastro.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.violetaCatastro.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.add_road_rounded, size: 16, color: p.violetaCatastro),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${c.nombreJiron} (${c.metros.toStringAsFixed(0)} m)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: p.textoPrincipal,
                        ),
                      ),
                    ),
                    if (widget.onEliminarCalleManual != null)
                      IconButton(
                        icon: Icon(Icons.delete_outline_rounded, size: 17, color: p.rojoBloqueo),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => widget.onEliminarCalleManual!(c),
                      ),
                  ],
                ),
              )),
        ],

        const SizedBox(height: 14),
        Divider(color: p.divisor, height: 1),
        const SizedBox(height: 12),

        // 4. Buscador C++ B+Tree de jirones integrado en el flujo de la hoja
        Text(
          _queryJiron.trim().isEmpty
              ? (widget.jironesBloqueados.isNotEmpty
                  ? 'JIRONES CERRADOS ACTIVOS (${widget.jironesBloqueados.length})'
                  : 'BUSCADOR DE CALLES Y AVENIDAS')
              : 'CALLES Y AVENIDAS (${jironesOrdenados.length})',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
            color: p.textoSecundario,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _filtroJironCtrl,
          onChanged: _onQueryChanged,
          style: TextStyle(fontSize: 13.5, color: p.textoPrincipal),
          decoration: InputDecoration(
            hintText: 'Buscar calle o avenida (ej. Bolívar, Lima)...',
            hintStyle: TextStyle(fontSize: 12.5, color: p.textoSecundario),
            prefixIcon: Icon(Icons.search_rounded, size: 19, color: p.acentoPrimario),
            suffixIcon: _queryJiron.isNotEmpty
                ? IconButton(
                    icon: Icon(Icons.clear_rounded, size: 18, color: p.textoSecundario),
                    onPressed: () {
                      _filtroJironCtrl.clear();
                      _onQueryChanged('');
                    },
                  )
                : null,
            filled: true,
            fillColor: p.superficie,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: p.divisor),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: p.divisor),
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Lista limpia: con filtro vacío muestra solo jirones bloqueados activos + guía breve
        Material(
          color: p.superficie,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.divisor),
          ),
          clipBehavior: Clip.antiAlias,
          child: _queryJiron.trim().isEmpty
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.jironesBloqueados.isNotEmpty) ...[
                      for (final entry in (widget.jironesBloqueados.toList()..sort()).asMap().entries) ...[
                        if (entry.key > 0) Divider(color: p.divisor, height: 1),
                        _FilaJironSwitch(
                          jiron: entry.value,
                          bloqueado: true,
                          paleta: p,
                          onCentrar: () => widget.onCentrarJiron(entry.value),
                          onToggle: (val) => widget.onToggleBloqueoJiron(entry.value, val),
                        ),
                      ],
                      Divider(color: p.divisor, height: 1),
                    ],
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, size: 17, color: p.textoSecundario),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Escribe el nombre de un jirón o avenida para buscarlo y gestionar cierres viales.',
                              style: TextStyle(fontSize: 12, color: p.textoSecundario),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : (jironesOrdenados.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(
                        child: Text(
                          'No se encontraron jirones para "$_queryJiron".',
                          style: TextStyle(fontSize: 12.5, color: p.textoSecundario),
                        ),
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < cantidadAMostrar; i++) ...[
                          if (i > 0) Divider(color: p.divisor, height: 1),
                          _FilaJironSwitch(
                            jiron: jironesOrdenados[i],
                            bloqueado:
                                widget.jironesBloqueados.contains(jironesOrdenados[i]),
                            paleta: p,
                            onCentrar: () => widget.onCentrarJiron(jironesOrdenados[i]),
                            onToggle: (val) =>
                                widget.onToggleBloqueoJiron(jironesOrdenados[i], val),
                          ),
                        ],
                        if (jironesOrdenados.length > cantidadAMostrar) ...[
                          Divider(color: p.divisor, height: 1),
                          InkWell(
                            onTap: () {
                              setState(() => _limiteVisible += 25);
                              _ejecutarBusquedaJirones(_queryJiron);
                            },
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Center(
                                child: Text(
                                  'Mostrar más jirones (${jironesOrdenados.length - cantidadAMostrar} restantes)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: p.acentoPrimario,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    )),
        ),
      ],
    );
  }

  Widget _buildBotonHerramienta({
    required PaletaOrganic p,
    required HerramientaMunicipal herramienta,
    required IconData icono,
    required String titulo,
    required Color colorActivo,
  }) {
    final activo = widget.herramientaActiva == herramienta;
    return InkWell(
      onTap: () {
        widget.onHerramientaChanged(
          activo ? HerramientaMunicipal.ninguna : herramienta,
        );
      },
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: activo ? colorActivo : p.superficie,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: activo ? colorActivo : p.divisor,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icono,
              size: 17,
              color: activo ? Colors.white : colorActivo,
            ),
            const SizedBox(width: 6),
            Text(
              titulo,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: activo ? Colors.white : p.textoPrincipal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilaJironSwitch extends StatelessWidget {
  final String jiron;
  final bool bloqueado;
  final PaletaOrganic paleta;
  final VoidCallback onCentrar;
  final ValueChanged<bool> onToggle;

  const _FilaJironSwitch({
    required this.jiron,
    required this.bloqueado,
    required this.paleta,
    required this.onCentrar,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      onTap: onCentrar,
      leading: IconButton(
        icon: Icon(
          Icons.my_location_rounded,
          size: 18,
          color: bloqueado ? paleta.rojoBloqueo : paleta.acentoPrimario,
        ),
        tooltip: 'Centrar en $jiron',
        onPressed: onCentrar,
        visualDensity: VisualDensity.compact,
      ),
      title: Text(
        jiron,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: bloqueado ? FontWeight.w800 : FontWeight.w600,
          color: bloqueado ? paleta.rojoBloqueo : paleta.textoPrincipal,
        ),
      ),
      subtitle: Text(
        bloqueado ? 'Cerrado al tránsito' : 'Habilitado',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          color: bloqueado ? paleta.rojoBloqueo : paleta.textoSecundario,
        ),
      ),
      trailing: Switch.adaptive(
        value: bloqueado,
        activeTrackColor: paleta.rojoBloqueo.withValues(alpha: 0.55),
        activeThumbColor: paleta.rojoBloqueo,
        onChanged: onToggle,
      ),
    );
  }
}
