import 'package:latlong2/latlong.dart';

enum TipoManiobra {
  salir,
  recto,
  ligeroDerecha,
  derecha,
  fuerteDerecha,
  ligeroIzquierda,
  izquierda,
  fuerteIzquierda,
  vueltaU,
  rotonda,
  llegar;

  static TipoManiobra fromCode(int code) {
    if (code >= 0 && code < TipoManiobra.values.length) {
      return TipoManiobra.values[code];
    }
    return TipoManiobra.recto;
  }

  String get textoAccion => switch (this) {
        TipoManiobra.salir => 'Sal por',
        TipoManiobra.recto => 'Continúa recto por',
        TipoManiobra.ligeroDerecha => 'Gira levemente a la derecha hacia',
        TipoManiobra.derecha => 'Gira a la derecha hacia',
        TipoManiobra.fuerteDerecha => 'Gira cerrado a la derecha hacia',
        TipoManiobra.ligeroIzquierda => 'Gira levemente a la izquierda hacia',
        TipoManiobra.izquierda => 'Gira a la izquierda hacia',
        TipoManiobra.fuerteIzquierda => 'Gira cerrado a la izquierda hacia',
        TipoManiobra.vueltaU => 'Haz un retorno en U hacia',
        TipoManiobra.rotonda => 'Toma la rotonda hacia',
        TipoManiobra.llegar => 'Llegaste a tu destino en',
      };
}

class InstruccionVial {
  final String nombreJiron;
  final double metros;
  final int cuadras;
  final int clase;
  final TipoManiobra tipo;
  final LatLng? puntoGiro;
  final double duracionSegundos;
  final double rumboAntes;
  final double rumboDespues;

  const InstruccionVial({
    required this.nombreJiron,
    required this.metros,
    required this.cuadras,
    this.clase = 6,
    this.tipo = TipoManiobra.recto,
    this.puntoGiro,
    this.duracionSegundos = 0.0,
    this.rumboAntes = 0.0,
    this.rumboDespues = 0.0,
  });
}

class RutaAlternativa {
  final double distanciaTotal;
  final double duracionSegundos;
  final List<LatLng> puntosPolilinea;
  final List<InstruccionVial> maniobras;

  const RutaAlternativa({
    required this.distanciaTotal,
    required this.duracionSegundos,
    required this.puntosPolilinea,
    this.maniobras = const [],
  });
}

class RutaResultado {
  final List<int> camino;
  final List<int> ordenEntregas;
  final List<int> inalcanzables;
  final double distanciaTotal;
  final double duracionSegundos;
  final List<LatLng> puntosPolilinea;
  final List<InstruccionVial> instrucciones;
  final RutaAlternativa? alternativa;
  final Map<int, double> etasPorModoSegundos;
  final double tiempoCalculoMs;
  final int solverCode;

  const RutaResultado({
    required this.camino,
    required this.ordenEntregas,
    required this.inalcanzables,
    required this.distanciaTotal,
    this.duracionSegundos = 0.0,
    required this.puntosPolilinea,
    this.instrucciones = const [],
    this.alternativa,
    this.etasPorModoSegundos = const {},
    this.tiempoCalculoMs = 0.0,
    this.solverCode = 1,
  });

  factory RutaResultado.vacio() {
    return const RutaResultado(
      camino: [],
      ordenEntregas: [],
      inalcanzables: [],
      distanciaTotal: 0.0,
      duracionSegundos: 0.0,
      puntosPolilinea: [],
      instrucciones: [],
      alternativa: null,
      etasPorModoSegundos: {},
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
