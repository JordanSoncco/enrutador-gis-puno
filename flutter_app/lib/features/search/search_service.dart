import 'dart:async';

import '../../core/engine/routing_isolate.dart';
import '../../core/grafo_vial_puno.dart';

/// Fachada de búsqueda alfanumérica y catastral con debounce y métricas Bloom + B+Tree C++20.
class PunoSearchService {
  final GrafoVialPuno grafo;
  Timer? _debounce;

  PunoSearchService(this.grafo);

  Future<SearchBatchResult> buscar(
    String query, {
    int kindMask = 7,
    int limit = 30,
  }) =>
      grafo.buscarEnPunoAsync(query, kindMask: kindMask, limit: limit);

  void programarBusqueda(
    String query, {
    int kindMask = 7,
    int limit = 30,
    Duration delay = const Duration(milliseconds: 80),
    required void Function(SearchBatchResult result) onResults,
  }) {
    _debounce?.cancel();
    _debounce = Timer(delay, () async {
      final res = await buscar(query, kindMask: kindMask, limit: limit);
      onResults(res);
    });
  }

  Future<bool> verificarCodigoCatastralBloom(String codCat) {
    if (!grafo.usaIsolateNativo) return Future.value(false);
    return grafo.isolateClient.existeCodigoCatastralBloom(codCat);
  }

  void dispose() {
    _debounce?.cancel();
  }
}
