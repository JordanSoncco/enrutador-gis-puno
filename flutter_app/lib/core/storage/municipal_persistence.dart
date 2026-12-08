import 'dart:convert';
import 'dart:io' show Directory, File, Platform;

import 'package:latlong2/latlong.dart';

import '../../models/calle_edge.dart';
import '../gestor_mapa_offline.dart';

class EstadoMunicipalPersistido {
  final List<String> jironesBloqueados;
  final List<String> callesBloqueadas;
  final List<int> esquinasBloqueadas;
  final List<CalleEdge> callesManuales;

  const EstadoMunicipalPersistido({
    this.jironesBloqueados = const [],
    this.callesBloqueadas = const [],
    this.esquinasBloqueadas = const [],
    this.callesManuales = const [],
  });
}

/// Persistencia atomica en disco para bloqueos municipales y calles trazadas manualmente.
class MunicipalPersistence {
  final Directory? overrideDir;

  const MunicipalPersistence({this.overrideDir});

  Future<File> _archivo() async {
    final dir = overrideDir ?? await GestorMapaOffline.obtenerDirectorioDatos();
    return File('${dir.path}${Platform.pathSeparator}estado_municipal_puno.json');
  }

  Future<void> guardar({
    required Iterable<String> jironesBloqueados,
    required Iterable<String> callesBloqueadas,
    required Iterable<int> esquinasBloqueadas,
    required Iterable<CalleEdge> callesManuales,
  }) async {
    try {
      final f = await _archivo();
      final manualJson = callesManuales
          .map((c) => {
                'origen': c.origen,
                'destino': c.destino,
                'metros': c.metros,
                'nombreJiron': c.nombreJiron,
                'flags': c.flags,
                'estaBloqueada': c.estaBloqueada,
                'geometria': c.geometria.map((p) => [p.latitude, p.longitude]).toList(),
              })
          .toList();

      final payload = {
        'version': 2,
        'jironesBloqueados': jironesBloqueados.toList(),
        'callesBloqueadas': callesBloqueadas.toList(),
        'esquinasBloqueadas': esquinasBloqueadas.toList(),
        'callesManuales': manualJson,
      };
      final part = File('${f.path}.part');
      await part.writeAsString(jsonEncode(payload), flush: true);
      await part.rename(f.path);
    } catch (_) {}
  }

  Future<EstadoMunicipalPersistido> cargar() async {
    try {
      final f = await _archivo();
      if (!await f.exists()) return const EstadoMunicipalPersistido();
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;

      final jirones = (raw['jironesBloqueados'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList();
      final calles = (raw['callesBloqueadas'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList();
      final esquinas = (raw['esquinasBloqueadas'] as List<dynamic>? ?? const [])
          .map((e) => (e as num).toInt())
          .toList();

      final manuales = <CalleEdge>[];
      for (final rawM in (raw['callesManuales'] as List<dynamic>? ?? const [])) {
        final m = rawM as Map<String, dynamic>;
        final geoRaw = (m['geometria'] as List<dynamic>? ?? const []);
        final geo = <LatLng>[];
        for (final pt in geoRaw) {
          final pair = pt as List<dynamic>;
          if (pair.length >= 2) {
            geo.add(LatLng((pair[0] as num).toDouble(), (pair[1] as num).toDouble()));
          }
        }
        manuales.add(
          CalleEdge(
            origen: (m['origen'] as num).toInt(),
            destino: (m['destino'] as num).toInt(),
            metros: (m['metros'] as num).toDouble(),
            nombreJiron: m['nombreJiron']?.toString() ?? 'Vía Manual',
            estaBloqueada: m['estaBloqueada'] == true,
            geometria: geo,
            esCatastro: true,
            fuente: 'manual',
            flags: (m['flags'] as num?)?.toInt() ?? 0,
          ),
        );
      }

      return EstadoMunicipalPersistido(
        jironesBloqueados: jirones,
        callesBloqueadas: calles,
        esquinasBloqueadas: esquinas,
        callesManuales: manuales,
      );
    } catch (_) {
      return const EstadoMunicipalPersistido();
    }
  }
}
