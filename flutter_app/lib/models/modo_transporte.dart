import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'ruta_resultado.dart';

enum ModoTransporte {
  auto('Auto / Taxi', Icons.directions_car_filled_rounded, 40.0),
  moto('Moto / Reparto', Icons.two_wheeler_rounded, 35.0),
  bicicleta('Bicicleta', Icons.pedal_bike_rounded, 15.0),
  caminando('Caminando', Icons.directions_walk_rounded, 4.5);

  const ModoTransporte(this.etiqueta, this.icono, this.velocidadKmh);

  final String etiqueta;
  final IconData icono;
  final double velocidadKmh;

  /// Máscara enviada a C++ (`motor_fijar_modo`) y al Mock:
  /// bit0 = bloquear contramano (`oneway`), bit1 = bloquear vías solo peatonales.
  /// Auto y Moto respetan `oneway` y evitan peatonales (3); Bicicleta evita peatonales (2); Caminando permite todo (0).
  int get mascaraMotor {
    switch (this) {
      case ModoTransporte.auto:
      case ModoTransporte.moto:
        return 3;
      case ModoTransporte.bicicleta:
        return 2;
      case ModoTransporte.caminando:
        return 0;
    }
  }

  /// Velocidad máxima del modo en carretera interprovincial (km/h).
  double get velocidadTopeCarreteraKmh {
    switch (this) {
      case ModoTransporte.auto:
        return 75.0;
      case ModoTransporte.moto:
        return 65.0;
      case ModoTransporte.bicicleta:
        return 18.0;
      case ModoTransporte.caminando:
        return 4.5;
    }
  }

  /// Velocidad efectiva (km/h) para una clase de vía (0=autopista/troncal .. 8=peatonal).
  double velocidadParaClaseKmh(int clase) {
    if (this == ModoTransporte.caminando) return 4.5;
    final double velVia;
    switch (clase) {
      case 0:
      case 1:
        velVia = 75.0;
        break;
      case 2:
        velVia = 60.0;
        break;
      case 3:
        velVia = 50.0;
        break;
      case 4:
        velVia = 40.0;
        break;
      case 5:
      case 6:
        velVia = 32.0;
        break;
      default:
        velVia = 22.0;
    }
    return math.min(velocidadTopeCarreteraKmh, velVia);
  }

  /// Calcula la duración estimada para recorrer [metros] (o ponderada por tipo de vía si se provee [ruta]).
  Duration calcularDuracion(double metros, {RutaResultado? ruta}) {
    if (metros <= 0) return Duration.zero;
    if (ruta != null && ruta.instrucciones.isNotEmpty) {
      double segs = 0.0;
      for (final inst in ruta.instrucciones) {
        final vMs = velocidadParaClaseKmh(inst.clase) / 3.6;
        if (vMs > 0) segs += inst.metros / vMs;
      }
      if (segs > 0) {
        final s = segs.ceil();
        return Duration(seconds: s < 60 ? 60 : s);
      }
    }
    final metrosPorSegundo = velocidadKmh / 3.6;
    final segundos = (metros / metrosPorSegundo).ceil();
    return Duration(seconds: segundos < 60 ? 60 : segundos);
  }

  /// Texto corto de duración a partir de segundos exactos calculados en C++.
  static String formatearDuracionSegundos(double segundos) {
    if (segundos <= 0) return '0 min';
    final totalMin = (segundos / 60.0).ceil();
    if (totalMin < 60) {
      return '$totalMin min';
    }
    final horas = totalMin ~/ 60;
    final mins = totalMin % 60;
    if (mins == 0) return '$horas h';
    return '$horas h ${mins.toString().padLeft(2, '0')} min';
  }

  /// Texto corto de tiempo estimado (ej. "12 min" o "1 h 05 min").
  String formatearTiempo(double metros, {RutaResultado? ruta}) {
    if (metros <= 0) return '0 min';
    final dur = calcularDuracion(metros, ruta: ruta);
    return formatearDuracionSegundos(dur.inSeconds.toDouble());
  }

  /// Texto de distancia formateado (ej. "3.88 km" o "420 m").
  static String formatearDistancia(double metros) {
    if (metros <= 0) return '0 m';
    if (metros < 1000.0) {
      return '${metros.round()} m';
    }
    return '${(metros / 1000.0).toStringAsFixed(2)} km';
  }

  /// Resumen combinado estilo Organic Maps / Google Maps: "12 min • 3.88 km".
  String resumenEtaDistancia(double metros, {RutaResultado? ruta}) {
    return '${formatearTiempo(metros, ruta: ruta)} • ${formatearDistancia(metros)}';
  }
}
