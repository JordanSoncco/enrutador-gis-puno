import 'package:flutter/material.dart';

import '../../models/modo_transporte.dart';
import '../../models/ruta_resultado.dart';
import '../../features/navigation/navigation_session_controller.dart';
import '../../features/navigation/voice_guidance_service.dart';
import '../../features/pois/poi_model.dart';

/// Superposición HUD comercial de navegación activa giro a giro (inspirada en Organic Maps).
class NavigationHudOverlay extends StatelessWidget {
  final NavigationSessionController controller;
  final VoiceGuidanceService voiceService;
  final bool modoRepartidor;
  final int indiceParadaActual;
  final int totalParadas;
  final VoidCallback onCentrar;
  final VoidCallback onReportarBloqueoRapido;
  final VoidCallback onSalir;
  final VoidCallback? onMarcarParadaEntregada;
  final VoidCallback onToggleVoz;

  const NavigationHudOverlay({
    super.key,
    required this.controller,
    required this.voiceService,
    required this.modoRepartidor,
    required this.indiceParadaActual,
    required this.totalParadas,
    required this.onCentrar,
    required this.onReportarBloqueoRapido,
    required this.onSalir,
    this.onMarcarParadaEntregada,
    required this.onToggleVoz,
  });

  static IconData iconoDeManiobra(TipoManiobra tipo) => switch (tipo) {
        TipoManiobra.salir => Icons.north_rounded,
        TipoManiobra.recto => Icons.straight_rounded,
        TipoManiobra.ligeroDerecha => Icons.turn_slight_right_rounded,
        TipoManiobra.derecha => Icons.turn_right_rounded,
        TipoManiobra.fuerteDerecha => Icons.turn_sharp_right_rounded,
        TipoManiobra.ligeroIzquierda => Icons.turn_slight_left_rounded,
        TipoManiobra.izquierda => Icons.turn_left_rounded,
        TipoManiobra.fuerteIzquierda => Icons.turn_sharp_left_rounded,
        TipoManiobra.vueltaU => Icons.u_turn_left_rounded,
        TipoManiobra.rotonda => Icons.roundabout_right_rounded,
        TipoManiobra.llegar => Icons.flag_rounded,
      };

  static String _formatearHoraLlegada(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final paso = controller.pasoActual;
        final sig = controller.siguientePaso;
        final maniobraMostrar = (sig != null && controller.distanciaSiguienteGiroMetros <= 120.0)
            ? sig
            : paso;
        final luegoMostrar = identical(maniobraMostrar, paso)
            ? sig
            : (controller.indiceManiobraActual + 2 < controller.pasos.length
                ? controller.pasos[controller.indiceManiobraActual + 2]
                : null);

        final distTexto = controller.llegado
            ? 'Llegaste'
            : ModoTransporte.formatearDistancia(controller.distanciaSiguienteGiroMetros);
        final calleTexto = controller.llegado
            ? (paso?.nombreJiron ?? 'Destino alcanzado')
            : (maniobraMostrar?.nombreJiron ?? 'Continúa por la vía');

        return Positioned.fill(
          child: SafeArea(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF14532D),
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: const [
                            BoxShadow(color: Colors.black38, blurRadius: 14, offset: Offset(0, 4)),
                          ],
                        ),
                        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                        child: Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Icon(
                                controller.llegado
                                    ? Icons.flag_rounded
                                    : iconoDeManiobra(maniobraMostrar?.tipo ?? TipoManiobra.recto),
                                color: Colors.white,
                                size: 32,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    distTexto,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 23,
                                      fontWeight: FontWeight.w900,
                                      height: 1.05,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    calleTexto,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFDCFCE7),
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            PopupMenuButton<String>(
                              key: const Key('nav_overflow_menu'),
                              icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                              color: const Color(0xFF1E293B),
                              onSelected: (value) {
                                if (value == 'simular') {
                                  if (controller.enSimulacion) {
                                    controller.detenerSimulacion();
                                  } else {
                                    controller.iniciarSimulacion();
                                  }
                                }
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem<String>(
                                  key: const Key('nav_menu_simular'),
                                  value: 'simular',
                                  child: Row(
                                    children: [
                                      Icon(
                                        controller.enSimulacion
                                            ? Icons.stop_circle_outlined
                                            : Icons.play_circle_outline_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 10),
                                      Flexible(
                                        child: Text(
                                          controller.enSimulacion
                                              ? 'Detener simulación'
                                              : 'Simular recorrido',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (luegoMostrar != null && !controller.llegado)
                        Container(
                          margin: const EdgeInsets.only(top: 4, left: 10),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F3D22),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: const [
                              BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 2)),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Luego',
                                style: TextStyle(
                                  color: Color(0xFF86EFAC),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                iconoDeManiobra(luegoMostrar.tipo),
                                color: Colors.white,
                                size: 16,
                              ),
                              const SizedBox(width: 4),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 190),
                                child: Text(
                                  luegoMostrar.nombreJiron,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (controller.recalculando)
                        Container(
                          margin: const EdgeInsets.only(top: 6, left: 10),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD97706),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            'Recalculando ruta...',
                            style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800),
                          ),
                        ),
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (!controller.camaraCentrada)
                            ElevatedButton.icon(
                              key: const Key('nav_btn_centrar'),
                              onPressed: onCentrar,
                              icon: const Icon(Icons.my_location_rounded, size: 17),
                              label: const Text('Centrar', style: TextStyle(fontWeight: FontWeight.w800)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1E293B),
                                foregroundColor: Colors.white,
                                elevation: 6,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _HudRoundAction(
                                key: const Key('nav_btn_voz'),
                                icon: voiceService.silenciado
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                tooltip: voiceService.silenciado ? 'Activar voz' : 'Silenciar voz',
                                color: voiceService.silenciado
                                    ? const Color(0xFF475569)
                                    : const Color(0xFF166534),
                                onTap: onToggleVoz,
                              ),
                              const SizedBox(height: 8),
                              _HudRoundAction(
                                key: const Key('nav_btn_alerta'),
                                icon: Icons.warning_amber_rounded,
                                tooltip: 'Reportar cierre vial en ruta',
                                color: PoiCategoria.mercado.color,
                                onTap: onReportarBloqueoRapido,
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF111827),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFF334155)),
                          boxShadow: const [
                            BoxShadow(color: Colors.black45, blurRadius: 14, offset: Offset(0, -2)),
                          ],
                        ),
                        child: Row(
                          children: [
                            InkWell(
                              key: const Key('nav_btn_salir'),
                              onTap: onSalir,
                              borderRadius: BorderRadius.circular(22),
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: const BoxDecoration(
                                  color: Color(0xFFDC2626),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.close_rounded, color: Colors.white, size: 22),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    ModoTransporte.formatearDuracionSegundos(
                                      controller.tiempoRestanteSegundos,
                                    ),
                                    style: const TextStyle(
                                      color: Color(0xFF4ADE80),
                                      fontSize: 19,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  Text(
                                    '${ModoTransporte.formatearDistancia(controller.distanciaRestanteMetros)} • Llegada ${_formatearHoraLlegada(controller.horaEstimadaLlegada)}',
                                    style: const TextStyle(
                                      color: Color(0xFFCBD5E1),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (modoRepartidor && onMarcarParadaEntregada != null)
                              ElevatedButton(
                                key: const Key('nav_btn_entregada'),
                                onPressed: onMarcarParadaEntregada,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF16A34A),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                child: Text(
                                  'Entregada ($indiceParadaActual/$totalParadas)',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HudRoundAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;

  const _HudRoundAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      shape: const CircleBorder(),
      elevation: 6,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}
