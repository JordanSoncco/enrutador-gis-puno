import 'package:latlong2/latlong.dart';

import '../../core/grafo_vial_puno.dart';
import '../../ui/widgets/panel_conductor.dart';

/// Controlador de toques e interacción del Modo Conductor (paradas proyectadas OSRM/Valhalla).
class DriverController {
  final GrafoVialPuno grafo;

  DriverController(this.grafo);

  Future<({bool accepted, String? feedback})> manejarToqueMapa(
    LatLng latLng, {
    required ModoClicConductor modoClic,
    required double tolEsquinaM,
    required double tolCalleM,
  }) async {
    final idNodo = await grafo.resolverToqueConductorAsync(
      latLng,
      tolEsquinaM: tolEsquinaM,
      tolCalleM: tolCalleM,
    );

    if (idNodo == null) {
      return (
        accepted: false,
        feedback: 'Toca sobre una calle o esquina de la Región Puno para fijar el punto.',
      );
    }

    if (modoClic == ModoClicConductor.fijarOrigen || grafo.origenSeleccionado == null) {
      grafo.fijarOrigen(idNodo);
      return (accepted: true, feedback: null);
    }

    if (idNodo == grafo.origenSeleccionado) {
      return (accepted: false, feedback: null);
    }

    if (!grafo.modoRepartidor) {
      grafo.fijarDestinoUnico(idNodo);
      return (accepted: true, feedback: null);
    }

    if (grafo.entregasSeleccionadas.contains(idNodo)) {
      grafo.eliminarEntrega(idNodo);
    } else {
      grafo.agregarEntrega(idNodo);
    }
    return (accepted: true, feedback: null);
  }
}
