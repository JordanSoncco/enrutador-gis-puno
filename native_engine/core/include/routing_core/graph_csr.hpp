#pragma once
// GrafoVialCSR: grafo dirigido cache-friendly (CSR contiguo) + DeltaOverlay dinamico.
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

#include "routing_core/types.hpp"

namespace routing_core {

// Texto sin tildes y en minusculas (para comparar jirones).
std::string normalizar_texto(std::string_view s);

// Pool de cadenas deduplicadas.
class StringPool {
public:
    NameId intern(std::string_view s);
    NameId find(std::string_view s) const;            // INVALID_NAME si no existe
    NameId find_normalized(std::string_view s) const; // ignora tildes/mayusculas
    std::string_view get(NameId id) const;
    std::size_t size() const { return offsets_.size() - 1; }
    void clear();

private:
    std::vector<char> arena_;
    std::vector<std::uint32_t> offsets_{0};
    std::unordered_map<std::string, NameId> index_;
    mutable std::unordered_map<std::string, NameId> norm_index_;
    mutable std::size_t norm_built_ = 0;
};

struct PoiBase {
    NodeId node = INVALID_NODE;
    std::uint8_t tipo = 0;
    std::string nombre;
    double lat = 0, lon = 0;
};

// Datos crudos de la red base (los llenan los lectores PRV1/PRV2).
struct BaseGraphData {
    std::vector<std::int32_t> lat_e6, lon_e6;
    std::vector<std::int16_t> elev_m;
    std::vector<std::uint32_t> edge_u, edge_v;      // 0-based
    std::vector<float> edge_m, edge_t;
    std::vector<std::uint8_t> edge_clase, edge_via; // via: bit0 sentido unico, bit1 peatonal
    std::vector<NameId> edge_name;                  // indice en pool_names
    std::vector<std::string> edge_cod_cat;          // codigo catastral por arista (opcional)
    std::vector<std::uint32_t> geom_head;           // m+1
    std::vector<std::int32_t> geom_lat, geom_lon;
    std::vector<std::string> pool_names;            // NameId = indice
    std::vector<PoiBase> pois;
    bool has_csr = false;                           // CSR precalculado (PRV2)
    std::vector<std::uint32_t> head_out;
    std::vector<EdgeCSR> edges_out;
};

struct EdgeInfo {
    NodeId u = INVALID_NODE, v = INVALID_NODE;
    float distance_m = 0, travel_time_s = 0;
    NameId name = 0;
    std::uint16_t flags_uv = 0, flags_vu = 0;
    std::int16_t dz_dm = 0;
    std::uint32_t layer = 0;
    bool is_base = true;
};

struct SplitResult {
    NodeId node = INVALID_NODE;
    EdgeId e1 = INVALID_EDGE, e2 = INVALID_EDGE;
};

class GrafoVialCSR {
public:
    GrafoVialCSR();

    // ---- carga de la red base ----
    bool cargarBase(BaseGraphData&& d);
    void limpiar();

    // ---- tamanos ----
    std::uint32_t numNodes() const { return static_cast<std::uint32_t>(lat_e6_.size()); }
    std::uint32_t baseNodeCount() const { return base_nodes_; }
    std::uint32_t baseEdgeCount() const { return base_edges_; }
    std::uint32_t totalEdgeIds() const { return base_edges_ + static_cast<std::uint32_t>(delta_edges_.size()); }
    std::size_t activeNodeCount() const { return lat_e6_.size() - dead_nodes_count_; }
    std::uint64_t deltaVersion() const { return delta_version_; }

    // ---- identificadores ----
    NodeId nodoDeExterno(std::int32_t ext) const;
    std::int32_t externoDeNodo(NodeId n) const;
    std::int32_t asignarIdExterno() { return next_auto_ext_++; }

    // ---- nodos ----
    bool tieneCoord(NodeId n) const { return lat_e6_[n] != COORD_DESCONOCIDA; }
    bool coordNodo(NodeId n, double& lat, double& lon) const;
    std::int16_t elevNodo(NodeId n) const { return elev_m_[n]; }
    std::string nombreNodo(NodeId n) const;
    bool nodoVivo(NodeId n) const;
    NodeId agregarNodo(std::int32_t ext, bool tiene_coord, double lat, double lon, std::int16_t elev,
                       std::string_view nombre, std::uint32_t layer);

    // ---- aristas ----
    EdgeId agregarArista(NodeId u, NodeId v, float metros, float tiempo_s, NameId nombre, std::uint16_t flags_uv,
                         std::uint16_t flags_vu, std::uint32_t layer, std::vector<std::int32_t> glat = {},
                         std::vector<std::int32_t> glon = {}, std::string cod_cat = {});
    std::string_view edgeCodCat(EdgeId e) const;
    void eliminarAristasEntre(NodeId a, NodeId b);
    std::size_t bloquearAristasEntre(NodeId a, NodeId b, bool estado);
    std::size_t bloquearJiron(NameId nombre, bool estado);
    std::vector<EdgeId> aristasDeJiron(NameId nombre) const;
    void bloquearNodo(NodeId n, bool estado);
    bool isNodeBlocked(NodeId n) const { return (node_blocked_bits_[n >> 6] >> (n & 63)) & 1ull; }
    bool isEdgeBlocked(EdgeId e) const { return (edge_blocked_bits_[e >> 6] >> (e & 63)) & 1ull; }
    void bloquearArista(EdgeId e, bool estado);
    bool edgeUsable(EdgeId e) const;
    bool hasMainVehicularScc() const { return main_scc_size_ >= 32; }
    std::uint32_t mainVehicularSccSize() const { return main_scc_size_; }
    bool isNodeInMainScc(NodeId n) const {
        if (n >= base_nodes_) return true; // nodos delta/catastro siempre habilitados
        return (main_scc_bits_[n >> 6] >> (n & 63)) & 1ull;
    }
    bool isEdgeInMainScc(EdgeId e) const {
        if (e >= base_edges_) return true; // aristas delta/catastro siempre habilitadas
        return isNodeInMainScc(base_u_[e]) && isNodeInMainScc(base_v_[e]);
    }
    EdgeInfo edgeInfo(EdgeId e) const;
    // Geometria orientada u->v (grados). Vacio si faltan coordenadas.
    void edgeGeometry(EdgeId e, std::vector<double>& lat, std::vector<double>& lon) const;

    // ---- edicion dinamica ----
    SplitResult dividirArista(EdgeId e, double t, std::int32_t ext_nuevo, std::uint32_t layer);
    void quitarCapa(std::uint32_t layer);
    bool capaExiste(std::uint32_t layer) const { return layers_.count(layer) != 0; }
    std::vector<EdgeId> aristasDeCapa(std::uint32_t layer) const;

    // ---- nombres ----
    StringPool& pool() { return pool_; }
    const StringPool& pool() const { return pool_; }
    const std::vector<PoiBase>& pois() const { return pois_; }

    // ---- recorrido de aristas salientes (CSR base + delta) ----
    template <class Fn>
    void forEachOutgoing(NodeId u, Fn&& fn) const {
        if (u < base_nodes_) {
            const std::uint32_t b = head_out_[u], e = head_out_[u + 1];
            for (std::uint32_t i = b; i < e; ++i) {
                const EdgeCSR& ed = edges_out_[i];
                if ((edge_replaced_bits_[ed.base_edge_id >> 6] >> (ed.base_edge_id & 63)) & 1ull) continue;
                fn(ed);
            }
        }
        const std::uint32_t s = delta_slot_[u];
        if (s != INVALID_NODE) {
            for (const EdgeCSR& ed : delta_adj_[s]) fn(ed);
        }
    }

    // ---- recorrido de aristas entrantes u -> v (CSR entrante + delta) ----
    template <class Fn>
    void forEachIncoming(NodeId v, Fn&& fn) const {
        if (v < base_nodes_) {
            const std::uint32_t b = head_in_[v], e = head_in_[v + 1];
            for (std::uint32_t i = b; i < e; ++i) {
                const EdgeCSR& ed = edges_out_[edges_in_ref_[i]];
                if ((edge_replaced_bits_[ed.base_edge_id >> 6] >> (ed.base_edge_id & 63)) & 1ull) continue;
                const NodeId u =
                    (base_u_[ed.base_edge_id] == v) ? base_v_[ed.base_edge_id] : base_u_[ed.base_edge_id];
                fn(u, ed);
            }
        }
        const std::uint32_t s = delta_in_slot_[v];
        if (s != INVALID_NODE) {
            for (const EdgeCSR& ed : delta_in_adj_[s]) fn(ed.target, ed);
        }
    }

    // ---- recorrido de aristas utilizables (indices espaciales) ----
    template <class Fn>
    void forEachUsableEdge(Fn&& fn) const {
        for (EdgeId e = 0; e < base_edges_; ++e)
            if (edgeUsable(e)) fn(e);
        for (std::size_t i = 0; i < delta_edges_.size(); ++i)
            if (delta_edges_[i].alive) fn(base_edges_ + static_cast<EdgeId>(i));
    }

    // acceso a CSR (pruebas / verificacion)
    const std::vector<std::uint32_t>& headOut() const { return head_out_; }
    const std::vector<EdgeCSR>& edgesOut() const { return edges_out_; }
    const std::vector<std::uint32_t>& headIn() const { return head_in_; }

private:
    struct DeltaEdge {
        NodeId u = 0, v = 0;
        float distance_m = 0, travel_time_s = 0;
        NameId name = 0;
        std::uint16_t flags_uv = 0, flags_vu = 0;
        std::int16_t dz_dm = 0;
        std::uint32_t layer = 0;
        bool alive = true;
        std::vector<std::int32_t> glat, glon;
        std::string cod_cat;
    };
    struct Ledger {
        std::vector<EdgeId> replaced;       // aristas reemplazadas por divisiones de esta capa
        std::vector<NodeId> created_nodes;
    };

    void construirIndicesBase();
    void calcularComponenteVehicularPrincipal();
    void asegurarBitsAristas(EdgeId e);
    void insertarAdyDelta(std::size_t di);
    void borrarAdyDelta(std::size_t di);
    void matarDelta(std::size_t di);
    void revivirDelta(std::size_t di);
    void marcarReemplazada(EdgeId e, bool v);
    std::int16_t dzDm(NodeId a, NodeId b) const;

    // nodos
    std::vector<std::int32_t> lat_e6_, lon_e6_;
    std::vector<std::int16_t> elev_m_;
    std::uint32_t base_nodes_ = 0;
    std::vector<std::int32_t> delta_ext_ids_;                  // ext de nodos delta (indice n - base_nodes_)
    std::unordered_map<std::int32_t, NodeId> ext_to_int_;      // solo nodos delta
    std::unordered_map<NodeId, std::string> node_names_;
    std::vector<PoiBase> pois_;
    std::size_t dead_nodes_count_ = 0;
    std::vector<bool> dead_;                                   // por nodo (solo si hay muertos)
    std::int32_t next_auto_ext_ = ID_EXTERNO_AUTO_BASE;

    // aristas base (no dirigidas)
    std::uint32_t base_edges_ = 0;
    std::vector<std::uint32_t> base_u_, base_v_;
    std::vector<float> base_m_, base_t_;
    std::vector<std::uint8_t> base_clase_, base_via_;
    std::vector<NameId> base_name_;
    std::vector<std::string> base_cod_cat_;
    std::vector<std::uint32_t> base_geom_head_;
    std::vector<std::int32_t> base_geom_lat_, base_geom_lon_;

    // CSR
    std::vector<std::uint32_t> head_out_, head_in_;
    std::vector<EdgeCSR> edges_out_;
    std::vector<std::uint32_t> edges_in_ref_;

    // indice invertido de jirones (base) + delta
    std::vector<std::uint32_t> jiron_head_;
    std::vector<EdgeId> jiron_edges_;
    std::unordered_map<NameId, std::vector<EdgeId>> delta_jiron_;
    StringPool pool_;

    // estado dinamico
    std::vector<std::uint64_t> edge_blocked_bits_, edge_replaced_bits_, node_blocked_bits_;
    std::vector<std::uint64_t> main_scc_bits_;
    std::uint32_t main_scc_size_ = 0;

    // delta
    std::vector<DeltaEdge> delta_edges_;
    std::vector<std::uint32_t> delta_slot_;                    // por nodo -> indice en delta_adj_
    std::vector<std::vector<EdgeCSR>> delta_adj_;
    std::vector<std::uint32_t> delta_in_slot_;                 // por nodo -> indice en delta_in_adj_
    std::vector<std::vector<EdgeCSR>> delta_in_adj_;
    std::unordered_map<std::uint32_t, Ledger> layers_;
    std::uint64_t delta_version_ = 0;
};

}  // namespace routing_core
