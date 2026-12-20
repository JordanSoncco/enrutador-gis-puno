import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/grafo_vial_puno.dart';
import 'package:flutter_app/core/servicio_ubicacion.dart';
import 'package:flutter_app/main.dart';
import 'package:flutter_app/map/mapa_viewport_adapter.dart';
import 'package:flutter_app/ui/screens/mapa_puno_screen.dart';
import 'package:flutter_app/ui/theme/tema_organic.dart';

class _ProveedorGpsFalso implements ProveedorGps {
  @override
  Future<ResultadoSolicitudGps> obtenerUbicacionActual() async {
    return const ResultadoSolicitudGps(
      estado: EstadoUbicacionGps.centrado,
      lectura: LecturaGps(
        posicion: LatLng(-15.8385, -70.0219),
        precisionMetros: 8.0,
      ),
    );
  }

  @override
  Stream<LecturaGps> flujoUbicacion() => const Stream.empty();

  @override
  Future<bool> abrirAjustesUbicacion() async => true;

  @override
  Future<bool> abrirAjustesApp() async => true;
}

const String _miniGeoJson = '''
{
  "type": "FeatureCollection",
  "features": [
    {"type": "Feature", "properties": {"id": 1, "nombre": "UNAP", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0150, -15.8250]}},
    {"type": "Feature", "properties": {"id": 4, "nombre": "Parque Pino", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0219, -15.8385]}},
    {"type": "Feature", "properties": {"id": 6, "nombre": "Terminal Terrestre", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0120, -15.8480]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 4, "jiron": "Av. El Sol", "metros": 1500.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0150, -15.8250], [-70.0219, -15.8385]]}},
    {"type": "Feature", "properties": {"origen": 4, "destino": 6, "jiron": "Av. Simon Bolivar", "metros": 1200.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0219, -15.8385], [-70.0120, -15.8480]]}}
  ]
}
''';

void main() {
  testWidgets('App smoke test y cambio Tema Oscuro / Tema Claro con FakeMapaViewportAdapter',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => controladorTemaApp.value = ThemeMode.light);

    expect(controladorTemaApp.value, ThemeMode.light);

    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_miniGeoJson, esCatastro: false);
    grafo.cargarPreset(1, [4, 6]);

    await tester.pumpWidget(
      ValueListenableBuilder<ThemeMode>(
        valueListenable: controladorTemaApp,
        builder: (context, mode, _) {
          return MaterialApp(
            themeMode: mode,
            theme: PaletaOrganic.construirTemaClaro(),
            darkTheme: PaletaOrganic.construirTemaOscuro(),
            home: MapaPunoScreen(
              mostrarTeselas: false,
              grafoExterno: grafo,
              viewportBuilder: fakeMapaViewportBuilder,
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MapaPunoScreen), findsOneWidget);
    expect(find.byKey(const Key('fake_map_viewport')), findsOneWidget);
    expect(find.text('INICIO'), findsOneWidget);
    expect(find.text('+ Agregar parada'), findsOneWidget);
    // Fase A: limpieza UI comercial (cero badges técnicos ni botón Vías en pantalla principal)
    expect(find.text('MapLibre GPU • PMTiles offline'), findsNothing);
    expect(find.text('Vías'), findsNothing);
    expect(find.text('40 km/h'), findsNothing);
    expect(tester.takeException(), isNull);

    alternarTemaApp();
    await tester.pumpAndSettle();
    expect(controladorTemaApp.value, ThemeMode.dark);
    expect(tester.takeException(), isNull);

    alternarTemaApp();
    await tester.pumpAndSettle();
    expect(controladorTemaApp.value, ThemeMode.light);
    expect(tester.takeException(), isNull);

    ServicioUbicacion.fijarProveedorPrueba(_ProveedorGpsFalso());
    addTearDown(() => ServicioUbicacion.fijarProveedorPrueba(null));
    await tester.tap(find.byTooltip('Mi Ubicación GPS'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    grafo.dispose();
  });

  testWidgets('EnrutadorPunoApp arranca correctamente con viewport headless',
      (WidgetTester tester) async {
    await tester.pumpWidget(const EnrutadorPunoApp(viewportBuilder: fakeMapaViewportBuilder));
    expect(find.byType(EnrutadorPunoApp), findsOneWidget);
    expect(find.byKey(const Key('fake_map_viewport')), findsOneWidget);
  });
}
