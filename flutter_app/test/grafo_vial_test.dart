import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:flutter_app/core/grafo_vial_puno.dart';

const String _mallaSinteticaGeoJson = '''
{
  "type": "FeatureCollection",
  "features": [
    {"type": "Feature", "properties": {"id": 1, "nombre": "UNAP", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0250, -15.8350]}},
    {"type": "Feature", "properties": {"id": 2, "nombre": "Cruce Norte", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0200, -15.8350]}},
    {"type": "Feature", "properties": {"id": 3, "nombre": "Cruce Sur", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0250, -15.8400]}},
    {"type": "Feature", "properties": {"id": 6, "nombre": "Terminal", "poi": 1}, "geometry": {"type": "Point", "coordinates": [-70.0200, -15.8400]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 6, "jiron": "Av. Simon Bolivar", "metros": 300.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0250, -15.8350], [-70.0200, -15.8400]]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 2, "jiron": "Av. El Sol", "metros": 400.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0250, -15.8350], [-70.0200, -15.8350]]}},
    {"type": "Feature", "properties": {"origen": 2, "destino": 6, "jiron": "Av. La Torre", "metros": 450.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0200, -15.8350], [-70.0200, -15.8400]]}},
    {"type": "Feature", "properties": {"origen": 1, "destino": 3, "jiron": "Jr. Lima", "metros": 500.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0250, -15.8350], [-70.0250, -15.8400]]}},
    {"type": "Feature", "properties": {"origen": 3, "destino": 6, "jiron": "Jr. Lima", "metros": 520.0}, "geometry": {"type": "LineString", "coordinates": [[-70.0250, -15.8400], [-70.0200, -15.8400]]}}
  ]
}
''';

void main() {
  test('Bloqueo de cuadra y jiron recalcula ruta sin atravesar vias cerradas', () {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_mallaSinteticaGeoJson, esCatastro: false);
    grafo.cargarPreset(1, [6]);

    // Ruta inicial directa por Av. Simon Bolivar (300 m)
    expect(grafo.rutaResultado.camino, [1, 6]);
    expect(grafo.rutaResultado.distanciaTotal, closeTo(300.0, 0.1));
    expect(grafo.rutaAtraviesaBloqueo(grafo.rutaResultado), isFalse);

    // 1. Bloquear Av. Simon Bolivar -> debe rodear por 1 -> 2 -> 6 (850 m)
    grafo.alternarBloqueoJiron('Av. Simon Bolivar', true);
    expect(grafo.rutaResultado.camino, [1, 2, 6]);
    expect(grafo.rutaResultado.distanciaTotal, closeTo(850.0, 0.1));
    expect(grafo.rutaAtraviesaBloqueo(grafo.rutaResultado), isFalse);

    // Verificar que estaBloqueada = true se marco en la arista en memoria
    final avBolivar = grafo.calles.firstWhere((c) => c.nombreJiron == 'Av. Simon Bolivar');
    expect(avBolivar.estaBloqueada, isTrue);

    // 2. Bloquear esquina 2 -> debe rodear por 1 -> 3 -> 6 (1020 m)
    grafo.alternarBloqueoEsquina(2, true);
    expect(grafo.rutaResultado.camino, [1, 3, 6]);
    expect(grafo.rutaResultado.distanciaTotal, closeTo(1020.0, 0.1));
    expect(grafo.rutaAtraviesaBloqueo(grafo.rutaResultado), isFalse);

    // 3. Bloquear tambien Jr. Lima -> destino 6 queda 100% encerrado e inalcanzable
    grafo.alternarBloqueoJiron('Jr. Lima', true);
    expect(grafo.rutaResultado.tieneInalcanzables, isTrue);
    expect(grafo.rutaResultado.inalcanzables, contains(6));
    expect(grafo.rutaAtraviesaBloqueo(grafo.rutaResultado), isFalse);

    grafo.dispose();
  });

  test('Parada virtual sobre cuadra bloqueada hereda el bloqueo y no permite paso', () {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_mallaSinteticaGeoJson, esCatastro: false);
    grafo.fijarOrigen(1);

    // Crear parada virtual a mitad de la cuadra 1-2 (Av. El Sol)
    final idVirtual = grafo.resolverNodoParaToqueConductor(
      const LatLng(-15.8350, -70.0225),
      tolEsquinaM: 5.0,
      tolCalleM: 50.0,
    );
    expect(idVirtual, isNotNull);
    grafo.agregarEntrega(idVirtual!);
    grafo.agregarEntrega(6);

    expect(grafo.rutaResultado.inalcanzables, isEmpty);

    // Bloquear la cuadra base 1-2 -> la parada virtual en 1-2 debe quedar inalcanzable
    grafo.alternarBloqueoCalle(1, 2, true);
    expect(grafo.rutaResultado.inalcanzables, contains(idVirtual));
    expect(grafo.rutaAtraviesaBloqueo(grafo.rutaResultado), isFalse);

    grafo.dispose();
  });

  test('Dibujar nueva calle calcula metros Haversine y habilita ruteo inmediato', () {
    final grafo = GrafoVialPuno();
    grafo.parsearGeoJsonEnMemoria(_mallaSinteticaGeoJson, esCatastro: false);

    // Cerrar rutas hacia 6 (excepto 1 -> 3 que mide 500m)
    grafo.alternarBloqueoJiron('Av. Simon Bolivar', true);
    grafo.alternarBloqueoJiron('Av. El Sol', true);
    grafo.alternarBloqueoCalle(3, 6, true);
    grafo.cargarPreset(1, [6]);
    expect(grafo.rutaResultado.inalcanzables, contains(6));

    // Dibujar nueva calle entre esquina 3 (-15.8400, -70.0250) y esquina 2 (-15.8350, -70.0200) ("Jr. Los Incas")
    final engIni = grafo.calcularEnganche(const LatLng(-15.8400, -70.0250), tolMetros: 30.0);
    final prep = grafo.prepararPropuestaNuevaCalle(
      engIni,
      const LatLng(-15.8350, -70.0200),
      tolMetros: 30.0,
    );
    expect(prep.propuesta, isNotNull);
    expect(prep.propuesta!.metros, greaterThan(500.0));

    final nueva = grafo.confirmarNuevaCalle(prep.propuesta!, 'Jr. Los Incas');
    expect(nueva.nombreJiron, 'Jr. Los Incas');
    expect(nueva.esCatastro, isTrue);

    // Ahora 6 vuelve a ser alcanzable a traves de 1 -> 3 -> 2 -> 6 usando la nueva via
    expect(grafo.rutaResultado.inalcanzables, isEmpty);
    expect(grafo.rutaResultado.camino, [1, 3, 2, 6]);

    grafo.dispose();
  });
}
