import 'package:latlong2/latlong.dart';

class InstruccionVial {
  final String nombreJiron;
  final double metros;
  final int cuadras;
  final int clase;

  const InstruccionVial({
    required this.nombreJiron,
    required this.metros,
    required this.cuadras,
    this.clase = 6,
  });
}

class RutaResultado {
  final List<int> camino;
  final List<int> ordenEntregas;
  final List<int> inalcanzables;
  final double distanciaTotal;
  final List<LatLng> puntosPolilinea;
  final List<InstruccionVial> instrucciones;
  final double tiempoCalculoMs;
  final int solverCode;

  const RutaResultado({
    required this.camino,
    required this.ordenEntregas,
    required this.inalcanzables,
    required this.distanciaTotal,
    required this.puntosPolilinea,
    this.instrucciones = const [],
    this.tiempoCalculoMs = 0.0,
    this.solverCode = 1,
  });

  factory RutaResultado.vacio() {
    return const RutaResultado(
      camino: [],
      ordenEntregas: [],
      inalcanzables: [],
      distanciaTotal: 0.0,
      puntosPolilinea: [],
      instrucciones: [],
      tiempoCalculoMs: 0.0,
      solverCode: 1,
    );
  }

  String get solverEtiqueta => switch (solverCode) {
        2 => 'A* Bidireccional',
        3 => 'A* + Held-Karp',
        4 => 'A* + SA+2-opt',
        5 => 'Dijkstra + Voraz',
        6 => 'CCH',
        7 => 'CCH + Held-Karp',
        8 => 'CCH + SA+2-opt',
        9 => 'Bellman-Ford Energético',
        _ => 'Dijkstra CSR',
      };

  bool get esVacio => camino.isEmpty;
  bool get tieneInalcanzables => inalcanzables.isNotEmpty;
}
