import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:sensors_plus/sensors_plus.dart';

/// Proveedor abstracto de rumbo magnético para permitir inyección de pruebas.
abstract class ProveedorBrujula {
  bool get disponible;
  Stream<double> get flujoAzimutGrados;
}

class _ProveedorBrujulaSensorsPlus implements ProveedorBrujula {
  @override
  bool get disponible {
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<double> get flujoAzimutGrados {
    if (!disponible) return const Stream<double>.empty();
    late final StreamController<double> ctrl;
    StreamSubscription<AccelerometerEvent>? subAcc;
    StreamSubscription<MagnetometerEvent>? subMag;

    double ax = 0.0, ay = 0.0, az = 9.81;
    bool tieneAcc = false;
    double? suavizado;
    DateTime ultimoEmit = DateTime.fromMillisecondsSinceEpoch(0);

    ctrl = StreamController<double>.broadcast(
      onListen: () {
        try {
          subAcc = accelerometerEventStream(
            samplingPeriod: const Duration(milliseconds: 80),
          ).listen((e) {
            ax = e.x;
            ay = e.y;
            az = e.z;
            tieneAcc = true;
          }, onError: (_) {});

          subMag = magnetometerEventStream(
            samplingPeriod: const Duration(milliseconds: 80),
          ).listen((m) {
            if (!tieneAcc) return;
            final now = DateTime.now();
            if (now.difference(ultimoEmit).inMilliseconds < 65) return;
            final rawDeg = ServicioBrujula.calcularAzimutCompensado(
              ax,
              ay,
              az,
              m.x,
              m.y,
              m.z,
            );
            if (rawDeg == null) return;
            suavizado = suavizado == null
                ? rawDeg
                : ServicioBrujula.suavizarAngulo(suavizado!, rawDeg, alpha: 0.24);
            ultimoEmit = now;
            if (!ctrl.isClosed) ctrl.add(suavizado!);
          }, onError: (_) {});
        } catch (_) {}
      },
      onCancel: () {
        subAcc?.cancel();
        subMag?.cancel();
      },
    );
    return ctrl.stream;
  }
}

/// Servicio de brújula real con cálculo de azimut compensado por inclinación y filtro pasa-bajos.
class ServicioBrujula {
  static ProveedorBrujula _proveedor = _ProveedorBrujulaSensorsPlus();

  static void fijarProveedorPrueba(ProveedorBrujula? mock) {
    _proveedor = mock ?? _ProveedorBrujulaSensorsPlus();
  }

  static bool get disponible => _proveedor.disponible;

  static Stream<double> get flujoAzimutGrados => _proveedor.flujoAzimutGrados;

  /// Calcula el azimut magnético [0, 360) grados compensado por inclinación usando gravedad + magnetómetro.
  static double? calcularAzimutCompensado(
    double ax,
    double ay,
    double az,
    double mx,
    double my,
    double mz,
  ) {
    final normG = math.sqrt(ax * ax + ay * ay + az * az);
    if (normG < 1.0) return null;
    final gx = ax / normG;
    final gy = ay / normG;
    final gz = az / normG;

    // E = M x G (vector Este horizontal)
    double ex = my * gz - mz * gy;
    double ey = mz * gx - mx * gz;
    double ez = mx * gy - my * gx;
    final normE = math.sqrt(ex * ex + ey * ey + ez * ez);
    if (normE < 0.1) return null;
    ex /= normE;
    ey /= normE;
    ez /= normE;

    // N = G x E (vector Norte horizontal)
    final nx = gy * ez - gz * ey;
    final ny = gz * ex - gx * ez;

    // En pantalla del móvil (+Y arriba = Norte del teléfono, +X derecha = Este del teléfono)
    var azimut = math.atan2(ex * 0.0 + ey, nx * 0.0 + ny) * (180.0 / math.pi);
    azimut = (azimut + 360.0) % 360.0;
    return azimut;
  }

  /// Filtro circular exponencial sin salto en 0°/360°.
  static double suavizarAngulo(double previoGrados, double nuevoGrados, {double alpha = 0.22}) {
    final pRad = previoGrados * math.pi / 180.0;
    final nRad = nuevoGrados * math.pi / 180.0;
    final x = (1.0 - alpha) * math.cos(pRad) + alpha * math.cos(nRad);
    final y = (1.0 - alpha) * math.sin(pRad) + alpha * math.sin(nRad);
    final res = math.atan2(y, x) * (180.0 / math.pi);
    return (res + 360.0) % 360.0;
  }
}
