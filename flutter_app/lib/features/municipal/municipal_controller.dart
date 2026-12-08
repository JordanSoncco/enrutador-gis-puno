import 'package:latlong2/latlong.dart';

import '../../core/grafo_vial_puno.dart';
import '../../ui/widgets/panel_municipal.dart';

/// Controlador del Modo Municipal: bloqueos O(k) y trazo seguro de calles vía C++20.
class MunicipalController {
  final GrafoVialPuno grafo;

  MunicipalController(this.grafo);

  Future<({String mensaje, bool esAlerta, bool recalcular})> ejecutarHerramienta({
    required HerramientaMunicipal herramienta,
    required LatLng latLng,
    required double tolM,
  }) async {
    switch (herramienta) {
      case HerramientaMunicipal.ninguna:
      case HerramientaMunicipal.trazarNuevaCalle:
        return (mensaje: '', esAlerta: false, recalcular: false);

      case HerramientaMunicipal.bloquearCuadra:
        final snap = await grafo.buscarCalleRTreeAsync(latLng, maxMetros: tolM);
        if (snap == null) {
          return (
            mensaje: 'Toca directamente sobre una cuadra para bloquearla.',
            esAlerta: true,
            recalcular: false,
          );
        }
        final claveBloq = snap.uExt < snap.vExt
            ? '${snap.uExt}-${snap.vExt}'
            : '${snap.vExt}-${snap.uExt}';
        final nuevoEstado = !grafo.callesBloqueadas.contains(claveBloq);
        grafo.alternarBloqueoCalle(snap.uExt, snap.vExt, nuevoEstado);
        return (
          mensaje: nuevoEstado
              ? 'Cuadra bloqueada: ${snap.nombreJiron} (${snap.metrosArista.toStringAsFixed(0)} m)'
              : 'Cuadra reabierta: ${snap.nombreJiron}',
          esAlerta: nuevoEstado,
          recalcular: true,
        );

      case HerramientaMunicipal.bloquearJiron:
        final snap = await grafo.buscarCalleRTreeAsync(latLng, maxMetros: tolM);
        if (snap == null) {
          return (
            mensaje: 'Toca sobre una avenida o jirón para cerrarlo.',
            esAlerta: true,
            recalcular: false,
          );
        }
        final jiron = grafo.resolverNombreCanonicoJiron(snap.nombreJiron);
        final nuevoEstado = !grafo.jironesBloqueados.contains(jiron);
        grafo.alternarBloqueoJiron(jiron, nuevoEstado);
        return (
          mensaje: nuevoEstado
              ? 'Cerrado en toda su extensión: $jiron'
              : 'Vía reabierta al tránsito: $jiron',
          esAlerta: nuevoEstado,
          recalcular: true,
        );

      case HerramientaMunicipal.bloquearEsquina:
        final snap = await grafo.buscarCalleRTreeAsync(latLng, maxMetros: tolM);
        if (snap == null) {
          return (
            mensaje: 'Toca sobre una esquina/intersección para cerrarla.',
            esAlerta: true,
            recalcular: false,
          );
        }
        final infoU = grafo.usaIsolateNativo
            ? await grafo.isolateClient.obtenerCoordNodo(snap.uExt)
            : null;
        final infoV = grafo.usaIsolateNativo
            ? await grafo.isolateClient.obtenerCoordNodo(snap.vExt)
            : null;
        int targetId = snap.fractionT <= 0.5 ? snap.uExt : snap.vExt;
        String targetNom = 'Esquina #$targetId';
        if (infoU != null && infoV != null) {
          targetNom = targetId == snap.uExt ? infoU.nombre : infoV.nombre;
        }
        final esqMem = grafo.obtenerEsquina(targetId);
        if (esqMem != null) targetNom = esqMem.nombre;

        final nuevoEstado = !grafo.esquinasBloqueadas.contains(targetId);
        grafo.alternarBloqueoEsquina(targetId, nuevoEstado);
        return (
          mensaje: nuevoEstado
              ? 'Esquina bloqueada: $targetNom'
              : 'Esquina habilitada: $targetNom',
          esAlerta: nuevoEstado,
          recalcular: true,
        );
    }
  }
}
