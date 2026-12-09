import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/grafo_vial_puno.dart';
import 'package:flutter_app/core/servicio_brujula.dart';
import 'package:flutter_app/core/servicio_ubicacion.dart';
import 'package:flutter_app/map/mapa_viewport_adapter.dart';
import 'package:flutter_app/ui/screens/mapa_puno_screen.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';
import 'package:flutter_app/ui/widgets/boton_brujula.dart';

class _ProveedorGpsMock implements ProveedorGps {
  @override
  Future<ResultadoSolicitudGps> obtenerUbicacionActual() async => const ResultadoSolicitudGps(
        estado: EstadoUbicacionGps.centrado,
        lectura: LecturaGps(posicion: LatLng(-15.8385, -70.0219), precisionMetros: 6.0, rumboGrados: 45.0),
      );

  @override
  Stream<LecturaGps> flujoUbicacion() => const Stream.empty();

  @override
  Future<bool> abrirAjustesUbicacion() async => true;

  @override
  Future<bool> abrirAjustesApp() async => true;
}

class _ProveedorBrujulaMock implements ProveedorBrujula {
  final StreamController<double> ctrl = StreamController<double>.broadcast();
  @override
  bool get disponible => true;
  @override
  Stream<double> get flujoAzimutGrados => ctrl.stream;
}

void main() {
  test('ServicioBrujula calcula azimut compensado y suaviza cruce 355->5 grados sin salto', () {
    final az = ServicioBrujula.calcularAzimutCompensado(0.0, 0.0, 9.81, 0.0, 25.0, -40.0);
    expect(az, isNotNull);
    expect(az!, inInclusiveRange(0.0, 360.0));

    final smooth = ServicioBrujula.suavizarAngulo(355.0, 5.0, alpha: 0.5);
    expect(smooth < 5.0 || smooth > 355.0, isTrue);
  });

  testWidgets('BotonBrujula y ciclo GPS de 3 estados operan en MapaPunoScreen', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final brujulaMock = _ProveedorBrujulaMock();
    ServicioBrujula.fijarProveedorPrueba(brujulaMock);
    ServicioUbicacion.fijarProveedorPrueba(_ProveedorGpsMock());
    addTearDown(() async {
      ServicioBrujula.fijarProveedorPrueba(null);
      ServicioUbicacion.fijarProveedorPrueba(null);
      await brujulaMock.ctrl.close();
    });

    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(
      '{"type":"FeatureCollection","features":['
      '{"type":"Feature","properties":{"id":1,"nombre":"Puno"},"geometry":{"type":"Point","coordinates":[-70.0219,-15.8385]}}'
      ']}',
      esCatastro: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: PaletaOrganic.construirTemaOscuro(),
        home: MapaPunoScreen(
          mostrarTeselas: false,
          grafoExterno: grafo,
          viewportBuilder: fakeMapaViewportBuilder,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BotonBrujula), findsOneWidget);

    final btnGps = find.byTooltip('Mi Ubicación GPS');
    // 1er toque -> centrado
    await tester.tap(btnGps);
    await tester.pumpAndSettle();
    expect(find.descendant(of: btnGps, matching: find.byIcon(Icons.my_location_rounded)), findsOneWidget);

    // 2do toque -> siguiendo (gps_fixed)
    await tester.tap(btnGps);
    await tester.pumpAndSettle();
    expect(find.descendant(of: btnGps, matching: find.byIcon(Icons.gps_fixed_rounded)), findsOneWidget);

    // 3er toque -> siguiendoConBrujula (explore)
    await tester.tap(btnGps);
    await tester.pumpAndSettle();
    expect(find.descendant(of: btnGps, matching: find.byIcon(Icons.explore_rounded)), findsOneWidget);

    // Tocar Brújula restablece Norte y baja de siguiendoConBrujula a siguiendo
    await tester.tap(find.byTooltip('Orientar al Norte'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: btnGps, matching: find.byIcon(Icons.gps_fixed_rounded)), findsOneWidget);

    grafo.dispose();
  });
}
