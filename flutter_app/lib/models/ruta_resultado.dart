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

  const RutaResultado({
    required this.camino,
    required this.ordenEntregas,
    required this.inalcanzables,
    required this.distanciaTotal,
    required this.puntosPolilinea,
    this.instrucciones = const [],
    this.tiempoCalculoMs = 0.0,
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
    );
  }

  bool get esVacio => camino.isEmpty;
  bool get tieneInalcanzables => inalcanzables.isNotEmpty;
}
