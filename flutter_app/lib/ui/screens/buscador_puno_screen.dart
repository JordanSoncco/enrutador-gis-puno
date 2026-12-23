import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/engine/routing_isolate.dart';
import '../../core/geo_utils.dart';
import '../../core/grafo_vial_puno.dart';
import '../../core/texto_utils.dart';
import '../../features/pois/poi_model.dart';
import '../../features/pois/poi_repository.dart';
import '../../features/search/search_service.dart';
import '../../models/esquina_node.dart';
import '../theme/tema_organic.dart';

enum AccionBusqueda {
  centrarEsquina,
  fijarOrigen,
  agregarParada,
  centrarJiron,
  centrarPunto,
  seleccionarPoi,
}

class ResultadoBusquedaPuno {
  final AccionBusqueda accion;
  final EsquinaNode? esquina;
  final String? jiron;
  final SearchHit? hit;
  final PoiPlace? poi;

  const ResultadoBusquedaPuno({
    required this.accion,
    this.esquina,
    this.jiron,
    this.hit,
    this.poi,
  });
}

class BuscadorPunoScreen extends StatefulWidget {
  final GrafoVialPuno grafo;
  final bool modoAgregarParadaDirecto;
  final PoiRepository? poiRepository;
  final LatLng? puntoReferencia;

  const BuscadorPunoScreen({
    super.key,
    required this.grafo,
    this.modoAgregarParadaDirecto = false,
    this.poiRepository,
    this.puntoReferencia,
  });

  @override
  State<BuscadorPunoScreen> createState() => _BuscadorPunoScreenState();
}

class _BuscadorPunoScreenState extends State<BuscadorPunoScreen> {
  final TextEditingController _ctrl = TextEditingController();
  late final PunoSearchService _searchService;
  late final PoiRepository _poiRepo;
  late final bool _poseePoiRepo;
  String _query = '';
  bool _buscando = false;
  int _consultaSeq = 0;
  PoiCategoria? _categoriaSeleccionada;
  SearchBatchResult _resultado = const SearchBatchResult(hits: [], queryUs: 0.0);
  List<PoiPlace> _poisResultados = const [];

  @override
  void initState() {
    super.initState();
    _searchService = PunoSearchService(widget.grafo);
    if (widget.poiRepository != null) {
      _poiRepo = widget.poiRepository!;
      _poseePoiRepo = false;
    } else {
      _poiRepo = PoiRepository();
      _poseePoiRepo = true;
    }
    _cargarResultados('');
  }

  @override
  void dispose() {
    _searchService.dispose();
    if (_poseePoiRepo) {
      _poiRepo.cerrar();
    }
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _cargarResultados(String q) async {
    if (!mounted) return;
    final int seq = ++_consultaSeq;
    final cleanQ = q.trim();
    setState(() => _buscando = true);

    if (cleanQ.isEmpty) {
      if (_categoriaSeleccionada != null) {
        final pois = await _poiRepo.buscar(
          query: '',
          categoria: _categoriaSeleccionada,
          limit: 25,
          puntoReferencia: widget.puntoReferencia,
        );
        if (!mounted || seq != _consultaSeq) return;
        setState(() {
          _resultado = const SearchBatchResult(hits: [], queryUs: 0.0);
          _poisResultados = pois;
          _buscando = false;
        });
        return;
      }

      // Estado inicial limpio: NO consultar jirones; mostrar únicamente sugerencias compactas (~8-10 ítems).
      final resFut = _searchService.buscar(
        '',
        kindMask: 2,
        limit: 5,
        puntoReferencia: widget.puntoReferencia,
      );
      final poisFut = _poiRepo.buscar(
        query: '',
        categoria: null,
        limit: 5,
        puntoReferencia: widget.puntoReferencia,
      );
      final res = await resFut;
      final pois = await poisFut;
      if (!mounted || seq != _consultaSeq) return;
      setState(() {
        _resultado = res;
        _poisResultados = pois;
        _buscando = false;
      });
      return;
    }

    final resFut = _searchService.buscar(
      cleanQ,
      kindMask: 7,
      limit: 30,
      puntoReferencia: widget.puntoReferencia,
    );
    final poisFut = _poiRepo.buscar(
      query: cleanQ,
      categoria: _categoriaSeleccionada,
      limit: 25,
      puntoReferencia: widget.puntoReferencia,
    );
    final res = await resFut;
    final pois = await poisFut;
    if (!mounted || seq != _consultaSeq) return;
    setState(() {
      _resultado = res;
      _poisResultados = pois;
      _buscando = false;
    });
  }

  void _onQueryChanged(String v) {
    setState(() {
      _query = v;
      _buscando = true;
    });
    final cleanQ = v.trim();
    if (cleanQ.isEmpty) {
      _searchService.cancelarPendiente();
      _cargarResultados('');
      return;
    }
    final int seq = ++_consultaSeq;
    _searchService.programarBusqueda(
      cleanQ,
      kindMask: 7,
      limit: 30,
      puntoReferencia: widget.puntoReferencia,
      delay: const Duration(milliseconds: 55),
      onResults: (res) async {
        final pois = await _poiRepo.buscar(
          query: cleanQ,
          categoria: _categoriaSeleccionada,
          limit: 25,
          puntoReferencia: widget.puntoReferencia,
        );
        if (!mounted || seq != _consultaSeq) return;
        setState(() {
          _resultado = res;
          _poisResultados = pois;
          _buscando = false;
        });
      },
    );
  }

  String? _formatearDistancia(LatLng destino) {
    final ref = widget.puntoReferencia;
    if (ref == null) return null;
    final metros = distanciaHaversine(ref, destino);
    if (!metros.isFinite) return null;
    if (metros < 100.0) {
      return '${metros.round()} m';
    }
    return '${(metros / 1000.0).toStringAsFixed(1)} km';
  }

  EsquinaNode _esquinaDesdeHit(SearchHit h) {
    final existente = widget.grafo.obtenerEsquina(h.id);
    if (existente != null) return existente;
    final esq = EsquinaNode(
      id: h.id,
      nombre: h.nombre,
      posicion: h.punto,
      estaBloqueada: widget.grafo.esNodoBloqueado(h.id),
      esPoi: h.kind == SearchHitKind.poi,
    );
    widget.grafo.esquinas[h.id] = esq;
    return esq;
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final tieneQuery = _query.trim().isNotEmpty;
    final nombresPois = _poisResultados.map((e) => normalizarTexto(e.name)).toSet();
    final lugaresRaw = _resultado.hits.where((h) => h.kind == SearchHitKind.poi).toList();
    final lugares = tieneQuery
        ? lugaresRaw
        : lugaresRaw
            .where((h) => !nombresPois.contains(normalizarTexto(h.nombre)))
            .take(5)
            .toList();
    final catastroCodes = tieneQuery
        ? _resultado.hits.where((h) => h.kind == SearchHitKind.cadastreCode).toList()
        : const <SearchHit>[];
    final jirones = tieneQuery
        ? _resultado.hits.where((h) => h.kind == SearchHitKind.jiron).take(15).toList()
        : const <SearchHit>[];

    return Scaffold(
      backgroundColor: p.fondoHoja,
      appBar: AppBar(
        backgroundColor: p.superficie,
        foregroundColor: p.textoPrincipal,
        elevation: 0,
        titleSpacing: 0,
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          onChanged: _onQueryChanged,
          style: TextStyle(color: p.textoPrincipal, fontSize: 15),
          decoration: InputDecoration(
            hintText: widget.modoAgregarParadaDirecto
                ? 'Buscar parada, ciudad, plaza o calle...'
                : 'Buscar ciudades, lugares o calles (Región Puno)...',
            hintStyle: TextStyle(color: p.textoSecundario, fontSize: 13.5),
            border: InputBorder.none,
            suffixIcon: _query.isNotEmpty
                ? IconButton(
                    icon: Icon(Icons.clear, color: p.textoSecundario, size: 20),
                    onPressed: () {
                      _ctrl.clear();
                      setState(() => _query = '');
                      _cargarResultados('');
                    },
                  )
                : null,
          ),
        ),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: p.superficie,
              border: Border(bottom: BorderSide(color: p.divisor)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final cat in const [
                    PoiCategoria.plaza,
                    PoiCategoria.mercado,
                    PoiCategoria.hospital,
                    PoiCategoria.farmacia,
                    PoiCategoria.universidad,
                    PoiCategoria.colegio,
                    PoiCategoria.restaurante,
                    PoiCategoria.grifo,
                    PoiCategoria.turismo,
                  ]) ...[
                    FilterChip(
                      selected: _categoriaSeleccionada == cat,
                      onSelected: (sel) {
                        setState(() {
                          _categoriaSeleccionada = sel ? cat : null;
                        });
                        _cargarResultados(_query);
                      },
                      avatar: Icon(
                        cat.icono,
                        size: 15,
                        color: _categoriaSeleccionada == cat ? Colors.white : cat.color,
                      ),
                      label: Text(
                        cat.etiqueta,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _categoriaSeleccionada == cat ? Colors.white : p.textoPrincipal,
                        ),
                      ),
                      selectedColor: cat.color,
                      backgroundColor: p.superficieElevada,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(
                        color: _categoriaSeleccionada == cat ? cat.color : p.divisor,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          if (_buscando)
            const LinearProgressIndicator(minHeight: 2),
          if (_resultado.queryUs > 0 || _resultado.hits.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: p.superficie,
                border: Border(bottom: BorderSide(color: p.divisor)),
              ),
              child: Row(
                children: [
                  Icon(Icons.bolt_rounded, size: 13, color: p.acentoRuta),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Autocompletado Árbol B+ + Bloom offline • ${_resultado.queryUs.toStringAsFixed(1)} µs',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: p.textoSecundario,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.grafo,
              builder: (context, _) {
                final totalVacio = !_buscando &&
                    _poisResultados.isEmpty &&
                    lugares.isEmpty &&
                    jirones.isEmpty &&
                    catastroCodes.isEmpty;
                return ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    if (tieneQuery && lugares.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                        child: Text(
                          'CIUDADES Y LUGARES REGIONALES (${lugares.length})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: p.acentoPrimario,
                          ),
                        ),
                      ),
                      ...lugares.map((h) => _buildEsquinaTile(h, p)),
                    ],
                    if (_poisResultados.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                        child: Text(
                          _categoriaSeleccionada != null
                              ? '${_categoriaSeleccionada!.etiqueta.toUpperCase()} (${_poisResultados.length})'
                              : (!tieneQuery && widget.puntoReferencia != null
                                  ? 'LUGARES CERCANOS (${_poisResultados.length})'
                                  : 'LUGARES Y SERVICIOS (${_poisResultados.length})'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: p.acentoRuta,
                          ),
                        ),
                      ),
                      ..._poisResultados.map((poi) => _buildPoiTile(poi, p)),
                    ],
                    if (catastroCodes.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                        child: Text(
                          'CÓDIGOS CATASTRALES (${catastroCodes.length})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: p.violetaCatastro,
                          ),
                        ),
                      ),
                      ...catastroCodes.map((h) => _buildCadastreTile(h, p)),
                    ],
                    if (!tieneQuery && _categoriaSeleccionada == null && lugares.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                        child: Text(
                          'CIUDADES PRINCIPALES (${lugares.length})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: p.textoSecundario,
                          ),
                        ),
                      ),
                      ...lugares.map((h) => _buildEsquinaTile(h, p)),
                    ],
                    if (tieneQuery && jirones.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                        child: Text(
                          'JIRONES Y AVENIDAS (${jirones.length})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: p.textoSecundario,
                          ),
                        ),
                      ),
                      ...jirones.map((h) => _buildJironTile(h, p)),
                    ],
                    if (totalVacio)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Center(
                          child: Text(
                            'No se encontraron lugares ni calles para "$_query".',
                            style: TextStyle(color: p.textoSecundario, fontSize: 13.5),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPoiTile(PoiPlace poi, PaletaOrganic p) {
    final distTxt = _formatearDistancia(poi.punto);
    final partesSub = <String>[
      poi.etiquetaVisible,
      if (poi.address.isNotEmpty) poi.address,
      ?distTxt,
    ];
    return ListTile(
      onTap: () {
        Navigator.of(context).pop(
          ResultadoBusquedaPuno(
            accion: AccionBusqueda.seleccionarPoi,
            poi: poi,
          ),
        );
      },
      leading: CircleAvatar(
        radius: 17,
        backgroundColor: poi.category.color.withValues(alpha: 0.16),
        child: Icon(poi.iconoVisible, size: 18, color: poi.category.color),
      ),
      title: Text(
        poi.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.textoPrincipal, fontSize: 13.5, fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        partesSub.join(' • '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.textoSecundario, fontSize: 11.5),
      ),
      trailing: _buildMiniBtn(
        label: widget.modoAgregarParadaDirecto ? '+ Parada' : 'Ver',
        color: poi.category.color,
        onTap: () => Navigator.of(context).pop(
          ResultadoBusquedaPuno(
            accion: AccionBusqueda.seleccionarPoi,
            poi: poi,
          ),
        ),
      ),
    );
  }

  Widget _buildCadastreTile(SearchHit hit, PaletaOrganic p) {
    final distTxt = _formatearDistancia(hit.punto);
    return ListTile(
      onTap: () {
        Navigator.of(context).pop(
          ResultadoBusquedaPuno(
            accion: AccionBusqueda.centrarPunto,
            hit: hit,
          ),
        );
      },
      leading: CircleAvatar(
        radius: 17,
        backgroundColor: p.violetaCatastro.withValues(alpha: 0.16),
        child: Icon(Icons.qr_code_2_rounded, size: 18, color: p.violetaCatastro),
      ),
      title: Text(
        hit.nombre,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.textoPrincipal, fontSize: 13.5, fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        distTxt != null
            ? 'Catastro Municipal • ${hit.subtitulo} • $distTxt'
            : 'Catastro Municipal • ${hit.subtitulo}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.textoSecundario, fontSize: 11.5),
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: p.violetaCatastro.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          'COD_CAT',
          style: TextStyle(color: p.violetaCatastro, fontSize: 10, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  Widget _buildEsquinaTile(SearchHit hit, PaletaOrganic p) {
    final esq = _esquinaDesdeHit(hit);
    final bloq = widget.grafo.esNodoBloqueado(esq.id);
    final esAprox = hit.subtitulo.startsWith('Coincidencia aproximada (PD)');
    final distTxt = _formatearDistancia(hit.punto);
    return ListTile(
      onTap: () {
        Navigator.of(context).pop(
          ResultadoBusquedaPuno(
            accion: widget.modoAgregarParadaDirecto
                ? AccionBusqueda.agregarParada
                : AccionBusqueda.centrarEsquina,
            esquina: esq,
            hit: hit,
          ),
        );
      },
      leading: CircleAvatar(
        radius: 17,
        backgroundColor: bloq
            ? p.rojoBloqueo.withValues(alpha: 0.16)
            : (esq.esPoi ? p.acentoPrimario.withValues(alpha: 0.16) : p.superficieElevada),
        child: Icon(
          bloq ? Icons.block : (esq.esPoi ? Icons.place_rounded : Icons.signpost_rounded),
          size: 18,
          color: bloq ? p.rojoBloqueo : (esq.esPoi ? p.acentoPrimario : p.textoSecundario),
        ),
      ),
      title: Text(
        esq.nombre,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.textoPrincipal, fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        esAprox
            ? (distTxt != null
                ? 'Sugerencia aproximada • $distTxt'
                : 'Sugerencia aproximada')
            : (distTxt != null
                ? '${hit.subtitulo} • $distTxt'
                : '${hit.subtitulo} • Región Puno'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: esAprox ? p.acentoPrimario : p.textoSecundario,
          fontSize: 11.5,
          fontWeight: esAprox ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildMiniBtn(
            label: 'Origen',
            color: p.acentoPrimario,
            onTap: () => Navigator.of(context).pop(
              ResultadoBusquedaPuno(accion: AccionBusqueda.fijarOrigen, esquina: esq),
            ),
          ),
          const SizedBox(width: 6),
          _buildMiniBtn(
            label: '+ Parada',
            color: p.acentoRuta,
            onTap: () => Navigator.of(context).pop(
              ResultadoBusquedaPuno(accion: AccionBusqueda.agregarParada, esquina: esq),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildJironTile(SearchHit hit, PaletaOrganic p) {
    final jiron = hit.nombre;
    final bloqueado = widget.grafo.jironesBloqueados.contains(jiron);
    final distTxt = _formatearDistancia(hit.punto);
    final esAprox = hit.subtitulo.startsWith('Coincidencia aproximada (PD)');
    final sufixDist = distTxt != null ? ' • $distTxt' : '';
    return ListTile(
      onTap: () {
        Navigator.of(context).pop(
          ResultadoBusquedaPuno(accion: AccionBusqueda.centrarJiron, jiron: jiron, hit: hit),
        );
      },
      leading: CircleAvatar(
        radius: 17,
        backgroundColor: bloqueado ? p.rojoBloqueo.withValues(alpha: 0.18) : p.superficieElevada,
        child: Icon(
          bloqueado ? Icons.remove_road_rounded : Icons.add_road_rounded,
          size: 18,
          color: bloqueado ? p.rojoBloqueo : p.textoSecundario,
        ),
      ),
      title: Text(
        jiron,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: bloqueado ? p.rojoBloqueo : p.textoPrincipal,
          fontSize: 13.5,
          fontWeight: bloqueado ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
      subtitle: Text(
        bloqueado
            ? 'Vía cerrada al tránsito (${hit.aux} cuadras)$sufixDist'
            : (esAprox
                ? 'Sugerencia aproximada · ${hit.aux} cuadras$sufixDist'
                : 'Habilitada · ${hit.aux} cuadras$sufixDist · Toca para centrar'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: bloqueado
              ? p.rojoBloqueo
              : (esAprox ? p.acentoPrimario : p.textoSecundario),
          fontSize: 11.5,
        ),
      ),
      trailing: Switch.adaptive(
        value: bloqueado,
        activeTrackColor: p.rojoBloqueo.withValues(alpha: 0.55),
        activeThumbColor: p.rojoBloqueo,
        onChanged: (val) => widget.grafo.alternarBloqueoJiron(jiron, val),
      ),
    );
  }

  Widget _buildMiniBtn({
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Text(
          label,
          style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
