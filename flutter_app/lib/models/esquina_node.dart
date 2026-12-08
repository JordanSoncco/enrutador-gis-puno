import 'package:latlong2/latlong.dart';

class EsquinaNode {
  final int id;
  final String nombre;
  final LatLng posicion;
  final bool estaBloqueada;
  final bool esPoi;
  final bool esCatastro;
  final bool esVirtual;
  final String? claveCalleBase;
  final double fraccion;
  final int? edgeId;

  const EsquinaNode({
    required this.id,
    required this.nombre,
    required this.posicion,
    this.estaBloqueada = false,
    this.esPoi = false,
    this.esCatastro = false,
    this.esVirtual = false,
    this.claveCalleBase,
    this.fraccion = 0.0,
    this.edgeId,
  });

  EsquinaNode copyWith({
    int? id,
    String? nombre,
    LatLng? posicion,
    bool? estaBloqueada,
    bool? esPoi,
    bool? esCatastro,
    bool? esVirtual,
    String? claveCalleBase,
    double? fraccion,
    int? edgeId,
  }) {
    return EsquinaNode(
      id: id ?? this.id,
      nombre: nombre ?? this.nombre,
      posicion: posicion ?? this.posicion,
      estaBloqueada: estaBloqueada ?? this.estaBloqueada,
      esPoi: esPoi ?? this.esPoi,
      esCatastro: esCatastro ?? this.esCatastro,
      esVirtual: esVirtual ?? this.esVirtual,
      claveCalleBase: claveCalleBase ?? this.claveCalleBase,
      fraccion: fraccion ?? this.fraccion,
      edgeId: edgeId ?? this.edgeId,
    );
  }

  @override
  String toString() => '$nombre (ID: $id)';
}
