import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:latlong2/latlong.dart';

import '../../core/branding/app_assets.dart';
import '../../core/geo_utils.dart';
import '../../core/gestor_mapa_offline.dart';
import '../../core/grafo_vial_puno.dart';
import '../../core/servicio_brujula.dart';
import '../../core/servicio_ubicacion.dart';
import '../../features/diagnostics/diagnostics_widgets.dart';
import '../../features/municipal/municipal_controller.dart';
import '../../features/navigation/navigation_session_controller.dart';
import '../../features/navigation/voice_guidance_service.dart';
import '../../features/pois/poi_image_cache_service.dart';
import '../../features/pois/poi_model.dart';
import '../../features/pois/poi_repository.dart';
import '../../features/routing/driver_controller.dart';
import '../../map/map_style_builder.dart';
import '../../map/mapa_viewport_adapter.dart';
import '../../map/maplibre_viewport.dart';
import '../../models/modo_transporte.dart';
import '../../models/resaltado_busqueda.dart';
import '../theme/tema_organic.dart';
import '../widgets/boton_brujula.dart';
import '../widgets/globos_eta_ruta.dart';
import '../widgets/navigation_hud_overlay.dart';
import '../widgets/panel_conductor.dart';
import '../widgets/panel_demostracion.dart';
import '../widgets/panel_municipal.dart';
import '../widgets/poi_callout_card.dart';
import 'buscador_puno_screen.dart';

enum ModoOperacion {
  conductor,
  municipal,
}

class MapaPunoScreen extends StatefulWidget {
  final bool mostrarTeselas;
  final GrafoVialPuno? grafoExterno;
  final MapaViewportBuilder? viewportBuilder;
  final PoiRepository? poiRepository;
  final PoiImageCacheService? poiImageCache;

  const MapaPunoScreen({
    super.key,
    this.mostrarTeselas = true,
    this.grafoExterno,
    this.viewportBuilder,
    this.poiRepository,
    this.poiImageCache,
  });

  @override
  State<MapaPunoScreen> createState() => _MapaPunoScreenState();
}

class _MapaPunoScreenState extends State<MapaPunoScreen> {
  final DraggableScrollableController _sheetController = DraggableScrollableController();
  MapaViewportController? _viewport;
  late final GrafoVialPuno _grafo;
  late final bool _poseeGrafo;
  late final DriverController _driverCtrl;
  late final MunicipalController _municipalCtrl;

  static const LatLng _centroPuno = LatLng(-15.8385, -70.0219);
  static const double _minZoomPeru = 4.5;
  static const double _maxZoomPuno = 19.0;
  static const GeoBounds _limitesPeru = GeoBounds.peru;

  ModoOperacion _modoOperacion = ModoOperacion.conductor;
  ModoTransporte _modoTransporte = ModoTransporte.auto;
  ModoClicConductor _modoClicConductor = ModoClicConductor.agregarEntrega;
  HerramientaMunicipal _herramientaMunicipal = HerramientaMunicipal.ninguna;

  EngancheVial? _engancheInicioNuevaCalle;
  LatLng? _cursorMapaLatLng;
  List<LatLng>? _hoverLinePts;
  String? _hoverKey;

  bool _mostrarMallaVial = false;
  bool _mostrarNodosGrafo = false;
  bool _navegacionActiva = false;
  final ValueNotifier<double> _fraccionHoja = ValueNotifier<double>(0.48);
  final ValueNotifier<int> _camaraTick = ValueNotifier<int>(0);

  EstadoUbicacionGps _estadoGps = EstadoUbicacionGps.inactivo;
  LecturaGps? _lecturaGpsActual;
  StreamSubscription<LecturaGps>? _subGps;
  StreamSubscription<double>? _subBrujula;
  double _bearingCamara = 0.0;
  double? _rumboDispositivoGrados;
  Timer? _debounceCamara;
  Timer? _debouncePois;
  GeoBounds _boundsVisiblesCache = GeoBounds.punoRegion;
  LatLng _centroCamaraCache = _centroPuno;
  double _zoomActualCache = 14.8;

  late final PoiRepository _poiRepo;
  late final bool _poseePoiRepo;
  late final PoiImageCacheService _poiImageCache;
  late final VoiceGuidanceService _voiceService;
  late final NavigationSessionController _navController;
  List<PoiPlace> _poisVisibles = const [];
  PoiPlace? _poiSeleccionado;
  ResaltadoBusqueda? _resaltadoBusqueda;
  int _resaltadoSeq = 0;
  bool _modoSatelite = false;
  bool _onewayInicializado = false;

  bool get _estaEnExploracion =>
      !_navegacionActiva &&
      _modoOperacion == ModoOperacion.conductor &&
      !_grafo.modoRepartidor &&
      _grafo.entregasSeleccionadas.isEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.grafoExterno != null) {
      _grafo = widget.grafoExterno!;
      _poseeGrafo = false;
    } else {
      _grafo = GrafoVialPuno();
      _poseeGrafo = true;
      _grafo.cargarRedVialDePuno(cargarRutaInicial: false);
    }
    if (widget.poiRepository != null) {
      _poiRepo = widget.poiRepository!;
      _poseePoiRepo = false;
    } else {
      _poiRepo = PoiRepository();
      _poseePoiRepo = true;
    }
    _poiImageCache = widget.poiImageCache ?? PoiImageCacheService();
    _voiceService = VoiceGuidanceService();
    _navController = NavigationSessionController(
      voz: _voiceService,
      onFueraDeRuta: _recalcularDesdeDesvio,
    )..addListener(_onNavControllerChanged);
    _driverCtrl = DriverController(_grafo);
    _municipalCtrl = MunicipalController(_grafo);
    _grafo.addListener(_onGrafoChanged);
    GestorMapaOffline.instance.addListener(_onGrafoChanged);
    unawaited(ServicioUbicacion.inicializarPoligonoPuno());
    unawaited(_poiRepo.inicializar().then((_) {
      if (mounted) unawaited(_refrescarPoisVisibles());
    }));
    _iniciarStreamBrujula();
  }

  @override
  void dispose() {
    _debounceCamara?.cancel();
    _debouncePois?.cancel();
    _subGps?.cancel();
    _subBrujula?.cancel();
    _navController.removeListener(_onNavControllerChanged);
    _navController.dispose();
    GestorMapaOffline.instance.removeListener(_onGrafoChanged);
    _grafo.removeListener(_onGrafoChanged);
    if (_poseeGrafo) {
      _grafo.dispose();
    }
    if (_poseePoiRepo) {
      unawaited(_poiRepo.cerrar());
    }
    _fraccionHoja.dispose();
    _camaraTick.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  void _onGrafoChanged() {
    if (!mounted) return;
    if (!_onewayInicializado && _grafo.totalCallesGrafo > 0) {
      _onewayInicializado = true;
      unawaited(_grafo.refrescarOnewayBboxAsync(
        _boundsVisiblesCache,
        habilitar: _zoomActualCache >= 14.5,
      ));
    }
    if (_navegacionActiva &&
        _navController.activa &&
        _navController.recalculando &&
        _grafo.puntosPolilineaActiva.length >= 2) {
      _navController.actualizarRutaRecalculada(
        ruta: _grafo.rutaResultado,
        modo: _modoTransporte,
        polilineaActiva: _grafo.puntosPolilineaActiva,
        instruccionesActivas: _grafo.instruccionesActivas,
        distanciaOverride: _grafo.distanciaActiva,
        duracionOverrideSegs: _grafo.duracionActivaSegundos,
      );
    }
    setState(() {});
  }

  void _onNavControllerChanged() {
    if (!mounted) return;
    if (_navController.activa &&
        _navController.camaraCentrada &&
        _navController.posicionActual != null) {
      unawaited(_viewport?.animateTo(
        center: _navController.posicionActual,
        zoom: 17.5,
        bearing: _navController.rumboActualGrados,
        pitch: 50.0,
        duration: const Duration(milliseconds: 220),
      ));
    }
    setState(() {});
  }

  Future<void> _recalcularDesdeDesvio(LatLng pos) async {
    final idNuevo = await _grafo.resolverToqueConductorAsync(
      pos,
      tolEsquinaM: 35.0,
      tolCalleM: 90.0,
    );
    if (!mounted || idNuevo == null) return;
    if (idNuevo != _grafo.origenSeleccionado) {
      _grafo.fijarOrigen(idNuevo);
    } else {
      _grafo.recalcularRuta();
    }
  }

  double _toleranciaMetros(double px) {
    final zoom = _viewport?.zoom ?? _zoomActualCache;
    final lat = _viewport?.center.latitude ?? _centroPuno.latitude;
    return (px * metrosPorPixel(lat, zoom)).clamp(4.0, 85.0);
  }

  void _animarHojaA(double size) {
    if (!_sheetController.isAttached) return;
    _sheetController.animateTo(
      size.clamp(0.15, 0.88),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _limpiarResaltadoBusqueda({bool cerrarCallout = true}) {
    _resaltadoSeq++;
    _resaltadoBusqueda = null;
    if (cerrarCallout) {
      _poiSeleccionado = null;
    }
  }

  void _encuadrarLimitesResaltado(
    GeoBounds? limites,
    LatLng centroFallback, {
    double zoomFallback = 16.5,
  }) {
    final tieneExtension = limites != null &&
        ((limites.north - limites.south).abs() > 1e-5 ||
            (limites.east - limites.west).abs() > 1e-5);
    if (tieneExtension && _viewport != null) {
      final alto = MediaQuery.maybeOf(context)?.size.height ?? 720.0;
      final bottomPad = _estaEnExploracion
          ? 124.0
          : (alto * _fraccionHoja.value.clamp(0.18, 0.52)) + 48.0;
      final topPad = _modoOperacion == ModoOperacion.municipal ? 84.0 : 175.0;
      _centroCamaraCache = limites.center;
      unawaited(
        _viewport!.fitBounds(
          limites,
          padding: EdgeInsets.fromLTRB(48.0, topPad, 48.0, bottomPad),
          maxZoom: 17.4,
        ),
      );
      return;
    }
    _moverCamaraSegura(centroFallback, zoomFallback);
  }

  void _cambiarHerramientaMunicipal(HerramientaMunicipal h) {
    setState(() {
      _herramientaMunicipal = h;
      _engancheInicioNuevaCalle = null;
      _hoverLinePts = null;
      if (h != HerramientaMunicipal.ninguna) {
        _modoOperacion = ModoOperacion.municipal;
        _limpiarResaltadoBusqueda();
      }
    });
    if (h != HerramientaMunicipal.ninguna) {
      _animarHojaA(0.15);
    }
  }

  void _activarHerramientaDibujarCalle() {
    setState(() {
      _modoOperacion = ModoOperacion.municipal;
      _herramientaMunicipal = HerramientaMunicipal.trazarNuevaCalle;
      _engancheInicioNuevaCalle = null;
      _navegacionActiva = false;
      _limpiarResaltadoBusqueda();
    });
    _animarHojaA(0.15);
  }

  void _onTeclaEscape() {
    if (_engancheInicioNuevaCalle != null) {
      setState(() => _engancheInicioNuevaCalle = null);
      _mostrarNotificacionMapa('Trazo de vía cancelado.', esAlerta: false);
    } else if (_herramientaMunicipal != HerramientaMunicipal.ninguna) {
      setState(() => _herramientaMunicipal = HerramientaMunicipal.ninguna);
      _mostrarNotificacionMapa('Herramienta desactivada.', esAlerta: false);
    } else if (_navegacionActiva) {
      _salirNavegacionActiva();
    } else if (_resaltadoBusqueda != null || _poiSeleccionado != null) {
      setState(() => _limpiarResaltadoBusqueda());
    }
  }

  Future<void> _onHoverMapa(LatLng latLng) async {
    if (_modoOperacion != ModoOperacion.municipal &&
        _herramientaMunicipal == HerramientaMunicipal.ninguna) {
      return;
    }
    if (_herramientaMunicipal == HerramientaMunicipal.trazarNuevaCalle &&
        _engancheInicioNuevaCalle != null) {
      setState(() => _cursorMapaLatLng = latLng);
      return;
    }
    final snap = await _grafo.buscarCalleRTreeAsync(latLng, maxMetros: _toleranciaMetros(18.0));
    if (!mounted) return;
    final key = snap == null ? null : '${snap.uExt}-${snap.vExt}';
    if (key != _hoverKey) {
      LatLng? pA;
      LatLng? pB;
      if (snap != null && _grafo.usaIsolateNativo) {
        final a = await _grafo.isolateClient.obtenerCoordNodo(snap.uExt);
        final b = await _grafo.isolateClient.obtenerCoordNodo(snap.vExt);
        pA = a?.punto;
        pB = b?.punto;
      } else if (snap != null) {
        pA = _grafo.obtenerEsquina(snap.uExt)?.posicion;
        pB = _grafo.obtenerEsquina(snap.vExt)?.posicion;
      }
      if (!mounted) return;
      setState(() {
        _cursorMapaLatLng = latLng;
        _hoverKey = key;
        _hoverLinePts = (pA != null && pB != null) ? [pA, pB] : null;
      });
    }
  }

  Future<void> _onMapaTap(LatLng latLng) async {
    if (!ServicioUbicacion.estaEnRegionPuno(latLng)) {
      _mostrarNotificacionMapa(
        'Navegación offline disponible actualmente solo en la Región Puno',
        esAlerta: false,
      );
      return;
    }

    if (_herramientaMunicipal != HerramientaMunicipal.ninguna) {
      if (_herramientaMunicipal == HerramientaMunicipal.trazarNuevaCalle) {
        await _procesarToqueDibujarNuevaCalle(latLng);
      } else {
        final res = await _municipalCtrl.ejecutarHerramienta(
          herramienta: _herramientaMunicipal,
          latLng: latLng,
          tolM: _toleranciaMetros(24.0),
        );
        if (!mounted) return;
        if (res.mensaje.isNotEmpty) {
          _mostrarNotificacionMapa(res.mensaje, esAlerta: res.esAlerta);
        }
        if (res.recalcular) {
          _verificarYMostrarAlertaInalcanzables();
        }
      }
      return;
    }

    if (_modoOperacion == ModoOperacion.municipal) {
      final snap = await _grafo.buscarCalleRTreeAsync(latLng, maxMetros: _toleranciaMetros(22.0));
      if (!mounted || snap == null) return;
      _mostrarNotificacionMapa(
        '${snap.nombreJiron} (${snap.metrosArista.toStringAsFixed(0)} m) • ${snap.isBlocked ? "CERRADA" : "Habilitada"}',
        esAlerta: snap.isBlocked,
      );
      return;
    }

    // Permitir tocar la ruta alternativa gris para seleccionarla directamente
    if (!_grafo.modoRepartidor && _grafo.rutaResultado.alternativa != null) {
      final altPts = _grafo.usarRutaAlternativa
          ? _grafo.rutaResultado.puntosPolilinea
          : _grafo.rutaResultado.alternativa!.puntosPolilinea;
      final priPts = _grafo.puntosPolilineaActiva;
      if (altPts.length >= 2 && priPts.length >= 2) {
        final dAlt =
            proyectarPuntoEnPolilinea(latLng, altPts)?.distanciaMetros ??
                double.infinity;
        final dPri =
            proyectarPuntoEnPolilinea(latLng, priPts)?.distanciaMetros ??
                double.infinity;
        if (dAlt <= _toleranciaMetros(22.0) && dAlt < dPri) {
          _grafo.seleccionarRutaAlternativa(!_grafo.usarRutaAlternativa);
          return;
        }
      }
    }

    // Permitir tocar un lugar/servicio (POI) visible para abrir su tarjeta flotante
    if (_modoOperacion == ModoOperacion.conductor && !_grafo.modoRepartidor && _zoomActualCache >= 12.8) {
      final poi = _poisVisibles.isNotEmpty
          ? _buscarPoiVisibleEnToque(latLng)
          : await _poiRepo.buscarMasCercano(
              latLng,
              radioMetros: _toleranciaMetros(18.0),
            );
      if (!mounted) return;
      if (poi != null) {
        setState(() {
          _poiSeleccionado = poi;
          _resaltadoBusqueda = ResaltadoBusqueda.puntual(
            tipo: TipoResaltadoBusqueda.poi,
            titulo: poi.name,
            subtitulo: poi.address,
            punto: poi.punto,
          );
        });
        return;
      }
    }

    // En modo normal (Exploracion o vista previa A->B): nunca acumula paradas al tocar.
    // Un toque vacio cierra el callout/resaltado abierto; un nuevo toque inspecciona y resalta la calle.
    if (!_grafo.modoRepartidor) {
      if (_poiSeleccionado != null || _resaltadoBusqueda != null) {
        setState(() => _limpiarResaltadoBusqueda());
        return;
      }
      final seq = ++_resaltadoSeq;
      final snap = await _grafo.buscarCalleRTreeAsync(latLng, maxMetros: _toleranciaMetros(26.0));
      if (!mounted || seq != _resaltadoSeq) return;
      if (snap != null) {
        final rawNombre = snap.nombreJiron.trim();
        final esViaGenerica = rawNombre.isEmpty ||
            rawNombre.toLowerCase() == 'vía local puno' ||
            rawNombre.toLowerCase() == 'via local puno' ||
            rawNombre.toLowerCase() == 'vía local' ||
            rawNombre.toLowerCase() == 'via local';
        ResaltadoBusqueda? resaltado;
        if (!esViaGenerica) {
          resaltado = await _grafo.obtenerResaltadoJironAsync(
            rawNombre,
            puntoReferencia: snap.punto,
          );
        } else {
          resaltado = await _grafo.obtenerResaltadoAristaAsync(
            edgeId: snap.edgeId,
            uExt: snap.uExt,
            vExt: snap.vExt,
            tituloOverride: 'Vía local',
            tipo: TipoResaltadoBusqueda.punto,
          );
        }
        if (!mounted || seq != _resaltadoSeq) return;
        if (resaltado != null) {
          final resaltadoEnToque = resaltado.copyWith(puntoAncla: snap.punto);
          setState(() {
            _resaltadoBusqueda = resaltadoEnToque;
            _poiSeleccionado = !esViaGenerica
                ? PoiPlace.jironResaltado(
                    punto: snap.punto,
                    nombre: resaltadoEnToque.titulo,
                    descripcion: resaltadoEnToque.subtitulo,
                    bloqueado: resaltadoEnToque.tieneBloqueos,
                  )
                : PoiPlace.inspeccionCalle(
                    punto: snap.punto,
                    nombre: resaltadoEnToque.titulo,
                    direccion: resaltadoEnToque.subtitulo,
                  );
          });
          return;
        }
      }
      final nombreCalle = snap?.nombreJiron.trim().isNotEmpty == true
          ? snap!.nombreJiron
          : 'Ubicación en Puno';
      final desc = snap == null
          ? 'Toca Cómo llegar o Iniciar para navegar'
          : (snap.isBlocked ? 'Vía cerrada temporalmente' : 'Calle en Región Puno');
      final pt = snap?.punto ?? latLng;
      setState(() {
        _resaltadoBusqueda = ResaltadoBusqueda.puntual(
          tipo: TipoResaltadoBusqueda.punto,
          titulo: nombreCalle,
          subtitulo: desc,
          punto: pt,
        );
        _poiSeleccionado = PoiPlace.inspeccionCalle(
          punto: pt,
          nombre: nombreCalle,
          direccion: desc,
        );
      });
      return;
    }

    final outcome = await _driverCtrl.manejarToqueMapa(
      latLng,
      modoClic: _modoClicConductor,
      tolEsquinaM: _toleranciaMetros(10.0),
      tolCalleM: _toleranciaMetros(24.0),
    );
    if (!mounted) return;
    if (outcome.feedback != null) {
      _mostrarNotificacionMapa(outcome.feedback!, esAlerta: true);
    }
    if (outcome.accepted) {
      if (_modoClicConductor == ModoClicConductor.fijarOrigen) {
        setState(() => _modoClicConductor = ModoClicConductor.agregarEntrega);
      }
      _verificarYMostrarAlertaInalcanzables();
    }
  }

  Future<void> _procesarToqueDibujarNuevaCalle(LatLng latLng) async {
    final tolSnap = _toleranciaMetros(24.0);

    if (_engancheInicioNuevaCalle == null) {
      final engancheIni = await _grafo.calcularEngancheAsync(latLng, tolMetros: tolSnap);
      if (!mounted) return;
      setState(() {
        _engancheInicioNuevaCalle = engancheIni;
        _cursorMapaLatLng = engancheIni.posicion;
      });
      return;
    }

    final engFin = await _grafo.calcularEngancheAsync(latLng, tolMetros: tolSnap);
    if (!mounted) return;
    final prep = _grafo.prepararPropuestaNuevaCalle(
      _engancheInicioNuevaCalle!,
      engFin.posicion,
      tolMetros: tolSnap,
    );

    if (prep.propuesta == null) {
      _mostrarNotificacionMapa(prep.error ?? 'Trazo inválido.', esAlerta: true);
      return;
    }

    final propuesta = prep.propuesta!;
    final ctrlNombre = TextEditingController(text: 'Jr. Los Incas');
    bool esSentidoUnico = false;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final p = PaletaOrganic.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setStateDlg) => AlertDialog(
            backgroundColor: p.superficie,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.add_road_rounded, color: p.violetaCatastro),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Registrar Nueva Calle',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textoPrincipal),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: p.violetaCatastro.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.straighten_rounded, size: 17, color: p.violetaCatastro),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Distancia: ${propuesta.metros.toStringAsFixed(0)} m (${esSentidoUnico ? "Un solo sentido" : "Doble sentido"})',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textoPrincipal),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Nombre del nuevo jirón o pasaje:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textoSecundario),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: ctrlNombre,
                  autofocus: true,
                  style: TextStyle(color: p.textoPrincipal, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Ej. Jr. Los Incas',
                    hintStyle: TextStyle(color: p.textoSecundario),
                    filled: true,
                    fillColor: p.fondoHoja,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: p.divisor),
                    ),
                  ),
                  onSubmitted: (_) => Navigator.of(ctx).pop(true),
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Calle de un solo sentido (oneway)',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.textoPrincipal),
                  ),
                  value: esSentidoUnico,
                  onChanged: (v) => setStateDlg(() => esSentidoUnico = v),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancelar', style: TextStyle(color: p.textoSecundario)),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: p.violetaCatastro,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('Insertar Calle'),
              ),
            ],
          ),
        );
      },
    );

    if (!mounted) return;
    if (confirmar != true) {
      setState(() => _engancheInicioNuevaCalle = null);
      return;
    }

    final calleCreada = _grafo.confirmarNuevaCalle(
      propuesta,
      ctrlNombre.text,
      sentidoUnico: esSentidoUnico,
    );
    setState(() => _engancheInicioNuevaCalle = null);
    _mostrarNotificacionConDeshacer(
      'Nueva vía "${calleCreada.nombreJiron}" (${calleCreada.metros.toStringAsFixed(1)} m) conectada al grafo.',
    );
  }

  Future<void> _onMapaSecondaryTap(LatLng latLng) async {
    if (!ServicioUbicacion.estaEnRegionPuno(latLng)) {
      _mostrarNotificacionMapa(
        'Navegación offline disponible actualmente solo en la Región Puno',
        esAlerta: false,
      );
      return;
    }
    if (_herramientaMunicipal == HerramientaMunicipal.trazarNuevaCalle &&
        _engancheInicioNuevaCalle != null) {
      _onTeclaEscape();
      return;
    }

    final snap = await _grafo.buscarCalleRTreeAsync(latLng, maxMetros: _toleranciaMetros(26.0));
    if (!mounted || snap == null) return;

    final nodeId = snap.fractionT <= 0.5 ? snap.uExt : snap.vExt;
    final p = PaletaOrganic.of(context);
    final jiron = _grafo.resolverNombreCanonicoJiron(snap.nombreJiron);

    final accion = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: p.fondoHoja,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(snap.nombreJiron, style: TextStyle(fontWeight: FontWeight.w800, color: p.textoPrincipal)),
              subtitle: Text('Tramo ${snap.metrosArista.toStringAsFixed(0)} m • Nodo #$nodeId',
                  style: TextStyle(color: p.textoSecundario, fontSize: 12)),
            ),
            ListTile(
              leading: Icon(Icons.navigation_rounded, color: p.acentoPrimario),
              title: Text('Fijar como Punto de Partida', style: TextStyle(color: p.textoPrincipal)),
              onTap: () => Navigator.of(ctx).pop('origen'),
            ),
            ListTile(
              leading: Icon(Icons.add_location_alt_rounded, color: p.acentoRuta),
              title: Text('Agregar como Parada', style: TextStyle(color: p.textoPrincipal)),
              onTap: () => Navigator.of(ctx).pop('entrega'),
            ),
            ListTile(
              leading: Icon(Icons.remove_road_rounded, color: p.rojoBloqueo),
              title: Text('Bloquear / Reabrir esta cuadra', style: TextStyle(color: p.textoPrincipal)),
              onTap: () => Navigator.of(ctx).pop('bloquear_cuadra'),
            ),
            ListTile(
              leading: Icon(Icons.block_rounded, color: p.rojoBloqueo),
              title: Text('Cerrar / Reabrir todo $jiron', style: TextStyle(color: p.textoPrincipal)),
              onTap: () => Navigator.of(ctx).pop('bloquear_jiron'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || accion == null) return;

    if (accion == 'origen') {
      final resId = await _grafo.resolverToqueConductorAsync(
        snap.punto,
        tolEsquinaM: 12.0,
        tolCalleM: 35.0,
      );
      if (resId != null) _grafo.fijarOrigen(resId);
    } else if (accion == 'entrega') {
      final resId = await _grafo.resolverToqueConductorAsync(
        snap.punto,
        tolEsquinaM: 12.0,
        tolCalleM: 35.0,
      );
      if (resId != null) {
        if (_grafo.modoRepartidor || _grafo.entregasSeleccionadas.isNotEmpty) {
          _grafo.agregarEntrega(resId);
        } else {
          _grafo.fijarDestinoUnico(resId);
        }
      }
    } else if (accion == 'bloquear_cuadra') {
      final clave = snap.uExt < snap.vExt ? '${snap.uExt}-${snap.vExt}' : '${snap.vExt}-${snap.uExt}';
      _grafo.alternarBloqueoCalle(
        snap.uExt,
        snap.vExt,
        !_grafo.callesBloqueadas.contains(clave),
      );
    } else if (accion == 'bloquear_jiron') {
      _grafo.alternarBloqueoJiron(jiron, !_grafo.jironesBloqueados.contains(jiron));
    }
    _verificarYMostrarAlertaInalcanzables();
  }

  void _verificarYMostrarAlertaInalcanzables() {
    if (_grafo.rutaResultado.tieneInalcanzables) {
      final msg = _grafo.totalBloqueosActivos > 0
          ? 'Destino inalcanzable por bloqueos viales'
          : 'Vía sin acceso vehicular directo para este modo';
      _mostrarNotificacionMapa(msg, esAlerta: true);
    }
  }

  void _mostrarNotificacionMapa(String texto, {required bool esAlerta}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          backgroundColor: esAlerta ? const Color(0xFFB91C1C) : const Color(0xFF0F766E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          content: Row(
            children: [
              Icon(
                esAlerta ? Icons.block_rounded : Icons.check_circle_outline_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  texto,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
  }

  void _mostrarNotificacionConDeshacer(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
          backgroundColor: const Color(0xFF0F766E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          content: Text(
            texto,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
          ),
          action: SnackBarAction(
            label: 'DESHACER',
            textColor: const Color(0xFFFDE047),
            onPressed: () {
              final deshecha = _grafo.deshacerUltimoDibujo();
              if (deshecha != null) {
                _mostrarNotificacionMapa('Se deshizo la vía: ${deshecha.calleCreada.nombreJiron}', esAlerta: false);
              }
            },
          ),
        ),
      );
  }

  LatLng _obtenerPuntoReferencia() {
    final gps = _lecturaGpsActual?.posicion;
    if (gps != null && ServicioUbicacion.estaEnRegionPuno(gps)) {
      return gps;
    }
    try {
      return _viewport?.center ?? _centroCamaraCache;
    } catch (_) {
      return _centroCamaraCache;
    }
  }

  Future<void> _abrirBuscador({bool modoAgregarParada = false}) async {
    final puntoRef = _obtenerPuntoReferencia();
    final res = await Navigator.of(context).push<ResultadoBusquedaPuno>(
      MaterialPageRoute(
        builder: (_) => BuscadorPunoScreen(
          grafo: _grafo,
          modoAgregarParadaDirecto: modoAgregarParada,
          poiRepository: _poiRepo,
          puntoReferencia: puntoRef,
        ),
      ),
    );
    if (res == null || !mounted) return;

    switch (res.accion) {
      case AccionBusqueda.seleccionarPoi:
        if (res.poi != null) {
          final poi = res.poi!;
          if (modoAgregarParada) {
            setState(() => _limpiarResaltadoBusqueda());
            await _navegarAPoi(poi, iniciar: false, agregarParada: true);
          } else {
            setState(() {
              _poiSeleccionado = poi;
              _resaltadoBusqueda = ResaltadoBusqueda.puntual(
                tipo: TipoResaltadoBusqueda.poi,
                titulo: poi.name,
                subtitulo: poi.address,
                punto: poi.punto,
              );
            });
            _moverCamaraSegura(poi.punto, 17.2);
            unawaited(_refrescarPoisVisibles());
          }
        }
        break;
      case AccionBusqueda.centrarEsquina:
        if (res.esquina != null) {
          final esq = res.esquina!;
          final sub = res.hit?.subtitulo.trim().isNotEmpty == true
              ? res.hit!.subtitulo
              : 'Región Puno';
          final esCiudad = res.hit != null && res.hit!.aux <= 1;
          setState(() {
            _resaltadoBusqueda = ResaltadoBusqueda.puntual(
              tipo: TipoResaltadoBusqueda.lugar,
              titulo: esq.nombre,
              subtitulo: sub,
              punto: esq.posicion,
            );
            _poiSeleccionado = _modoOperacion == ModoOperacion.conductor
                ? PoiPlace.ciudadResaltada(
                    punto: esq.posicion,
                    nombre: esq.nombre,
                    descripcion: sub,
                  )
                : null;
          });
          _moverCamaraSegura(esq.posicion, esCiudad ? 14.5 : 17.0);
        }
        break;
      case AccionBusqueda.fijarOrigen:
        if (res.esquina != null) {
          setState(() => _limpiarResaltadoBusqueda());
          _grafo.fijarOrigen(res.esquina!.id);
          _moverCamaraSegura(res.esquina!.posicion, 16.5);
          _verificarYMostrarAlertaInalcanzables();
        }
        break;
      case AccionBusqueda.agregarParada:
        if (res.esquina != null) {
          setState(() => _limpiarResaltadoBusqueda());
          if (_grafo.modoRepartidor) {
            _grafo.agregarEntrega(res.esquina!.id);
          } else {
            _grafo.fijarDestinoUnico(res.esquina!.id);
          }
          _moverCamaraSegura(res.esquina!.posicion, 16.5);
          _verificarYMostrarAlertaInalcanzables();
        }
        break;
      case AccionBusqueda.centrarJiron:
        if (res.jiron != null) {
          await _centrarEnJironAsync(
            res.jiron!,
            puntoSugerido: res.hit?.punto,
            puntoReferencia: puntoRef,
          );
        }
        break;
      case AccionBusqueda.centrarPunto:
        if (res.hit != null) {
          final hit = res.hit!;
          final seq = ++_resaltadoSeq;
          final resaltado = await _grafo.obtenerResaltadoAristaAsync(
            edgeId: hit.id,
            tituloOverride: hit.nombre,
            subtituloOverride: hit.subtitulo,
            tipo: TipoResaltadoBusqueda.catastro,
          );
          if (!mounted || seq != _resaltadoSeq) return;
          if (resaltado != null) {
            setState(() {
              _resaltadoBusqueda = resaltado;
              _poiSeleccionado = _modoOperacion == ModoOperacion.conductor
                  ? PoiPlace.catastroResaltado(
                      punto: resaltado.puntoAncla,
                      codigo: resaltado.titulo,
                      descripcion: resaltado.subtitulo,
                    )
                  : null;
            });
            _encuadrarLimitesResaltado(
              resaltado.limites,
              resaltado.puntoAncla,
              zoomFallback: 17.2,
            );
          } else {
            setState(() {
              _resaltadoBusqueda = ResaltadoBusqueda.puntual(
                tipo: TipoResaltadoBusqueda.catastro,
                titulo: hit.nombre,
                subtitulo: hit.subtitulo,
                punto: hit.punto,
              );
              _poiSeleccionado = _modoOperacion == ModoOperacion.conductor
                  ? PoiPlace.catastroResaltado(
                      punto: hit.punto,
                      codigo: hit.nombre,
                      descripcion: hit.subtitulo,
                    )
                  : null;
            });
            _moverCamaraSegura(hit.punto, 17.2);
          }
          if (_modoOperacion == ModoOperacion.municipal) {
            _mostrarNotificacionMapa(
              '${hit.nombre} • ${hit.subtitulo}',
              esAlerta: false,
            );
          }
        }
        break;
    }
  }

  Future<void> _centrarEnJironAsync(
    String jiron, {
    LatLng? puntoSugerido,
    LatLng? puntoReferencia,
  }) async {
    final seq = ++_resaltadoSeq;
    final ref = puntoSugerido ?? puntoReferencia ?? _obtenerPuntoReferencia();
    final resaltado = await _grafo.obtenerResaltadoJironAsync(
      jiron,
      puntoReferencia: ref,
    );
    if (!mounted || seq != _resaltadoSeq) return;

    if (resaltado != null) {
      setState(() {
        _resaltadoBusqueda = resaltado;
        _poiSeleccionado = _modoOperacion == ModoOperacion.conductor
            ? PoiPlace.jironResaltado(
                punto: resaltado.puntoAncla,
                nombre: resaltado.titulo,
                descripcion: resaltado.subtitulo,
                bloqueado: resaltado.tieneBloqueos,
              )
            : null;
      });
      _encuadrarLimitesResaltado(
        resaltado.limites,
        resaltado.puntoAncla,
        zoomFallback: 16.5,
      );
      if (_modoOperacion == ModoOperacion.municipal || resaltado.tieneBloqueos) {
        _mostrarNotificacionMapa(
          '${resaltado.titulo} • ${resaltado.subtitulo}',
          esAlerta: resaltado.tieneBloqueos,
        );
      }
      return;
    }

    final centro = puntoSugerido ??
        await _grafo.centroDeJironAsync(
          jiron,
          puntoReferencia: ref,
        );
    if (!mounted || seq != _resaltadoSeq) return;
    if (centro != null) {
      final bloq = _grafo.jironesBloqueados.contains(jiron);
      final desc = bloq ? 'Cerrada al tránsito' : 'Habilitada';
      setState(() {
        _resaltadoBusqueda = ResaltadoBusqueda.puntual(
          tipo: TipoResaltadoBusqueda.jiron,
          titulo: jiron,
          subtitulo: desc,
          punto: centro,
        );
        _poiSeleccionado = _modoOperacion == ModoOperacion.conductor
            ? PoiPlace.jironResaltado(
                punto: centro,
                nombre: jiron,
                descripcion: desc,
                bloqueado: bloq,
              )
            : null;
      });
      _moverCamaraSegura(centro, 16.2);
      if (_modoOperacion == ModoOperacion.municipal || bloq) {
        _mostrarNotificacionMapa(
          '$jiron • ${bloq ? "CERRADO AL TRÁNSITO" : "Habilitado"}',
          esAlerta: bloq,
        );
      }
    }
  }

  void _moverCamaraSegura(LatLng destino, double zoom) {
    final clampedZoom = zoom.clamp(_minZoomPeru, _maxZoomPuno);
    _centroCamaraCache = destino;
    _zoomActualCache = clampedZoom;
    _viewport?.moveTo(destino, clampedZoom);
  }

  void _ajustarVistaARutaActiva() {
    final pts = _grafo.rutaResultado.puntosPolilinea;
    if (pts.isNotEmpty) {
      final bounds = GeoBounds.fromPoints(pts);
      if (bounds != null && _viewport != null) {
        _viewport!.fitBounds(bounds);
        return;
      }
      if (bounds != null) {
        _moverCamaraSegura(bounds.center, 13.5);
      }
    } else if (_grafo.origenSeleccionado != null) {
      final orig = _grafo.obtenerEsquina(_grafo.origenSeleccionado!);
      if (orig != null) _moverCamaraSegura(orig.posicion, 15.5);
    }
  }

  Future<void> _onBotonMiUbicacionTap() async {
    if (_estadoGps == EstadoUbicacionGps.buscando) return;

    if (_estadoGps == EstadoUbicacionGps.centrado && _lecturaGpsActual != null) {
      setState(() => _estadoGps = EstadoUbicacionGps.siguiendo);
      _moverCamaraSegura(_lecturaGpsActual!.posicion, 17.0);
      _iniciarStreamSeguimientoGps();
      _mostrarNotificacionMapa('Siguiendo tu ubicación GPS en tiempo real', esAlerta: false);
      return;
    }

    if (_estadoGps == EstadoUbicacionGps.siguiendo && _lecturaGpsActual != null) {
      setState(() => _estadoGps = EstadoUbicacionGps.siguiendoConBrujula);
      final rumbo = _rumboDispositivoGrados ?? _lecturaGpsActual!.rumboGrados ?? _bearingCamara;
      unawaited(_viewport?.animateTo(
        center: _lecturaGpsActual!.posicion,
        zoom: 17.2,
        bearing: rumbo,
      ));
      _mostrarNotificacionMapa('Seguimiento con rotación por brújula', esAlerta: false);
      return;
    }

    if (_estadoGps == EstadoUbicacionGps.siguiendoConBrujula && _lecturaGpsActual != null) {
      setState(() => _estadoGps = EstadoUbicacionGps.centrado);
      unawaited(_viewport?.animateTo(
        center: _lecturaGpsActual!.posicion,
        zoom: 16.8,
        bearing: 0.0,
      ));
      return;
    }

    setState(() => _estadoGps = EstadoUbicacionGps.buscando);
    final res = await ServicioUbicacion.obtenerUbicacionActual();
    if (!mounted) return;

    if (!res.exito || res.lectura == null) {
      setState(() => _estadoGps = EstadoUbicacionGps.inactivo);
      _mostrarDialogoErrorGps(res);
      return;
    }

    final lectura = res.lectura!;
    setState(() {
      _lecturaGpsActual = lectura;
      _estadoGps = EstadoUbicacionGps.centrado;
    });
    _iniciarStreamSeguimientoGps();

    if (ServicioUbicacion.estaEnRegionPuno(lectura.posicion)) {
      _moverCamaraSegura(lectura.posicion, 16.8);
      _mostrarNotificacionMapa(
        'Ubicación GPS encontrada (±${lectura.precisionMetros.round()} m)',
        esAlerta: false,
      );
    } else {
      _moverCamaraSegura(_centroPuno, 14.5);
      _mostrarNotificacionMapa(
        'Tu GPS está fuera de la Región Puno. Mostrando Puno.',
        esAlerta: true,
      );
    }
  }

  void _iniciarStreamBrujula() {
    _subBrujula?.cancel();
    _subBrujula = ServicioBrujula.flujoAzimutGrados.listen((azimut) {
      if (!mounted) return;
      final cambioSignificativo = _rumboDispositivoGrados == null ||
          (_rumboDispositivoGrados! - azimut).abs() >= 2.0;
      if (!cambioSignificativo) return;
      setState(() => _rumboDispositivoGrados = azimut);
      if (_estadoGps == EstadoUbicacionGps.siguiendoConBrujula &&
          _lecturaGpsActual != null &&
          ServicioUbicacion.estaEnRegionPuno(_lecturaGpsActual!.posicion)) {
        unawaited(_viewport?.animateTo(
          bearing: azimut,
          duration: const Duration(milliseconds: 160),
        ));
      }
    }, onError: (_) {});
  }

  void _restablecerNorteMapa() {
    if (_estadoGps == EstadoUbicacionGps.siguiendoConBrujula) {
      setState(() => _estadoGps = EstadoUbicacionGps.siguiendo);
    }
    setState(() => _bearingCamara = 0.0);
    unawaited(_viewport?.animateTo(
      bearing: 0.0,
      pitch: _navegacionActiva ? 50.0 : 0.0,
    ));
  }

  void _iniciarStreamSeguimientoGps() {
    _subGps?.cancel();
    try {
      _subGps = ServicioUbicacion.flujoUbicacion().listen((lectura) {
        if (!mounted) return;
        setState(() => _lecturaGpsActual = lectura);
        if (_navController.activa &&
            !_navController.enSimulacion &&
            ServicioUbicacion.estaEnRegionPuno(lectura.posicion)) {
          _navController.actualizarPosicionGps(
            lectura.posicion,
            heading: lectura.rumboGrados,
          );
          return;
        }
        if ((_estadoGps == EstadoUbicacionGps.siguiendo ||
                _estadoGps == EstadoUbicacionGps.siguiendoConBrujula) &&
            ServicioUbicacion.estaEnRegionPuno(lectura.posicion)) {
          if (_estadoGps == EstadoUbicacionGps.siguiendoConBrujula) {
            final rumbo = _rumboDispositivoGrados ?? lectura.rumboGrados;
            unawaited(_viewport?.animateTo(
              center: lectura.posicion,
              zoom: (_viewport?.zoom ?? 17.0).clamp(15.5, 18.0),
              bearing: rumbo,
            ));
          } else {
            _moverCamaraSegura(
              lectura.posicion,
              (_viewport?.zoom ?? 16.5).clamp(15.5, 18.0),
            );
          }
        }
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> _usarMiUbicacionComoOrigen() async {
    if (_lecturaGpsActual == null) {
      await _onBotonMiUbicacionTap();
    }
    if (!mounted || _lecturaGpsActual == null) return;
    final pos = _lecturaGpsActual!.posicion;
    if (!ServicioUbicacion.estaEnRegionPuno(pos)) {
      _mostrarNotificacionMapa('Tu ubicación actual está fuera de la red vial de la Región Puno.', esAlerta: true);
      return;
    }
    final id = await _grafo.fijarOrigenDesdeCoordenadaAsync(
      pos,
      etiquetaPersonalizada: 'Mi ubicación GPS actual',
    );
    if (!mounted) return;
    if (id != null) {
      _moverCamaraSegura(pos, 16.8);
      _mostrarNotificacionMapa('Tu ubicación GPS se fijó como punto de partida.', esAlerta: false);
      _verificarYMostrarAlertaInalcanzables();
    }
  }

  void _mostrarDialogoErrorGps(ResultadoSolicitudGps res) {
    final p = PaletaOrganic.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.fondoHoja,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(Icons.location_off_rounded, color: p.rojoBloqueo, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Ubicación GPS no disponible',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textoPrincipal),
              ),
            ),
          ],
        ),
        content: Text(
          res.mensaje ?? 'Activa el GPS del dispositivo para mostrar tu posición en el mapa.',
          style: TextStyle(fontSize: 13, color: p.textoSecundario),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cerrar', style: TextStyle(color: p.textoSecundario)),
          ),
          if (res.estado == EstadoUbicacionGps.servicioDesactivado)
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                ServicioUbicacion.abrirAjustesUbicacion();
              },
              child: const Text('Activar ubicación'),
            )
          else if (res.estado == EstadoUbicacionGps.permisoDenegado ||
              res.estado == EstadoUbicacionGps.permisoDenegadoPermanente)
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                ServicioUbicacion.abrirAjustesApp();
              },
              child: const Text('Abrir ajustes'),
            ),
        ],
      ),
    );
  }

  void _onCameraChanged(LatLng center, double zoom, GeoBounds bounds, bool byGesture) {
    if (byGesture &&
        (_estadoGps == EstadoUbicacionGps.siguiendo ||
            _estadoGps == EstadoUbicacionGps.siguiendoConBrujula)) {
      setState(() => _estadoGps = EstadoUbicacionGps.centrado);
    }
    if (byGesture && _navController.activa && _navController.camaraCentrada) {
      _navController.marcarCamaraCentrada(false);
    }
    _boundsVisiblesCache = bounds;
    _centroCamaraCache = center;
    _zoomActualCache = zoom;
    _camaraTick.value++;
    _debouncePois?.cancel();
    _debouncePois = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      unawaited(_refrescarPoisVisibles());
      unawaited(_grafo.refrescarOnewayBboxAsync(
        _boundsVisiblesCache,
        habilitar: _zoomActualCache >= 15.8,
      ));
    });
    if (_mostrarMallaVial || _mostrarNodosGrafo) {
      _debounceCamara?.cancel();
      _debounceCamara = Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        unawaited(_grafo.refrescarDebugMallaBboxAsync(
          _boundsVisiblesCache,
          incluirMalla: _mostrarMallaVial,
          incluirNodos: _mostrarNodosGrafo,
        ));
      });
    }
  }

  void _iniciarNavegacionCallePorCalle() {
    if (_grafo.origenSeleccionado == null || _grafo.entregasSeleccionadas.isEmpty) {
      _mostrarNotificacionMapa('Selecciona al menos una parada para iniciar la navegación.', esAlerta: true);
      return;
    }
    if (_grafo.rutaResultado.tieneInalcanzables && _grafo.puntosPolilineaActiva.isEmpty) {
      final msg = _grafo.totalBloqueosActivos > 0
          ? 'Destino inalcanzable por bloqueos viales'
          : 'Vía sin acceso vehicular directo para este modo';
      _mostrarNotificacionMapa(msg, esAlerta: true);
      return;
    }

    _navController.iniciar(
      ruta: _grafo.rutaResultado,
      modo: _modoTransporte,
      polilineaActiva: _grafo.puntosPolilineaActiva,
      instruccionesActivas: _grafo.instruccionesActivas,
      distanciaOverride: _grafo.distanciaActiva,
      duracionOverrideSegs: _grafo.duracionActivaSegundos,
    );
    _iniciarStreamSeguimientoGps();

    setState(() {
      _limpiarResaltadoBusqueda();
      _modoOperacion = ModoOperacion.conductor;
      _herramientaMunicipal = HerramientaMunicipal.ninguna;
      _navegacionActiva = true;
    });

    final centro = _navController.posicionActual ?? _grafo.esquinas[_grafo.origenSeleccionado!]?.posicion;
    unawaited(_viewport?.animateTo(
      center: centro,
      zoom: 17.5,
      bearing: _navController.rumboActualGrados,
      pitch: 50.0,
    ));
  }

  void _salirNavegacionActiva() {
    _navController.detener();
    setState(() => _navegacionActiva = false);
    unawaited(_viewport?.animateTo(
      zoom: 15.4,
      bearing: 0.0,
      pitch: 0.0,
    ));
    _animarHojaA(0.48);
  }

  void _marcarParadaEntregada(int id) {
    _grafo.marcarParadaEntregada(id);
    if (_grafo.entregasSeleccionadas.isEmpty) {
      if (_navegacionActiva) {
        _salirNavegacionActiva();
      }
      final retornoActivado = _grafo.activarRutaRegresoAlOrigen();
      if (retornoActivado) {
        _mostrarNotificacionMapa(
          'Todas las entregas completadas ✓ · Ruta más corta de regreso al origen',
          esAlerta: false,
        );
      } else {
        _mostrarNotificacionMapa('Todas las entregas completadas ✓', esAlerta: false);
      }
    } else if (_navegacionActiva) {
      _navController.actualizarRutaRecalculada(
        ruta: _grafo.rutaResultado,
        modo: _modoTransporte,
        polilineaActiva: _grafo.puntosPolilineaActiva,
        instruccionesActivas: _grafo.instruccionesActivas,
        distanciaOverride: _grafo.distanciaActiva,
        duracionOverrideSegs: _grafo.duracionActivaSegundos,
      );
    } else {
      _mostrarNotificacionMapa('Parada entregada ✓', esAlerta: false);
    }
  }

  void _reportarBloqueoRapidoEnNavegacion() {
    final paso = _navController.pasoActual;
    final jiron = paso?.nombreJiron;
    if (jiron == null || jiron.isEmpty || jiron == 'Destino seleccionado') {
      _mostrarNotificacionMapa('No hay calle identificada en este tramo para reportar.', esAlerta: false);
      return;
    }
    final bloqueado = _grafo.jironesBloqueados.contains(jiron);
    _grafo.alternarBloqueoJiron(jiron, !bloqueado);
    _mostrarNotificacionMapa(
      !bloqueado
          ? 'Cierre reportado en $jiron • Recalculando ruta...'
          : 'Reapertura reportada en $jiron',
      esAlerta: !bloqueado,
    );
  }

  void _abrirMenuDemostracion() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PanelDemostracion(
        grafo: _grafo,
        mostrarNodosGrafo: _mostrarNodosGrafo,
        onMostrarNodosChanged: (v) {
          setState(() => _mostrarNodosGrafo = v);
          unawaited(_grafo.refrescarDebugMallaBboxAsync(
            _boundsVisiblesCache,
            incluirMalla: _mostrarMallaVial,
            incluirNodos: v,
          ));
        },
        mostrarMallaVial: _mostrarMallaVial,
        onMostrarMallaChanged: (v) {
          setState(() => _mostrarMallaVial = v);
          unawaited(_grafo.refrescarDebugMallaBboxAsync(
            _boundsVisiblesCache,
            incluirMalla: v,
            incluirNodos: _mostrarNodosGrafo,
          ));
        },
        onAjustarVistaRuta: _ajustarVistaARutaActiva,
        onSeleccionarArchivoCatastro: _seleccionarArchivoCatastro,
        onImportarCatastroGeoJson: _importarCatastroGeoJsonEjemplo,
        onCentrarCapaCatastro: _centrarCapaCatastro,
      ),
    );
  }

  Future<void> _refrescarPoisVisibles() async {
    if (!_poiRepo.estaInicializado) return;
    if (_zoomActualCache < 13.0) {
      if (_poisVisibles.isNotEmpty && mounted) {
        setState(() => _poisVisibles = const []);
      }
      return;
    }
    final int minImp;
    final int maxCount;
    final int maxColegios;
    final bool ocultarIniciales;
    if (_zoomActualCache < 15.0) {
      minImp = 4;
      maxCount = 36;
      maxColegios = 0;
      ocultarIniciales = true;
    } else if (_zoomActualCache < 16.4) {
      minImp = 3;
      maxCount = 90;
      maxColegios = 5;
      ocultarIniciales = true;
    } else {
      minImp = 2;
      maxCount = 85;
      maxColegios = 12;
      ocultarIniciales = false;
    }
    final crudos = await _poiRepo.consultarEnLimites(
      _boundsVisiblesCache,
      minImportance: minImp,
      limit: maxCount,
    );
    if (!mounted) return;

    final seleccionadoId = _poiSeleccionado?.id;
    final filtrados = <PoiPlace>[];
    int colegiosCont = 0;
    for (final poi in crudos) {
      final esSel = seleccionadoId != null && poi.id == seleccionadoId;
      if (!esSel && poi.category == PoiCategoria.colegio) {
        if (ocultarIniciales && poi.subcategory.toLowerCase() == 'kindergarten') {
          continue;
        }
        if (colegiosCont >= maxColegios) continue;
        colegiosCont++;
      }
      filtrados.add(poi);
    }
    setState(() => _poisVisibles = filtrados);
  }

  /// Selecciona estrictamente el ícono POI visible más cercano al toque en pantalla.
  PoiPlace? _buscarPoiVisibleEnToque(LatLng latLng) {
    if (_poisVisibles.isEmpty) return null;
    final tapPx = _viewport?.toScreenLocation(latLng);
    if (tapPx != null) {
      PoiPlace? mejor;
      double mejorPx = 28.0;
      for (final poi in _poisVisibles) {
        final pPx = _viewport?.toScreenLocation(poi.punto);
        if (pPx == null) continue;
        final dPx = (tapPx - pPx).distance;
        if (dPx <= mejorPx) {
          mejorPx = dPx;
          mejor = poi;
        }
      }
      return mejor;
    }

    PoiPlace? mejor;
    double mejorDist = _toleranciaMetros(22.0);
    for (final poi in _poisVisibles) {
      final d = distanciaHaversine(latLng, poi.punto);
      if (d <= mejorDist) {
        mejorDist = d;
        mejor = poi;
      }
    }
    return mejor;
  }

  Future<void> _navegarAPoi(
    PoiPlace poi, {
    required bool iniciar,
    bool agregarParada = false,
  }) async {
    if (!ServicioUbicacion.estaEnRegionPuno(poi.punto)) {
      _mostrarNotificacionMapa(
        'Navegación offline disponible actualmente solo en la Región Puno',
        esAlerta: false,
      );
      return;
    }
    final idDestino = await _grafo.resolverToqueConductorAsync(
      poi.punto,
      tolEsquinaM: 35.0,
      tolCalleM: 90.0,
      etiquetaPersonalizada: poi.name,
    );
    if (!mounted) return;
    if (idDestino == null) {
      _mostrarNotificacionMapa(
        'No se encontró vía cercana a ${poi.name} para rutear',
        esAlerta: true,
      );
      return;
    }

    if (_grafo.origenSeleccionado == null) {
      final centroOrigen = _lecturaGpsActual?.posicion ?? _centroPuno;
      final idOrigen = await _grafo.resolverToqueConductorAsync(
        centroOrigen,
        tolEsquinaM: 45.0,
        tolCalleM: 120.0,
        etiquetaPersonalizada: _lecturaGpsActual != null ? 'Mi ubicación GPS' : 'Centro de Puno',
      );
      if (idOrigen != null && idOrigen != idDestino) {
        _grafo.fijarOrigen(idOrigen);
      }
    }

    if (agregarParada || _grafo.modoRepartidor) {
      _grafo.agregarEntrega(idDestino);
    } else {
      _grafo.fijarDestinoUnico(idDestino);
    }

    setState(() => _limpiarResaltadoBusqueda());
    _verificarYMostrarAlertaInalcanzables();
    if (iniciar) {
      _iniciarNavegacionCallePorCalle();
    }
  }

  EstiloMapa _estiloMapaActual(bool uiOscuro) {
    if (_modoSatelite) return EstiloMapa.satelite;
    return uiOscuro ? EstiloMapa.oscuro : EstiloMapa.claro;
  }

  void _mostrarModalCapasYModo() {
    final p = PaletaOrganic.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.fondoHoja,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Capas del Mapa',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textoPrincipal),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _buildEstiloChip(
                      p: p,
                      icon: Icons.dark_mode_rounded,
                      label: 'Oscuro',
                      activo: !_modoSatelite && p.esOscuro,
                      onTap: () {
                        setState(() => _modoSatelite = false);
                        controladorTemaApp.value = ThemeMode.dark;
                        Navigator.of(ctx).pop();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildEstiloChip(
                      p: p,
                      icon: Icons.light_mode_rounded,
                      label: 'Claro',
                      activo: !_modoSatelite && !p.esOscuro,
                      onTap: () {
                        setState(() => _modoSatelite = false);
                        controladorTemaApp.value = ThemeMode.light;
                        Navigator.of(ctx).pop();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildEstiloChip(
                      p: p,
                      icon: Icons.satellite_alt_rounded,
                      label: 'Satélite',
                      activo: _modoSatelite,
                      onTap: () {
                        setState(() => _modoSatelite = true);
                        Navigator.of(ctx).pop();
                        _mostrarNotificacionMapa(
                          'Modo Satélite activo (requiere internet; calles y rutas siguen offline)',
                          esAlerta: false,
                        );
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Las flechas de sentido único, lugares de Puno y cálculo de rutas funcionan 100% offline.',
                style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _mostrarMenuPrincipal() {
    final p = PaletaOrganic.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.fondoHoja,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppBranding.buildLogo(size: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Menú PunoMaps',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textoPrincipal),
                        ),
                        Text(
                          AppBranding.tagline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              StatefulBuilder(
                builder: (ctxSw, setStSw) => SwitchListTile.adaptive(
                  key: const Key('menu_switch_repartidor'),
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(Icons.local_shipping_outlined, color: p.acentoRuta),
                  title: Text(
                    'Modo Repartidor (Múltiples Paradas)',
                    style: TextStyle(fontWeight: FontWeight.w700, color: p.textoPrincipal),
                  ),
                  subtitle: Text(
                    'Ordena múltiples entregas respetando sentidos viales',
                    style: TextStyle(fontSize: 12, color: p.textoSecundario),
                  ),
                  value: _grafo.modoRepartidor,
                  activeThumbColor: p.acentoRuta,
                  onChanged: (v) {
                    setState(() {
                      _modoOperacion = ModoOperacion.conductor;
                      _herramientaMunicipal = HerramientaMunicipal.ninguna;
                      _poiSeleccionado = null;
                    });
                    _grafo.fijarModoRepartidor(v);
                    setStSw(() {});
                    Navigator.of(ctx).pop();
                    if (v) {
                      _animarHojaA(0.48);
                    }
                  },
                ),
              ),
              Divider(color: p.divisor),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.construction_rounded, color: p.rojoBloqueo),
                title: Text('Gestión Municipal / Bloqueo de Vías', style: TextStyle(fontWeight: FontWeight.w700, color: p.textoPrincipal)),
                subtitle: Text('Bloquear cuadra/jirón/esquina e incidencias', style: TextStyle(fontSize: 12, color: p.textoSecundario)),
                trailing: _modoOperacion == ModoOperacion.municipal
                    ? Icon(Icons.check_circle_rounded, color: p.acentoRuta)
                    : null,
                onTap: () {
                  setState(() {
                    _modoOperacion = ModoOperacion.municipal;
                    _poiSeleccionado = null;
                  });
                  Navigator.of(ctx).pop();
                  _animarHojaA(0.48);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.add_road_rounded, color: p.violetaCatastro),
                title: Text('Dibujar Nueva Calle', style: TextStyle(fontWeight: FontWeight.w700, color: p.textoPrincipal)),
                subtitle: Text('Agrega calles nuevas o pasajes en zonas periféricas de Puno', style: TextStyle(fontSize: 12, color: p.textoSecundario)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _activarHerramientaDibujarCalle();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.upload_file_rounded, color: p.violetaCatastro),
                title: Text('Importar Catastro GeoJSON', style: TextStyle(fontWeight: FontWeight.w700, color: p.textoPrincipal)),
                subtitle: Text('Carga red vial municipal con validación previa', style: TextStyle(fontSize: 12, color: p.textoSecundario)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _seleccionarArchivoCatastro();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.tune_rounded, color: p.textoSecundario),
                title: Text('Diagnóstico y Demos', style: TextStyle(fontWeight: FontWeight.w700, color: p.textoPrincipal)),
                subtitle: Text('Escenarios de demostración y métricas del motor', style: TextStyle(fontSize: 12, color: p.textoSecundario)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _abrirMenuDemostracion();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEstiloChip({
    required PaletaOrganic p,
    required IconData icon,
    required String label,
    required bool activo,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: activo ? p.acentoPrimario.withValues(alpha: 0.18) : p.superficieElevada,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: activo ? p.acentoPrimario : p.divisor,
            width: activo ? 1.6 : 1.0,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: activo ? p.acentoPrimario : p.iconoFlotante),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: activo ? FontWeight.w800 : FontWeight.w600,
                color: activo ? p.acentoPrimario : p.textoPrincipal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _seleccionarArchivoCatastro() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        dialogTitle: 'Seleccionar archivo GeoJSON Catastral de Puno',
        type: FileType.custom,
        allowedExtensions: ['geojson', 'json'],
      );
      if (res == null || res.files.isEmpty || res.files.first.path == null) return;

      final path = res.files.first.path!;
      final nombre = res.files.first.name;
      final file = File(path);
      if (!await file.exists()) return;

      final contenido = await file.readAsString();
      final preview = await _grafo.analizarGeoJsonAsync(contenido, nombre);
      if (preview == null || !mounted) {
        _mostrarNotificacionMapa('El archivo no tiene un formato GeoJSON válido.', esAlerta: true);
        return;
      }

      final p = PaletaOrganic.of(context);
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.superficie,
          title: Text('Importar Catastro GeoJSON (Dry-Run)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: p.textoPrincipal)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Archivo: $nombre', style: TextStyle(fontWeight: FontWeight.bold, color: p.textoPrincipal)),
              const SizedBox(height: 8),
              Text('• CRS detectado: ${preview.detectedCrs}', style: TextStyle(color: p.textoSecundario, fontSize: 12.5)),
              Text('• Intersecciones / nodos: ${preview.totalEsquinas}', style: TextStyle(color: p.textoSecundario, fontSize: 12.5)),
              Text('• Cuadras viales: ${preview.totalCalles}', style: TextStyle(color: p.textoSecundario, fontSize: 12.5)),
              Text('• Cruces creados (noding): ${preview.intersectionsCreated}', style: TextStyle(color: p.textoSecundario, fontSize: 12.5)),
              Text('• Empalmes a red base: ${preview.danglesSnapped}', style: TextStyle(color: p.textoSecundario, fontSize: 12.5)),
              Text('• Extensión: ${(preview.metrosTotales / 1000.0).toStringAsFixed(2)} km', style: TextStyle(color: p.textoSecundario, fontSize: 12.5)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
            ElevatedButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Confirmar')),
          ],
        ),
      );

      if (confirmar == true) {
        await _grafo.incorporarGeoJsonPreviewAsync(preview);
        _mostrarNotificacionMapa('Capa "${preview.nombreArchivo}" incorporada al grafo (OSM suprimido bajo polígono).', esAlerta: false);
      }
    } catch (e) {
      _mostrarNotificacionMapa('Error al leer archivo: $e', esAlerta: true);
    }
  }

  Future<void> _importarCatastroGeoJsonEjemplo() async {
    const nombre = 'catastro_puno.geojson';
    if (_grafo.capasCatastroCargadas.contains(nombre)) {
      _centrarCapaCatastro(nombre);
      return;
    }
    final contenido = await _grafo.leerContenidoAsset('assets/data/$nombre');
    if (contenido == null) return;
    final preview = await _grafo.analizarGeoJsonAsync(contenido, nombre);
    if (preview != null) {
      await _grafo.incorporarGeoJsonPreviewAsync(preview);
      _centrarCapaCatastro(nombre);
      _mostrarNotificacionMapa('Catastro de Puno incorporado con supresión OSM.', esAlerta: false);
    }
  }

  void _centrarCapaCatastro(String capa) {
    final callesCapa = _grafo.calles.where((c) => c.fuente == 'catastro:$capa').toList();
    if (callesCapa.isNotEmpty) {
      final pts = callesCapa.expand(_grafo.geometriaDeCalle).toList();
      final bounds = GeoBounds.fromPoints(pts);
      if (bounds != null) {
        _moverCamaraSegura(bounds.center, 15.6);
        return;
      }
    }
    _moverCamaraSegura(const LatLng(-15.8145, -70.0305), 15.6);
  }

  MapaCapasSnapshot _construirSnapshotCapas() {
    final trazoDibujo = (_herramientaMunicipal == HerramientaMunicipal.trazarNuevaCalle &&
            _engancheInicioNuevaCalle != null &&
            _cursorMapaLatLng != null)
        ? <LatLng>[_engancheInicioNuevaCalle!.posicion, _cursorMapaLatLng!]
        : null;

    final rutaActiva = _grafo.puntosPolilineaActiva;
    final altModel = _grafo.rutaResultado.alternativa;
    final rutaInactiva = (!_grafo.modoRepartidor && altModel != null)
        ? (_grafo.usarRutaAlternativa ? _grafo.rutaResultado.puntosPolilinea : altModel.puntosPolilinea)
        : const <LatLng>[];

    return MapaCapasSnapshot(
      rutaGeoJson: MapStyleBuilder.construirRutaGeoJson(rutaActiva),
      rutaAlternativaGeoJson: MapStyleBuilder.construirRutaGeoJson(rutaInactiva),
      marcadoresGeoJson: MapStyleBuilder.construirMarcadoresGeoJson(
        esquinas: _grafo.esquinas,
        origenSeleccionado: _grafo.origenSeleccionado,
        entregasSeleccionadas: _grafo.entregasSeleccionadas,
        ordenEntregas: _grafo.rutaResultado.ordenEntregas,
        inalcanzables: _grafo.rutaResultado.inalcanzables,
        esquinasBloqueadas: _grafo.esquinasBloqueadas,
        modoRepartidor: _grafo.modoRepartidor,
        entregasCompletadas: _grafo.entregasCompletadas,
        enRutaRegresoOrigen: _grafo.enRutaRegresoOrigen,
        origenInicialReparto: _grafo.origenInicialReparto,
        ubicacionGps: _navController.activa && _navController.enSimulacion
            ? (_navController.posicionActual ?? _lecturaGpsActual?.posicion)
            : _lecturaGpsActual?.posicion,
        rumboGpsGrados: _navController.activa
            ? _navController.rumboActualGrados
            : (_rumboDispositivoGrados ?? _lecturaGpsActual?.rumboGrados),
        anclaNuevaCalle: _engancheInicioNuevaCalle?.posicion,
        puntoResaltado: _resaltadoBusqueda?.puntoAncla,
      ),
      previewGeoJson: MapStyleBuilder.construirPreviewGeoJson(
        trazoDibujo: trazoDibujo,
        calleHover: _hoverLinePts,
      ),
      bloqueosGeoJson: _grafo.bloqueosGeoJson,
      catastroGeoJson: _grafo.catastroGeoJson,
      mascaraCatastroPolygon: _grafo.mascaraCatastroPolygon,
      mallaDebugGeoJson: _grafo.mallaDebugGeoJson,
      nodosDebugGeoJson: _grafo.nodosDebugGeoJson,
      poisGeoJson: MapStyleBuilder.construirPoisGeoJson(
        _poisVisibles,
        poiSeleccionadoId: _poiSeleccionado?.id,
      ),
      onewayGeoJson: _grafo.onewayGeoJson,
      resaltadoBusquedaGeoJson:
          _resaltadoBusqueda?.geoJsonLineas ?? MapStyleBuilder.vacioFeatureCollectionJson,
      mostrarMalla: _mostrarMallaVial,
      mostrarNodos: _mostrarNodosGrafo,
    );
  }

  String? _textoBarraGuiaSuperior() {
    if (_herramientaMunicipal == HerramientaMunicipal.trazarNuevaCalle) {
      if (_engancheInicioNuevaCalle == null) {
        return 'Toca el punto inicial y final de la nueva vía en el mapa';
      }
      return 'Punto inicial fijado • Toca el punto final de la nueva vía en el mapa';
    }
    if (_herramientaMunicipal == HerramientaMunicipal.bloquearCuadra) {
      return 'Toca cualquier cuadra del mapa para bloquearla o reabrirla';
    }
    if (_herramientaMunicipal == HerramientaMunicipal.bloquearJiron) {
      return 'Toca cualquier avenida o jirón del mapa para cerrarlo por completo';
    }
    if (_herramientaMunicipal == HerramientaMunicipal.bloquearEsquina) {
      return 'Toca una esquina/intersección del mapa para bloquear el cruce';
    }
    if (_navegacionActiva && _grafo.rutaResultado.instrucciones.isNotEmpty) {
      final primera = _grafo.rutaResultado.instrucciones.first;
      return 'Dirígete por ${primera.nombreJiron} (${ModoTransporte.formatearDistancia(primera.metros)})';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    final guiaSuperior = _textoBarraGuiaSuperior();
    final capas = _construirSnapshotCapas();

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _onTeclaEscape,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _grafo.deshacerUltimoDibujo,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.fondoHoja,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final altoDisponible = constraints.maxHeight;

              return Stack(
                children: [
                  Positioned.fill(
                    child: widget.viewportBuilder != null
                        ? widget.viewportBuilder!(
                            context: context,
                            esOscuro: p.esOscuro,
                            estiloMapa: _estiloMapaActual(p.esOscuro),
                            centroInicial: _centroPuno,
                            zoomInicial: 14.8,
                            minZoom: _minZoomPeru,
                            maxZoom: _maxZoomPuno,
                            maxBounds: _limitesPeru,
                            capas: capas,
                            onControllerReady: (ctrl) => _viewport = ctrl,
                            onTap: _onMapaTap,
                            onSecondaryOrLongTap: _onMapaSecondaryTap,
                            onCameraChanged: _onCameraChanged,
                            onOrientationChanged: (b, _) {
                              if ((b - _bearingCamara).abs() >= 0.6 && mounted) {
                                setState(() => _bearingCamara = b);
                              }
                            },
                            onHover: _onHoverMapa,
                            mapOverlayBuilder: (ctx, projectToScreen) {
                              if (_navegacionActiva || _poiSeleccionado == null) {
                                return const SizedBox.shrink();
                              }
                              final safeBottom = _estaEnExploracion
                                  ? 92.0 + MediaQuery.of(ctx).padding.bottom
                                  : (altoDisponible * _fraccionHoja.value.clamp(0.15, 0.52)) + 26.0;
                              return PoiCalloutCard(
                                poi: _poiSeleccionado!,
                                imageCache: _poiImageCache,
                                projectToScreen: projectToScreen,
                                viewportSize: Size(constraints.maxWidth, constraints.maxHeight),
                                bottomSafeMargin: safeBottom,
                                mostrarAgregarParada: _grafo.modoRepartidor || _grafo.entregasSeleccionadas.isNotEmpty,
                                onCerrar: () => setState(() => _limpiarResaltadoBusqueda()),
                                onComoLlegar: () => unawaited(_navegarAPoi(_poiSeleccionado!, iniciar: false)),
                                onIniciar: () => unawaited(_navegarAPoi(_poiSeleccionado!, iniciar: true)),
                                onAgregarParada: () => unawaited(
                                  _navegarAPoi(_poiSeleccionado!, iniciar: false, agregarParada: true),
                                ),
                              );
                            },
                          )
                        : MapLibreViewportWidget(
                            esOscuro: p.esOscuro,
                            estiloMapa: _estiloMapaActual(p.esOscuro),
                            centroInicial: _centroPuno,
                            zoomInicial: 14.8,
                            minZoom: _minZoomPeru,
                            maxZoom: _maxZoomPuno,
                            maxBounds: _limitesPeru,
                            capas: capas,
                            onControllerReady: (ctrl) => _viewport = ctrl,
                            onTap: _onMapaTap,
                            onSecondaryOrLongTap: _onMapaSecondaryTap,
                            onCameraChanged: _onCameraChanged,
                            onOrientationChanged: (b, _) {
                              if ((b - _bearingCamara).abs() >= 0.6 && mounted) {
                                setState(() => _bearingCamara = b);
                              }
                            },
                            onHover: _onHoverMapa,
                            mapOverlayBuilder: (ctx, projectToScreen) {
                              if (_navegacionActiva || _poiSeleccionado == null) {
                                return const SizedBox.shrink();
                              }
                              final safeBottom = _estaEnExploracion
                                  ? 92.0 + MediaQuery.of(ctx).padding.bottom
                                  : (altoDisponible * _fraccionHoja.value.clamp(0.15, 0.52)) + 26.0;
                              return PoiCalloutCard(
                                poi: _poiSeleccionado!,
                                imageCache: _poiImageCache,
                                projectToScreen: projectToScreen,
                                viewportSize: Size(constraints.maxWidth, constraints.maxHeight),
                                bottomSafeMargin: safeBottom,
                                mostrarAgregarParada: _grafo.modoRepartidor || _grafo.entregasSeleccionadas.isNotEmpty,
                                onCerrar: () => setState(() => _limpiarResaltadoBusqueda()),
                                onComoLlegar: () => unawaited(_navegarAPoi(_poiSeleccionado!, iniciar: false)),
                                onIniciar: () => unawaited(_navegarAPoi(_poiSeleccionado!, iniciar: true)),
                                onAgregarParada: () => unawaited(
                                  _navegarAPoi(_poiSeleccionado!, iniciar: false, agregarParada: true),
                                ),
                              );
                            },
                          ),
                  ),

                  if (!_navegacionActiva &&
                      _modoOperacion == ModoOperacion.conductor &&
                      !_grafo.modoRepartidor &&
                      _viewport != null &&
                      _grafo.puntosPolilineaActiva.length >= 2)
                    Positioned.fill(
                      child: GlobosEtaRuta(
                        repaintTick: _camaraTick,
                        projectToScreen: (pt) => _viewport?.toScreenLocation(pt),
                        viewportSize: Size(constraints.maxWidth, constraints.maxHeight),
                        globos: _construirGlobosEta(),
                      ),
                    ),

                  if (!_navegacionActiva)
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildCircularFloatingButton(
                            p: p,
                            icon: _modoOperacion == ModoOperacion.municipal
                                ? Icons.construction_rounded
                                : Icons.layers_rounded,
                            tooltip: 'Capas / Modo Municipal',
                            activo: _modoOperacion == ModoOperacion.municipal,
                            onTap: _mostrarModalCapasYModo,
                          ),
                          const SizedBox(width: 8),
                          if (guiaSuperior != null)
                            Expanded(
                              child: TopGuideBanner(
                                text: guiaSuperior,
                                color: _herramientaMunicipal == HerramientaMunicipal.trazarNuevaCalle
                                    ? p.violetaCatastro
                                    : (_herramientaMunicipal != HerramientaMunicipal.ninguna
                                        ? p.rojoBloqueo
                                        : p.acentoRuta),
                                icon: _herramientaMunicipal == HerramientaMunicipal.trazarNuevaCalle
                                    ? Icons.add_road_rounded
                                    : (_navegacionActiva ? Icons.navigation_rounded : Icons.touch_app_rounded),
                                onClose: _onTeclaEscape,
                              ),
                            )
                          else if (_grafo.errorMotorNativo != null)
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFB91C1C),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Text(
                                  'Motor C++ no disponible: ${_grafo.errorMotorNativo}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                                ),
                              ),
                            )
                          else
                            const Spacer(),
                          const SizedBox(width: 8),
                          _buildCircularFloatingButton(
                            p: p,
                            icon: p.esOscuro ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                            tooltip: p.esOscuro ? 'Cambiar a Tema Claro' : 'Cambiar a Tema Oscuro',
                            onTap: alternarTemaApp,
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (_navegacionActiva)
                    NavigationHudOverlay(
                      controller: _navController,
                      voiceService: _voiceService,
                      modoRepartidor: _grafo.modoRepartidor,
                      indiceParadaActual: _grafo.entregasCompletadas.length + 1,
                      totalParadas: _grafo.entregasCompletadas.length + _grafo.entregasSeleccionadas.length,
                      onCentrar: () {
                        _navController.marcarCamaraCentrada(true);
                        unawaited(_viewport?.animateTo(
                          center: _navController.posicionActual,
                          zoom: 17.5,
                          bearing: _navController.rumboActualGrados,
                          pitch: 50.0,
                        ));
                      },
                      onReportarBloqueoRapido: _reportarBloqueoRapidoEnNavegacion,
                      onSalir: _salirNavegacionActiva,
                      onMarcarParadaEntregada: _grafo.modoRepartidor &&
                              !_grafo.enRutaRegresoOrigen &&
                              _grafo.entregasSeleccionadas.isNotEmpty
                          ? () {
                              final sigId = _grafo.rutaResultado.ordenEntregas.isNotEmpty
                                  ? _grafo.rutaResultado.ordenEntregas.first
                                  : _grafo.entregasSeleccionadas.first;
                              _marcarParadaEntregada(sigId);
                            }
                          : null,
                      onToggleVoz: () {
                        _voiceService.toggleSilenciado();
                        setState(() {});
                      },
                    ),

                  if (!_navegacionActiva)
                    ValueListenableBuilder<double>(
                    valueListenable: _fraccionHoja,
                    builder: (context, fraccion, _) {
                      final bottomControles = _estaEnExploracion
                          ? 82.0 + MediaQuery.of(context).padding.bottom
                          : (altoDisponible * fraccion.clamp(0.15, 0.52)) + 14.0;
                      return Stack(
                        children: [
                          Positioned(
                            left: 12,
                            bottom: bottomControles,
                            child: IgnorePointer(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: p.fondoHoja.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '© OpenStreetMap',
                                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: p.textoSecundario),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 12,
                            bottom: bottomControles,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                BotonBrujula(
                                  bearingGrados: _bearingCamara,
                                  onResetNorte: _restablecerNorteMapa,
                                ),
                                const SizedBox(height: 10),
                                _buildCircularFloatingButton(
                                  p: p,
                                  icon: Icons.add_rounded,
                                  tooltip: 'Acercar (+)',
                                  onTap: () => _viewport?.zoomBy(0.7),
                                ),
                                const SizedBox(height: 8),
                                _buildCircularFloatingButton(
                                  p: p,
                                  icon: Icons.remove_rounded,
                                  tooltip: 'Alejar (-)',
                                  onTap: () => _viewport?.zoomBy(-0.7),
                                ),
                                const SizedBox(height: 10),
                                _buildCircularFloatingButton(
                                  p: p,
                                  icon: _estadoGps == EstadoUbicacionGps.buscando
                                      ? Icons.hourglass_top_rounded
                                      : (_estadoGps == EstadoUbicacionGps.siguiendoConBrujula
                                          ? Icons.explore_rounded
                                          : (_estadoGps == EstadoUbicacionGps.siguiendo
                                              ? Icons.gps_fixed_rounded
                                              : Icons.my_location_rounded)),
                                  tooltip: 'Mi Ubicación GPS',
                                  activo: _estadoGps == EstadoUbicacionGps.centrado ||
                                      _estadoGps == EstadoUbicacionGps.siguiendo ||
                                      _estadoGps == EstadoUbicacionGps.siguiendoConBrujula,
                                  onTap: _onBotonMiUbicacionTap,
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),

                  if (_estaEnExploracion)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12 + MediaQuery.of(context).padding.bottom,
                      child: Row(
                        children: [
                          Expanded(
                            child: Material(
                              color: p.fondoHoja,
                              elevation: 8,
                              borderRadius: BorderRadius.circular(28),
                              child: InkWell(
                                key: const Key('btn_buscar_exploracion'),
                                borderRadius: BorderRadius.circular(28),
                                onTap: () => _abrirBuscador(modoAgregarParada: false),
                                child: Container(
                                  height: 50,
                                  padding: const EdgeInsets.fromLTRB(10, 0, 14, 0),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(28),
                                    border: Border.all(color: p.divisor),
                                  ),
                                  child: Row(
                                    children: [
                                      AppBranding.buildLogo(size: 26),
                                      const SizedBox(width: 8),
                                      Icon(Icons.search_rounded, color: p.acentoPrimario, size: 20),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Buscar en Puno, Juliaca, Azángaro...',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: p.textoSecundario,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: p.fondoHoja,
                            elevation: 8,
                            borderRadius: BorderRadius.circular(25),
                            child: InkWell(
                              key: const Key('btn_modo_repartidor'),
                              borderRadius: BorderRadius.circular(25),
                              onTap: () {
                                setState(() {
                                  _modoOperacion = ModoOperacion.conductor;
                                  _herramientaMunicipal = HerramientaMunicipal.ninguna;
                                  _limpiarResaltadoBusqueda();
                                });
                                _grafo.fijarModoRepartidor(true);
                                _animarHojaA(0.48);
                              },
                              child: Container(
                                height: 50,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(25),
                                  border: Border.all(color: p.acentoRuta.withValues(alpha: 0.65)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.local_shipping_rounded, color: p.acentoRuta, size: 19),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Reparto',
                                      style: TextStyle(
                                        color: p.textoPrincipal,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: p.fondoHoja,
                            elevation: 8,
                            shape: CircleBorder(side: BorderSide(color: p.divisor)),
                            child: InkWell(
                              key: const Key('btn_menu_principal'),
                              customBorder: const CircleBorder(),
                              onTap: _mostrarMenuPrincipal,
                              child: Tooltip(
                                message: 'Menú',
                                child: SizedBox(
                                  width: 50,
                                  height: 50,
                                  child: Icon(Icons.menu_rounded, color: p.textoPrincipal, size: 24),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (!_navegacionActiva)
                    NotificationListener<DraggableScrollableNotification>(
                    onNotification: (notif) {
                      if ((notif.extent - _fraccionHoja.value).abs() > 0.008) {
                        _fraccionHoja.value = notif.extent;
                      }
                      return false;
                    },
                    child: DraggableScrollableSheet(
                      controller: _sheetController,
                      initialChildSize: 0.48,
                      minChildSize: 0.15,
                      maxChildSize: 0.88,
                      snap: true,
                      snapSizes: const [0.18, 0.48, 0.88],
                      builder: (context, scrollController) {
                        return Container(
                          decoration: BoxDecoration(
                            color: p.fondoHoja,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                            border: Border(top: BorderSide(color: p.divisor, width: 1)),
                            boxShadow: const [
                              BoxShadow(color: Colors.black45, blurRadius: 18, offset: Offset(0, -4)),
                            ],
                          ),
                          child: Column(
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  controller: scrollController,
                                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Center(
                                        child: Container(
                                          width: 38,
                                          height: 4,
                                          margin: const EdgeInsets.only(bottom: 10),
                                          decoration: BoxDecoration(
                                            color: p.divisor,
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                        ),
                                      ),
                                      if (_modoOperacion == ModoOperacion.conductor)
                                        PanelConductor(
                                          esquinas: _grafo.esquinas,
                                          origenSeleccionado: _grafo.origenSeleccionado,
                                          entregasSeleccionadas: _grafo.entregasSeleccionadas,
                                          rutaResultado: _grafo.rutaResultado,
                                          modoTransporte: _modoTransporte,
                                          onModoTransporteChanged: (m) {
                                            setState(() => _modoTransporte = m);
                                            _grafo.fijarModoTransporte(m);
                                          },
                                          modoClic: _modoClicConductor,
                                          onModoClicChanged: (m) => setState(() => _modoClicConductor = m),
                                          onEliminarEntrega: (id) {
                                            _grafo.eliminarEntrega(id);
                                            _verificarYMostrarAlertaInalcanzables();
                                          },
                                          onLimpiarRuta: () {
                                            setState(() {
                                              _navegacionActiva = false;
                                              _limpiarResaltadoBusqueda();
                                            });
                                            _grafo.limpiarRuta();
                                            _grafo.fijarModoRepartidor(false);
                                          },
                                          onAbrirAgregarParada: () => _abrirBuscador(modoAgregarParada: true),
                                          onAbrirMenuDemostracion: _abrirMenuDemostracion,
                                          onCentrarEnNodo: (nodo) => _moverCamaraSegura(nodo.posicion, 16.8),
                                          onReordenarParadas: (oldIdx, newIdx) {
                                            final cambioOrigen = _grafo.reordenarParadaConOrigen(oldIdx, newIdx);
                                            if (!cambioOrigen) {
                                              _mostrarNotificacionMapa(
                                                'Ruta optimizada automáticamente para menor recorrido.',
                                                esAlerta: false,
                                              );
                                            }
                                          },
                                          onUsarMiUbicacionComoOrigen: _usarMiUbicacionComoOrigen,
                                          navegacionActiva: _navegacionActiva,
                                          modoRepartidor: _grafo.modoRepartidor,
                                          enRutaRegresoOrigen: _grafo.enRutaRegresoOrigen,
                                          onModoRepartidorChanged: (v) {
                                            _grafo.fijarModoRepartidor(v);
                                          },
                                          entregasCompletadas: _grafo.entregasCompletadas,
                                          onMarcarEntregada: _marcarParadaEntregada,
                                          usarRutaAlternativa: _grafo.usarRutaAlternativa,
                                          onSeleccionarRutaAlternativa: (alt) {
                                            _grafo.seleccionarRutaAlternativa(alt);
                                          },
                                          bloqueosActivos: _grafo.totalBloqueosActivos,
                                        )
                                      else
                                        PanelMunicipal(
                                          esquinas: _grafo.esquinas,
                                          calles: _grafo.calles,
                                          jirones: _grafo.jirones,
                                          jironesBloqueados: _grafo.jironesBloqueados,
                                          esquinasBloqueadas: _grafo.esquinasBloqueadas,
                                          callesBloqueadas: _grafo.callesBloqueadas,
                                          herramientaActiva: _herramientaMunicipal,
                                          onHerramientaChanged: _cambiarHerramientaMunicipal,
                                          onToggleBloqueoCalle: (a, b, est) {
                                            _grafo.alternarBloqueoCalle(a, b, est);
                                            _verificarYMostrarAlertaInalcanzables();
                                          },
                                          onToggleBloqueoEsquina: (id, est) {
                                            _grafo.alternarBloqueoEsquina(id, est);
                                            _verificarYMostrarAlertaInalcanzables();
                                          },
                                          onToggleBloqueoJiron: (j, est) {
                                            _grafo.alternarBloqueoJiron(j, est);
                                            _verificarYMostrarAlertaInalcanzables();
                                          },
                                          onRestablecerBloqueos: _grafo.restablecerTodosLosBloqueos,
                                          onCentrarJiron: (j) => _centrarEnJironAsync(
                                            j,
                                            puntoReferencia: _obtenerPuntoReferencia(),
                                          ),
                                          onBuscarJironesAsync: (q, lim) => _grafo.buscarEnPunoAsync(
                                            q,
                                            kindMask: 1,
                                            limit: lim,
                                            puntoReferencia: _obtenerPuntoReferencia(),
                                          ),
                                          actualizacionCatastroDisponible: _grafo.actualizacionCatastroDisponible,
                                          versionCatastroLocal: _grafo.versionCatastroLocal,
                                          onAplicarActualizacionCatastro: () async {
                                            final ok = await _grafo.aplicarActualizacionCatastroOta();
                                            if (ok) {
                                              _mostrarNotificacionMapa('Red catastral de Puno actualizada a v2.0.', esAlerta: false);
                                            }
                                          },
                                          onEliminarCalleManual: _grafo.eliminarCalleManual,
                                          onDeshacer: _grafo.deshacerUltimoDibujo,
                                        ),
                                    ],
                                  ),
                                ),
                              ),

                              Container(
                                decoration: BoxDecoration(
                                  color: p.superficie,
                                  border: Border(top: BorderSide(color: p.divisor)),
                                ),
                                padding: EdgeInsets.fromLTRB(
                                  12,
                                  8,
                                  12,
                                  math.max(8.0, MediaQuery.of(context).padding.bottom),
                                ),
                                child: Row(
                                  children: [
                                    _buildBarraAccionBtn(
                                      p: p,
                                      icono: Icons.search_rounded,
                                      label: 'Buscar',
                                      activo: false,
                                      onTap: () => _abrirBuscador(modoAgregarParada: false),
                                    ),
                                    if (_modoOperacion == ModoOperacion.municipal) ...[
                                      const SizedBox(width: 6),
                                      _buildBarraAccionBtn(
                                        p: p,
                                        icono: Icons.route_rounded,
                                        label: 'Volver a Ruta',
                                        activo: true,
                                        onTap: () {
                                          setState(() {
                                            _modoOperacion = ModoOperacion.conductor;
                                            _herramientaMunicipal = HerramientaMunicipal.ninguna;
                                            _engancheInicioNuevaCalle = null;
                                          });
                                          _animarHojaA(0.48);
                                        },
                                      ),
                                    ],
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Builder(
                                        builder: (_) {
                                          final puedeIniciarRuta = _grafo.entregasSeleccionadas.isNotEmpty &&
                                              _grafo.puntosPolilineaActiva.length >= 2 &&
                                              _grafo.distanciaActiva > 0;
                                          return ElevatedButton.icon(
                                            key: const Key('btn_iniciar_navegacion'),
                                            onPressed: puedeIniciarRuta ? _iniciarNavegacionCallePorCalle : null,
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: p.acentoRuta,
                                              foregroundColor: Colors.white,
                                              disabledBackgroundColor: p.superficieElevada,
                                              disabledForegroundColor: p.textoSecundario.withValues(alpha: 0.55),
                                              elevation: puedeIniciarRuta ? 2 : 0,
                                              padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                            ),
                                            icon: const Icon(Icons.navigation_rounded, size: 17),
                                            label: const Text(
                                              'INICIO',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: 0.4),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  List<GloboEtaData> _construirGlobosEta() {
    final globos = <GloboEtaData>[];
    final alt = _grafo.rutaResultado.alternativa;
    final priPts = _grafo.rutaResultado.puntosPolilinea;
    if (priPts.length >= 2) {
      final segsPri = _grafo.rutaResultado.duracionSegundos > 0
          ? _grafo.rutaResultado.duracionSegundos
          : (_grafo.rutaResultado.etasPorModoSegundos[_modoTransporte.index] ?? 0.0);
      globos.add(GloboEtaData(
        texto: GlobosEtaRuta.formatearSegundos(segsPri, _grafo.rutaResultado.distanciaTotal, _modoTransporte),
        posicion: GlobosEtaRuta.puntoMedioPorDistancia(priPts),
        esActiva: !_grafo.usarRutaAlternativa,
        onTap: () => _grafo.seleccionarRutaAlternativa(false),
      ));
    }
    if (alt != null && alt.puntosPolilinea.length >= 2) {
      globos.add(GloboEtaData(
        texto: GlobosEtaRuta.formatearSegundos(alt.duracionSegundos, alt.distanciaTotal, _modoTransporte),
        posicion: GlobosEtaRuta.puntoAnclaAlternativa(alt.puntosPolilinea, priPts),
        esActiva: _grafo.usarRutaAlternativa,
        onTap: () => _grafo.seleccionarRutaAlternativa(true),
      ));
    }
    return globos;
  }

  Widget _buildCircularFloatingButton({
    required PaletaOrganic p,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool activo = false,
  }) {
    return Material(
      color: activo ? p.acentoPrimario : p.botonFlotante,
      shape: CircleBorder(
        side: BorderSide(color: activo ? p.acentoPrimario : p.divisor, width: 1),
      ),
      elevation: 4,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, size: 21, color: activo ? Colors.white : p.iconoFlotante),
          ),
        ),
      ),
    );
  }

  Widget _buildBarraAccionBtn({
    required PaletaOrganic p,
    required IconData icono,
    required String label,
    required bool activo,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: activo ? p.acentoPrimario.withValues(alpha: 0.18) : p.fondoHoja,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: activo ? p.acentoPrimario : p.divisor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono, size: 18, color: activo ? p.acentoPrimario : p.textoPrincipal),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: activo ? p.acentoPrimario : p.textoPrincipal,
              ),
            ),
            if (badgeCount > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: p.rojoBloqueo,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
