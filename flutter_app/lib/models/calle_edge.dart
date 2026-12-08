import 'package:latlong2/latlong.dart';

class CalleEdge {
  final int origen;
  final int destino;
  final double metros;
  final String nombreJiron;
  final bool estaBloqueada;
  final List<LatLng> geometria;
  final bool esCatastro;
  final String? fuente;
  final String? claveBase;
  final int clase; // 0=autopista, 1=troncal, 2=primaria, 3=secundaria, 4=terciaria, 5..6=urbana, 8=peatonal
  final int flags; // bit0: sentido único (origen->destino), bit1: solo peatonal

  const CalleEdge({
    required this.origen,
    required this.destino,
    required this.metros,
    required this.nombreJiron,
    this.estaBloqueada = false,
    this.geometria = const [],
    this.esCatastro = false,
    this.fuente,
    this.claveBase,
    this.clase = 6,
    this.flags = 0,
  });

  CalleEdge copyWith({
    int? origen,
    int? destino,
    double? metros,
    String? nombreJiron,
    bool? estaBloqueada,
    List<LatLng>? geometria,
    bool? esCatastro,
    String? fuente,
    String? claveBase,
    int? clase,
    int? flags,
  }) {
    return CalleEdge(
      origen: origen ?? this.origen,
      destino: destino ?? this.destino,
      metros: metros ?? this.metros,
      nombreJiron: nombreJiron ?? this.nombreJiron,
      estaBloqueada: estaBloqueada ?? this.estaBloqueada,
      geometria: geometria ?? this.geometria,
      esCatastro: esCatastro ?? this.esCatastro,
      fuente: fuente ?? this.fuente,
      claveBase: claveBase ?? this.claveBase,
      clase: clase ?? this.clase,
      flags: flags ?? this.flags,
    );
  }

  bool get esSentidoUnico => (flags & 1) != 0;
  bool get esSoloPeatonal => (flags & 2) != 0;

  String get clave => origen < destino ? '$origen-$destino' : '$destino-$origen';

  /// Clave usada por los bloqueos: un sub-tramo hereda el bloqueo de su cuadra base
  String get claveBloqueo => claveBase ?? clave;
}
