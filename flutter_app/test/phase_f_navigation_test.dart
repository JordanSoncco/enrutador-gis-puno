import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/features/navigation/navigation_session_controller.dart';
import 'package:flutter_app/features/navigation/voice_guidance_service.dart';
import 'package:flutter_app/models/modo_transporte.dart';
import 'package:flutter_app/models/ruta_resultado.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';
import 'package:flutter_app/ui/widgets/navigation_hud_overlay.dart';

void main() {
  RutaResultado construirRutaDemo() {
    const p0 = LatLng(-15.8400, -70.0250);
    const p1 = LatLng(-15.8400, -70.0230); // ~214 m este
    const p2 = LatLng(-15.8382, -70.0230); // ~200 m norte
    return const RutaResultado(
      camino: [1, 2, 3],
      ordenEntregas: [3],
      inalcanzables: [],
      distanciaTotal: 414.0,
      duracionSegundos: 60.0,
      puntosPolilinea: [p0, p1, p2],
      instrucciones: [
        InstruccionVial(
          nombreJiron: 'Jr. Lima',
          metros: 214.0,
          cuadras: 2,
          tipo: TipoManiobra.recto,
          puntoGiro: p1,
          duracionSegundos: 30.0,
        ),
        InstruccionVial(
          nombreJiron: 'Av. El Sol',
          metros: 200.0,
          cuadras: 2,
          tipo: TipoManiobra.izquierda,
          puntoGiro: p2,
          duracionSegundos: 30.0,
        ),
      ],
    );
  }

  test('VoiceGuidanceService anuncia umbrales sin repetir y respeta silencio', () async {
    final hablados = <String>[];
    final voz = VoiceGuidanceService(
      customSpeaker: (txt) async => hablados.add(txt),
    );
    const paso = InstruccionVial(
      nombreJiron: 'Jr. Puno',
      metros: 150.0,
      cuadras: 1,
      tipo: TipoManiobra.derecha,
    );

    await voz.evaluarYAnunciar(indicePaso: 0, paso: paso, distanciaMetros: 100.0);
    await voz.evaluarYAnunciar(indicePaso: 0, paso: paso, distanciaMetros: 95.0);
    expect(hablados.length, 1);
    expect(hablados.first.toLowerCase(), contains('jirón puno'));

    await voz.evaluarYAnunciar(indicePaso: 0, paso: paso, distanciaMetros: 20.0);
    await voz.evaluarYAnunciar(indicePaso: 0, paso: paso, distanciaMetros: 12.0);
    expect(hablados.length, 2);

    voz.setSilenciado(true);
    await voz.anunciarLlegada();
    expect(hablados.length, 2);
  });

  test('VoiceGuidanceService.normalizarTextoParaVoz expande abreviaturas viales peruanas sin corromper palabras', () {
    expect(
      VoiceGuidanceService.normalizarTextoParaVoz('Gira a la derecha en Jr. Vilcapaza'),
      'Gira a la derecha en Jirón Vilcapaza',
    );
    expect(
      VoiceGuidanceService.normalizarTextoParaVoz('Continúa por Jr Lima'),
      'Continúa por Jirón Lima',
    );
    expect(
      VoiceGuidanceService.normalizarTextoParaVoz('Sigue por Av. El Sol y luego Av La Torre'),
      'Sigue por Avenida El Sol y luego Avenida La Torre',
    );
    expect(
      VoiceGuidanceService.normalizarTextoParaVoz('Entra a Psje. Choquehuanca, Pje. Lima y Psj. Los Incas'),
      'Entra a Pasaje Choquehuanca, Pasaje Lima y Pasaje Los Incas',
    );
    expect(
      VoiceGuidanceService.normalizarTextoParaVoz('Avanza por Prol. El Sol hacia Urb. Villa del Lago'),
      'Avanza por Prolongación El Sol hacia Urbanización Villa del Lago',
    );
    expect(
      VoiceGuidanceService.normalizarTextoParaVoz('Gira en Ca. Arequipa rumbo a C.P. Jayllihuaya'),
      'Gira en Calle Arequipa rumbo a Centro Poblado Jayllihuaya',
    );
    expect(
      VoiceGuidanceService.normalizarTextoParaVoz('Lote N° 12, Casa Nº45, I.E. No. 73001, Puerta Nro. 8'),
      'Lote número 12, Casa número 45, I.E. número 73001, Puerta número 8',
    );
    const fraseNormal =
        'No gires en la Avenida hacia Casa Urbana ni Camino de Prolongación en Jirón Puno.';
    expect(VoiceGuidanceService.normalizarTextoParaVoz(fraseNormal), fraseNormal);
  });

  test('NavigationSessionController avanza maniobras, detecta desvio >35m y simula recorrido', () async {
    final hablados = <String>[];
    final voz = VoiceGuidanceService(
      customSpeaker: (txt) async => hablados.add(txt),
    );
    LatLng? desvioReportado;
    final ctrl = NavigationSessionController(
      voz: voz,
      onFueraDeRuta: (pos) async {
        desvioReportado = pos;
      },
    );

    final ruta = construirRutaDemo();
    ctrl.iniciar(ruta: ruta, modo: ModoTransporte.auto);
    expect(ctrl.activa, isTrue);
    expect(ctrl.indiceManiobraActual, 0);

    // Avance cerca del giro 1 (Jr. Lima -> Av. El Sol)
    ctrl.actualizarPosicionGps(const LatLng(-15.8400, -70.02305));
    expect(ctrl.indiceManiobraActual, 1);
    expect(ctrl.pasoActual?.nombreJiron, 'Av. El Sol');

    // Desvio > 45 m dispara recalculo
    ctrl.actualizarPosicionGps(const LatLng(-15.8420, -70.0230));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(desvioReportado, isNotNull);

    // Llegada al destino final (< 18 m de p2)
    ctrl.actualizarPosicionGps(const LatLng(-15.83825, -70.0230));
    expect(ctrl.llegado, isTrue);

    // Simulador inicia y detiene limpiamente
    ctrl.iniciar(ruta: ruta, modo: ModoTransporte.auto);
    ctrl.iniciarSimulacion(tick: const Duration(milliseconds: 40));
    expect(ctrl.enSimulacion, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(ctrl.distanciaRestanteMetros, lessThan(414.0));
    ctrl.detener();
    expect(ctrl.activa, isFalse);
    ctrl.dispose();
  });

  testWidgets('NavigationHudOverlay muestra banner, menu Simular recorrido, Centrar y salir', (tester) async {
    final voz = VoiceGuidanceService(customSpeaker: (_) async {});
    final ctrl = NavigationSessionController(voz: voz);
    ctrl.iniciar(ruta: construirRutaDemo(), modo: ModoTransporte.auto);
    ctrl.marcarCamaraCentrada(false);

    bool salio = false;
    bool centroTocado = false;
    bool alertaTocado = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: Scaffold(
          body: Stack(
            children: [
              NavigationHudOverlay(
                controller: ctrl,
                voiceService: voz,
                modoRepartidor: false,
                indiceParadaActual: 1,
                totalParadas: 1,
                onCentrar: () => centroTocado = true,
                onReportarBloqueoRapido: () => alertaTocado = true,
                onSalir: () => salio = true,
                onToggleVoz: () => voz.toggleSilenciado(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Jr. Lima'), findsOneWidget);
    expect(find.text('Luego'), findsOneWidget);
    expect(find.text('Av. El Sol'), findsOneWidget);
    expect(find.byKey(const Key('nav_btn_centrar')), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav_btn_centrar')));
    await tester.tap(find.byKey(const Key('nav_btn_alerta')));
    expect(centroTocado, isTrue);
    expect(alertaTocado, isTrue);

    // Abrir menu discreto y activar Simular recorrido
    await tester.tap(find.byKey(const Key('nav_overflow_menu')));
    await tester.pumpAndSettle();
    expect(find.text('Simular recorrido'), findsOneWidget);
    await tester.tap(find.text('Simular recorrido'));
    await tester.pump();
    expect(ctrl.enSimulacion, isTrue);

    await tester.tap(find.byKey(const Key('nav_btn_salir')));
    expect(salio, isTrue);
    ctrl.dispose();
  });
}
