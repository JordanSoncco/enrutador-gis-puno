import 'package:flutter/material.dart';

import '../../core/engine/routing_engine_client.dart';
import '../../ui/theme/tema_organic.dart';

/// Barra superior guía / alerta nativa, atribución y tarjeta de métricas Bloom + B+Tree.
class TopGuideBanner extends StatelessWidget {
  final String text;
  final Color color;
  final IconData icon;
  final VoidCallback onClose;

  const TopGuideBanner({
    super.key,
    required this.text,
    required this.color,
    required this.icon,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(color: Colors.black38, blurRadius: 10, offset: Offset(0, 3)),
        ],
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          InkWell(
            onTap: onClose,
            child: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
          ),
        ],
      ),
    );
  }
}

class SearchIndexMetricsCard extends StatelessWidget {
  final SearchIndexStats stats;
  final double ultimaBusquedaUs;
  final bool pmtilesListo;

  const SearchIndexMetricsCard({
    super.key,
    required this.stats,
    required this.ultimaBusquedaUs,
    required this.pmtilesListo,
  });

  @override
  Widget build(BuildContext context) {
    final p = PaletaOrganic.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.superficie,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divisor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'MAPA GPU + BÚSQUEDA C++20 (BLOOM + B+TREE)',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: p.acentoPrimario,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Vector Base: ${pmtilesListo ? "puno_base.pmtiles offline (MapLibre GPU 60 FPS)" : "estilo remoto / fallback"}',
            style: TextStyle(fontSize: 11.5, color: p.textoPrincipal),
          ),
          const SizedBox(height: 2),
          Text(
            'B+Tree (h=${stats.bplusHeight}, hojas=${stats.bplusLeaves}, entradas=${stats.bplusEntries})',
            style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
          ),
          Text(
            'Bloom Filter (${(stats.bloomBits / 8192).toStringAsFixed(1)} KB, k=${stats.bloomHashes}, rechazos O(1)=${stats.bloomRejections}) • última consulta: ${ultimaBusquedaUs.toStringAsFixed(1)} µs',
            style: TextStyle(fontSize: 11.5, color: p.textoSecundario),
          ),
        ],
      ),
    );
  }
}
