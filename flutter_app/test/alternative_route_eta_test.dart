import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/engine/routing_engine_client.dart';
import 'package:flutter_app/core/engine/routing_ffi_raw.dart';
import 'package:flutter_app/core/geo_utils.dart';
import 'package:flutter_app/features/navigation/navigation_session_controller.dart';
import 'package:flutter_app/features/navigation/voice_guidance_service.dart';
import 'package:flutter_app/models/esquina_node.dart';
import 'package:flutter_app/models/modo_transporte.dart';
import 'package:flutter_app/models/ruta_resultado.dart';
import 'package:flutter_app/ui/widgets/globos_eta_ruta.dart';
import 'package:flutter_app/ui/widgets/panel_conductor.dart';

void main() {
  test('FFI real en Puno: ETA alternativo coherente en los 4 modos (alt >= primary y pie > bici > auto)', () async {
    final client = RoutingEngineClient();
    await client.iniciar();

    final rutaPrv2 = RoutingFfiRaw.resolverRutaArchivo('flutter_app/assets/data/puno_region_v2.prv2');
    expect(rutaPrv2, isNotNull);
    expect(await client.cargarBinario(rutaPrv2!), isTrue);

    try {
      final pares = <(LatLng, LatLng)>[
        // Bellavista / Av. Floral -> Arco Deustua
        (const LatLng(-15.8330, -70.0215), const LatLng(-15.8365, -70.0315)),
        // Parque Pino -> Av. Costanera / Terminal
        (const LatLng(-15.8402, -70.0219), const LatLng(-15.8475, -70.0125)),
      ];

      bool encontroOrdenCompleto = false;
      for (final (ptO, ptD) in pares) {
        final snapO = await client.mapMatch(
          lat: ptO.latitude,
          lon: ptO.longitude,
          maxMeters: 250,
          modeMask: 3,
        );
        final snapD = await client.mapMatch(
          lat: ptD.latitude,
          lon: ptD.longitude,
          maxMeters: 250,
          modeMask: 3,
        );
        expect(snapO.found, isTrue);
        expect(snapD.found, isTrue);

        final origin = StopProjectionInput(
          stopId: 1,
          edgeId: snapO.edgeId,
          fractionT: snapO.fractionT,
          lat: snapO.punto.latitude,
          lon: snapO.punto.longitude,
        );
        final target = StopProjectionInput(
          stopId: 2,
          edgeId: snapD.edgeId,
          fractionT: snapD.fractionT,
          lat: snapD.punto.latitude,
          lon: snapD.punto.longitude,
        );

        final etas = await client.calcularEtasModos(origin: origin, deliveries: [target]);
        final etaByMode = <ModoTransporte, double>{
          ModoTransporte.auto: etas.autoS,
          ModoTransporte.moto: etas.motoS,
          ModoTransporte.bicicleta: etas.biciS,
          ModoTransporte.caminando: etas.caminandoS,
        };
        final altByMode = <ModoTransporte, double>{};

        for (final modo in ModoTransporte.values) {
          final pri = await client.calcularRutaProyectada(
            origin: origin,
            deliveries: [target],
            modeMask: modo.mascaraMotor,
            optimizeTime: true,
            transportMode: modo.index,
          );
          expect(pri, isNotNull);
          expect(pri!.tiempoTotalS, closeTo(etaByMode[modo]!, 0.5));

          final alt = await client.calcularRutaAlternativa(
            origin: origin,
            target: target,
            modeMask: modo.mascaraMotor,
            optimizeTime: true,
            transportMode: modo.index,
          );
          if (alt.found) {
            altByMode[modo] = alt.tiempoTotalS;
            expect(
              alt.tiempoTotalS,
              greaterThanOrEqualTo(pri.tiempoTotalS - 0.5),
              reason: 'La alternativa en ${modo.etiqueta} nunca debe ser menor que la ruta principal',
            );
          }
        }

        if (altByMode.containsKey(ModoTransporte.auto) &&
            altByMode.containsKey(ModoTransporte.bicicleta) &&
            altByMode.containsKey(ModoTransporte.caminando)) {
          expect(altByMode[ModoTransporte.caminando]!, greaterThan(altByMode[ModoTransporte.bicicleta]!));
          expect(altByMode[ModoTransporte.bicicleta]!, greaterThan(altByMode[ModoTransporte.auto]!));
          encontroOrdenCompleto = true;
        }
      }
      expect(encontroOrdenCompleto, isTrue);
    } finally {
      await client.dispose();
    }
  });

  test('GlobosEtaRuta: puntoMedioPorDistancia y puntoAnclaAlternativa eligen el tramo divergente', () {
    // Polilínea con muchos vértices agrupados al inicio y un tramo largo al final
    const ptsAgrupados = <LatLng>[
      LatLng(-15.8400, -70.0300),
      LatLng(-15.8400, -70.0299),
      LatLng(-15.8400, -70.0298),
      LatLng(-15.8400, -70.0297),
      LatLng(-15.8400, -70.0296),
      LatLng(-15.8400, -70.0200), // ~1 km al este
    ];
    final medio = GlobosEtaRuta.puntoMedioPorDistancia(ptsAgrupados);
    // El punto medio real por distancia debe estar cerca de lon -70.0250, no cerca de -70.0298
    expect(medio.longitude, closeTo(-70.0250, 0.001));

    // Ruta principal recta (lon -70.030 -> -70.020) y alternativa que coincide al inicio/final pero se desvía al norte
    const priPts = <LatLng>[
      LatLng(-15.8400, -70.0300),
      LatLng(-15.8400, -70.0270),
      LatLng(-15.8400, -70.0250),
      LatLng(-15.8400, -70.0230),
      LatLng(-15.8400, -70.0200),
    ];
    const altPts = <LatLng>[
      LatLng(-15.8400, -70.0300),
      LatLng(-15.8400, -70.0270),
      LatLng(-15.8370, -70.0250), // desvío ~330 m al norte
      LatLng(-15.8400, -70.0230),
      LatLng(-15.8400, -70.0200),
    ];
    final anclaAlt = GlobosEtaRuta.puntoAnclaAlternativa(altPts, priPts);
    expect(anclaAlt.latitude, closeTo(-15.8370, 0.0005));
    expect(distanciaHaversine(anclaAlt, const LatLng(-15.8400, -70.0250)), greaterThan(250.0));
  });

  testWidgets('GlobosEtaRuta separa verticalmente dos globos cuando proyectan casi en el mismo punto',
      (tester) async {
    final tick = ValueNotifier<int>(0);
    addTearDown(tick.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: GlobosEtaRuta(
              repaintTick: tick,
              viewportSize: const Size(400, 700),
              projectToScreen: (pt) => pt.latitude > -15.839
                  ? const Offset(200, 300)
                  : const Offset(205, 304), // casi superpuestos
              globos: [
                GloboEtaData(
                  texto: '18 min',
                  posicion: const LatLng(-15.838, -70.025),
                  esActiva: true,
                  onTap: () {},
                ),
                GloboEtaData(
                  texto: '22 min',
                  posicion: const LatLng(-15.840, -70.025),
                  esActiva: false,
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final pos18 = tester.getTopLeft(find.text('18 min'));
    final pos22 = tester.getTopLeft(find.text('22 min'));
    expect((pos18.dy - pos22.dy).abs(), greaterThanOrEqualTo(24.0));
  });

  testWidgets('PanelConductor y NavigationSessionController mantienen ETA real del modo en principal y alternativa',
      (tester) async {
    const p0 = LatLng(-15.8330, -70.0215);
    const p1 = LatLng(-15.8365, -70.0315);
    final rutaCaminando = RutaResultado(
      camino: const [1, 2],
      ordenEntregas: const [2],
      inalcanzables: const [],
      distanciaTotal: 1330.0,
      duracionSegundos: 18 * 60.0, // 18 min caminando
      puntosPolilinea: const [p0, p1],
      alternativa: const RutaAlternativa(
        distanciaTotal: 1620.0,
        duracionSegundos: 22 * 60.0, // 22 min caminando (nunca 4 min de auto)
        puntosPolilinea: [p0, LatLng(-15.8315, -70.0265), p1],
      ),
      etasPorModoSegundos: {
        ModoTransporte.auto.index: 3 * 60.0,
        ModoTransporte.moto.index: 3 * 60.0,
        ModoTransporte.bicicleta.index: 5 * 60.0,
        ModoTransporte.caminando.index: 18 * 60.0,
      },
    );

    final esquinas = <int, EsquinaNode>{
      1: const EsquinaNode(id: 1, nombre: 'Av. Floral', posicion: p0),
      2: const EsquinaNode(id: 2, nombre: 'Arco Deustua', posicion: p1),
    };

    Widget buildPanel({required bool usarAlt}) {
      return MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PanelConductor(
              esquinas: esquinas,
              origenSeleccionado: 1,
              entregasSeleccionadas: const [2],
              rutaResultado: rutaCaminando,
              modoTransporte: ModoTransporte.caminando,
              onModoTransporteChanged: (_) {},
              modoClic: ModoClicConductor.agregarEntrega,
              onModoClicChanged: (_) {},
              onEliminarEntrega: (_) {},
              onLimpiarRuta: () {},
              onAbrirAgregarParada: () {},
              onAbrirMenuDemostracion: () {},
              onCentrarEnNodo: (_) {},
              onReordenarParadas: (_, _) {},
              usarRutaAlternativa: usarAlt,
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildPanel(usarAlt: false));
    expect(find.text('18 min • 1.33 km'), findsOneWidget);

    await tester.pumpWidget(buildPanel(usarAlt: true));
    expect(find.text('22 min • 1.62 km'), findsOneWidget);
    expect(find.textContaining('4 min'), findsNothing);

    // Verificar NavigationSessionController con la duración de la alternativa
    final nav = NavigationSessionController(
      voz: VoiceGuidanceService(customSpeaker: (_) async {}),
    );
    addTearDown(nav.dispose);
    nav.iniciar(
      ruta: rutaCaminando,
      modo: ModoTransporte.caminando,
      polilineaActiva: rutaCaminando.alternativa!.puntosPolilinea,
      distanciaOverride: rutaCaminando.alternativa!.distanciaTotal,
      duracionOverrideSegs: rutaCaminando.alternativa!.duracionSegundos,
    );
    expect(nav.tiempoRestanteSegundos, closeTo(22 * 60.0, 1.0));
  });
}
