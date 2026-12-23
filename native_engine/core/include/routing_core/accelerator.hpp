#pragma once
// SearchContext (generation counter O(1)), IAceleradorRuteo y RoutingEngine.
#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

#include "routing_core/cadastre_pipeline.hpp"
#include "routing_core/graph_csr.hpp"
#include "routing_core/search_index.hpp"
#include "routing_core/spatial_rtree.hpp"
#include "routing_core/types.hpp"

namespace routing_core {

struct SearchContext {
    std::vector<float> dist;
    std::vector<NodeId> parent;
    std::vector<EdgeId> parent_edge;
    std::vector<std::uint32_t> seen_gen;
    std::uint32_t gen = 1;
    std::vector<std::pair<float, NodeId>> heap;
    std::uint32_t last_expanded = 0;

    void reset(std::size_t n) {
        if (dist.size() < n) {
            dist.assign(n, INF_DIST);
            parent.assign(n, INVALID_NODE);
            parent_edge.assign(n, INVALID_EDGE);
            seen_gen.assign(n, 0);
        }
        ++gen;
        if (gen == 0) {
            std::fill(seen_gen.begin(), seen_gen.end(), 0);
            gen = 1;
        }
        heap.clear();
        last_expanded = 0;
    }

    bool visited(NodeId u) const { return seen_gen[u] == gen; }
    float getDist(NodeId u) const { return seen_gen[u] == gen ? dist[u] : INF_DIST; }

    void setDist(NodeId u, float d, NodeId p, EdgeId e) {
        seen_gen[u] = gen;
        dist[u] = d;
        parent[u] = p;
        parent_edge[u] = e;
    }

    void heapPush(float d, NodeId u) {
        heap.emplace_back(d, u);
        std::size_t i = heap.size() - 1;
        while (i > 0) {
            const std::size_t p = (i - 1) >> 1;
            if (heap[p].first <= d) break;
            heap[i] = heap[p];
            i = p;
        }
        heap[i] = {d, u};
    }

    std::pair<float, NodeId> heapPop() {
        const auto top = heap.front();
        const auto last = heap.back();
        heap.pop_back();
        if (!heap.empty()) {
            std::size_t i = 0;
            const std::size_t sz = heap.size();
            const std::size_t half = sz >> 1;
            while (i < half) {
                std::size_t c = (i << 1) + 1;
                if (c + 1 < sz && heap[c + 1].first < heap[c].first) ++c;
                if (last.first <= heap[c].first) break;
                heap[i] = heap[c];
                i = c;
            }
            heap[i] = last;
        }
        return top;
    }
};

// Camino reconstruido punto-a-punto (esquina exacta o parada proyectada sobre arista).
struct PointToPointPath {
    bool found = false;
    double total_cost = INF_COST;
    double total_distance_m = 0.0;
    double total_time_s = 0.0;
    bool same_edge_direct = false;
    NodeId start_node = INVALID_NODE;
    NodeId exit_node = INVALID_NODE;
    EdgeId target_entry_edge = INVALID_EDGE;
    std::vector<NodeId> nodes;
    std::vector<EdgeId> edges;
    std::uint32_t nodes_expanded = 0;
    std::uint8_t solver_code = SOLVER_DIJKSTRA_CSR;
};

class IAceleradorRuteo {
public:
    virtual ~IAceleradorRuteo() = default;

    virtual void dijkstraOneToMany(
        const GrafoVialCSR& g,
        const ProjectedStop& origin,
        const std::vector<ProjectedStop>& targets,
        std::uint8_t mode_mask,
        bool optimize_time,
        SearchContext& ctx,
        std::vector<double>& out_costs,
        std::vector<NodeId>& out_target_exit_node,
        std::vector<EdgeId>& out_target_entry_edge,
        TransportMode transport_mode = TransportMode::AUTO) const = 0;

    virtual bool shortestPathOneToOne(
        const GrafoVialCSR& g,
        const ProjectedStop& origin,
        const ProjectedStop& target,
        std::uint8_t mode_mask,
        bool optimize_time,
        PointToPointPath& out_path,
        TransportMode transport_mode = TransportMode::AUTO) const = 0;

    virtual void onGraphWeightsChanged(const GrafoVialCSR&) {}
};

class DijkstraCSRAccelerator final : public IAceleradorRuteo {
public:
    void dijkstraOneToMany(
        const GrafoVialCSR& g,
        const ProjectedStop& origin,
        const std::vector<ProjectedStop>& targets,
        std::uint8_t mode_mask,
        bool optimize_time,
        SearchContext& ctx,
        std::vector<double>& out_costs,
        std::vector<NodeId>& out_target_exit_node,
        std::vector<EdgeId>& out_target_entry_edge,
        TransportMode transport_mode = TransportMode::AUTO) const override;

    bool shortestPathOneToOne(
        const GrafoVialCSR& g,
        const ProjectedStop& origin,
        const ProjectedStop& target,
        std::uint8_t mode_mask,
        bool optimize_time,
        PointToPointPath& out_path,
        TransportMode transport_mode = TransportMode::AUTO) const override;

private:
    mutable SearchContext p2p_ctx_;
};

class RoutingEngine {
public:
    RoutingEngine();
    ~RoutingEngine();

    GrafoVialCSR& grafo() { return grafo_; }
    const GrafoVialCSR& grafo() const { return grafo_; }
    FlatRTree& rtree() { return rtree_; }
    const FlatRTree& rtree() const { return rtree_; }

    void fijarMascaraModo(std::uint8_t m) {
        mode_mask_ = m;
        transport_mode_ = transport_mode_from_mask(m, transport_mode_);
    }
    std::uint8_t mascaraModo() const { return mode_mask_; }
    void fijarModoTransporte(TransportMode mode) {
        transport_mode_ = mode;
        mode_mask_ = mode_mask_for_transport(mode);
    }
    TransportMode modoTransporte() const { return transport_mode_; }
    void fijarModoAlgoritmo(std::uint8_t mode) { routing_mode_ = mode; }
    std::uint8_t modoAlgoritmo() const { return routing_mode_; }

    bool cargarBinario(const std::string& ruta);
    bool cargarTxt(const std::string& ruta);
    CadastreReport analizarGeoJson(const std::string& ruta_o_json, const CadastreOptions& opts);
    CadastreReport incorporarGeoJson(const std::string& ruta_o_json, const std::string& layer_name, CadastreOptions opts);
    void quitarCapaCatastro(const std::string& layer_name);

    SnapResult mapMatch(double lat, double lon, double heading_deg, double max_meters, std::uint8_t mode_mask);

    RouteResult calcularRutaProyectada(const ProjectedStop& origin,
                                       const std::vector<ProjectedStop>& deliveries,
                                       std::uint8_t mode_mask,
                                       bool optimize_time);
    RouteResult calcularRutaProyectada(const ProjectedStop& origin,
                                       const std::vector<ProjectedStop>& deliveries,
                                       std::uint8_t mode_mask,
                                       bool optimize_time,
                                       TransportMode transport_mode);

    // Fase B (Comercial): rutas alternativas, maniobras TBT y ETAs por modo respetando oneway
    AlternativeRouteResult calcularRutasConAlternativa(const ProjectedStop& origin,
                                                       const ProjectedStop& target,
                                                       std::uint8_t mode_mask,
                                                       bool optimize_time);
    AlternativeRouteResult calcularRutasConAlternativa(const ProjectedStop& origin,
                                                       const ProjectedStop& target,
                                                       std::uint8_t mode_mask,
                                                       bool optimize_time,
                                                       TransportMode transport_mode);
    void calcularEtasModos(const ProjectedStop& origin,
                           const std::vector<ProjectedStop>& deliveries,
                           double out_etas_s[4],
                           double out_dists_m[4]);
    const std::vector<TurnManeuver>& ultimasManiobras(int route_index = 0) const {
        return route_index == 1 ? last_alt_maneuvers_ : last_primary_maneuvers_;
    }

    // Busqueda alfanumerica y catastral (Bloom O(1) + B+Tree)
    void ensureSearchIndexUpToDate();
    bool existeCodigoCatastralBloom(const std::string& cod_cat);
    std::vector<SearchItem> buscarPrefijo(const std::string& query,
                                          std::uint8_t kind_mask,
                                          std::size_t limit,
                                          bool has_ref = false,
                                          double ref_lat = 0.0,
                                          double ref_lon = 0.0);
    bool centroJiron(const std::string& jiron,
                     double& lat,
                     double& lon,
                     std::uint32_t& edge_count,
                     bool has_ref = false,
                     double ref_lat = 0.0,
                     double ref_lon = 0.0);
    SearchStats estadisticasBusqueda();

    // Exportadores GeoJSON para capas GPU MapLibre
    std::string exportarBloqueosGeoJson() const;
    std::string exportarCatastroGeoJson() const;
    std::string exportarMascaraCatastroGeoJson(double buffer_m = 18.0) const;
    std::string exportarMallaBboxGeoJson(double min_lat, double min_lon, double max_lat, double max_lon,
                                         std::uint32_t max_items, bool como_nodos) const;
    std::string exportarOnewayBboxGeoJson(double min_lat, double min_lon, double max_lat, double max_lon,
                                           std::uint32_t max_items = 1500) const;
    std::string exportarJironGeoJson(const std::string& nombre_jiron,
                                     bool has_ref = false,
                                     double ref_lat = 0.0,
                                     double ref_lon = 0.0,
                                     double enlace_max_m = 1200.0) const;
    std::string exportarAristaGeoJson(EdgeId edge_id) const;

    // Compatibilidad directa para la fachada EnrutadorUrbano (sin coordenadas)
    void calcularDijkstraLegacy(std::int32_t inicio_ext,
                                const std::vector<std::int32_t>& objetivos_ext,
                                std::uint8_t mode_mask,
                                std::unordered_map<int, double>& out_dist,
                                std::unordered_map<int, int>& out_padres);

private:
    std::uint32_t layerIdForName(const std::string& name);

    GrafoVialCSR grafo_;
    FlatRTree rtree_;
    SearchIndex search_index_;
    std::uint64_t search_version_ = ~0ULL;
    SearchContext ctx_;
    DijkstraCSRAccelerator dijkstra_accel_;
    std::uint8_t mode_mask_ = 0;
    TransportMode transport_mode_ = TransportMode::AUTO;
    std::uint8_t routing_mode_ = ROUTING_MODE_DEFAULT;
    std::unordered_map<std::string, std::uint32_t> layer_ids_;
    std::uint32_t next_layer_id_ = 10;
    std::vector<TurnManeuver> last_primary_maneuvers_;
    std::vector<TurnManeuver> last_alt_maneuvers_;
    std::vector<EdgeId> last_primary_edges_;
};

}  // namespace routing_core
