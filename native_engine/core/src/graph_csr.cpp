#include "routing_core/graph_csr.hpp"

#include <algorithm>
#include <cmath>
#include <numeric>

namespace routing_core {

// ---------------------------------------------------------------------------
// Texto
// ---------------------------------------------------------------------------
std::string normalizar_texto(std::string_view s) {
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        const unsigned char c = static_cast<unsigned char>(s[i]);
        if (c == 0xC3 && i + 1 < s.size()) {
            const unsigned char d = static_cast<unsigned char>(s[i + 1]);
            char r = 0;
            switch (d) {
                case 0xA1: case 0x81: r = 'a'; break;
                case 0xA9: case 0x89: r = 'e'; break;
                case 0xAD: case 0x8D: r = 'i'; break;
                case 0xB3: case 0x93: r = 'o'; break;
                case 0xBA: case 0x9A: case 0xBC: case 0x9C: r = 'u'; break;
                case 0xB1: case 0x91: r = 'n'; break;
                default: break;
            }
            if (r) {
                out.push_back(r);
                ++i;
                continue;
            }
        }
        if (c < 0x80) out.push_back(static_cast<char>(std::tolower(c)));
        else out.push_back(static_cast<char>(c));
    }
    return out;
}

NameId StringPool::intern(std::string_view s) {
    auto it = index_.find(std::string(s));
    if (it != index_.end()) return it->second;
    const NameId id = static_cast<NameId>(offsets_.size() - 1);
    arena_.insert(arena_.end(), s.begin(), s.end());
    offsets_.push_back(static_cast<std::uint32_t>(arena_.size()));
    index_.emplace(std::string(s), id);
    return id;
}

NameId StringPool::find(std::string_view s) const {
    auto it = index_.find(std::string(s));
    return it == index_.end() ? INVALID_NAME : it->second;
}

NameId StringPool::find_normalized(std::string_view s) const {
    if (norm_built_ != size()) {
        norm_index_.clear();
        for (NameId i = 0; i < size(); ++i) norm_index_.emplace(normalizar_texto(get(i)), i);
        norm_built_ = size();
    }
    auto it = norm_index_.find(normalizar_texto(s));
    return it == norm_index_.end() ? INVALID_NAME : it->second;
}

std::string_view StringPool::get(NameId id) const {
    if (id + 1 >= offsets_.size()) return {};
    return std::string_view(arena_.data() + offsets_[id], offsets_[id + 1] - offsets_[id]);
}

void StringPool::clear() {
    arena_.clear();
    offsets_.assign(1, 0);
    index_.clear();
    norm_index_.clear();
    norm_built_ = 0;
}

// ---------------------------------------------------------------------------
// Grafo
// ---------------------------------------------------------------------------
GrafoVialCSR::GrafoVialCSR() {
    head_out_.assign(1, 0);
    head_in_.assign(1, 0);
}

void GrafoVialCSR::limpiar() { *this = GrafoVialCSR(); }

static std::uint16_t flagsDir(std::uint8_t via, std::uint8_t clase, bool inversa) {
    std::uint16_t f = static_cast<std::uint16_t>((clase & 0xF) << EDGE_CLASE_SHIFT);
    if (via & VIA_PEATONAL) f |= EDGE_FLAG_SOLO_PEATONAL;
    if (inversa && (via & VIA_SENTIDO_UNICO)) f |= EDGE_FLAG_CONTRAMANO;
    return f;
}

std::int16_t GrafoVialCSR::dzDm(NodeId a, NodeId b) const {
    const int d = (static_cast<int>(elev_m_[b]) - static_cast<int>(elev_m_[a])) * 10;
    return static_cast<std::int16_t>(std::clamp(d, -32000, 32000));
}

bool GrafoVialCSR::cargarBase(BaseGraphData&& d) {
    const std::size_t n = d.lat_e6.size();
    const std::size_t m = d.edge_u.size();
    if (d.lon_e6.size() != n || d.elev_m.size() != n || d.edge_v.size() != m || d.edge_m.size() != m ||
        d.edge_t.size() != m || d.edge_clase.size() != m || d.edge_via.size() != m || d.edge_name.size() != m ||
        d.geom_head.size() != m + 1 || d.geom_lat.size() != d.geom_lon.size())
        return false;
    for (std::size_t e = 0; e < m; ++e)
        if (d.edge_u[e] >= n || d.edge_v[e] >= n || d.edge_name[e] >= std::max<std::size_t>(1, d.pool_names.size()))
            return false;
    for (std::size_t e = 0; e < m; ++e)
        if (d.geom_head[e + 1] < d.geom_head[e]) return false;
    if (d.geom_head[m] > d.geom_lat.size()) return false;

    limpiar();
    lat_e6_ = std::move(d.lat_e6);
    lon_e6_ = std::move(d.lon_e6);
    elev_m_ = std::move(d.elev_m);
    base_nodes_ = static_cast<std::uint32_t>(n);
    base_edges_ = static_cast<std::uint32_t>(m);
    base_u_ = std::move(d.edge_u);
    base_v_ = std::move(d.edge_v);
    base_m_ = std::move(d.edge_m);
    base_t_ = std::move(d.edge_t);
    base_clase_ = std::move(d.edge_clase);
    base_via_ = std::move(d.edge_via);
    base_name_ = std::move(d.edge_name);
    base_geom_head_ = std::move(d.geom_head);
    base_geom_lat_ = std::move(d.geom_lat);
    base_geom_lon_ = std::move(d.geom_lon);
    if (d.edge_cod_cat.size() == m) base_cod_cat_ = std::move(d.edge_cod_cat);
    else base_cod_cat_.clear();
    pool_.clear();
    if (d.pool_names.empty()) d.pool_names.push_back("Vía Local Puno");
    for (const auto& s : d.pool_names) pool_.intern(s);

    pois_ = std::move(d.pois);
    for (const auto& p : pois_)
        if (p.node < n && !p.nombre.empty()) node_names_.emplace(p.node, p.nombre);

    node_blocked_bits_.assign((n + 63) / 64 + 1, 0);
    delta_slot_.assign(n, INVALID_NODE);
    delta_in_slot_.assign(n, INVALID_NODE);
    asegurarBitsAristas(base_edges_ > 0 ? base_edges_ - 1 : 0);

    bool csr_ok = false;
    if (d.has_csr && d.head_out.size() == n + 1 && d.edges_out.size() == 2 * m && d.head_out[0] == 0 &&
        d.head_out[n] == 2 * m) {
        csr_ok = true;
        for (std::size_t i = 0; i < n && csr_ok; ++i)
            if (d.head_out[i + 1] < d.head_out[i]) csr_ok = false;
        for (std::size_t i = 0; i < d.edges_out.size() && csr_ok; ++i)
            if (d.edges_out[i].target >= n || d.edges_out[i].base_edge_id >= m ||
                d.edges_out[i].name_id >= pool_.size())
                csr_ok = false;
    }
    if (csr_ok) {
        head_out_ = std::move(d.head_out);
        edges_out_ = std::move(d.edges_out);
    } else {
        head_out_.assign(n + 1, 0);
        for (std::size_t e = 0; e < m; ++e) {
            ++head_out_[base_u_[e] + 1];
            ++head_out_[base_v_[e] + 1];
        }
        for (std::size_t i = 0; i < n; ++i) head_out_[i + 1] += head_out_[i];
        edges_out_.assign(2 * m, EdgeCSR{});
        std::vector<std::uint32_t> cur(head_out_.begin(), head_out_.end() - 1);
        for (std::size_t e = 0; e < m; ++e) {
            const NodeId u = base_u_[e], v = base_v_[e];
            const std::uint16_t fuv = flagsDir(base_via_[e], base_clase_[e], false);
            const std::uint16_t fvu = flagsDir(base_via_[e], base_clase_[e], true);
            edges_out_[cur[u]++] = EdgeCSR{v, static_cast<EdgeId>(e), base_m_[e], base_t_[e], base_name_[e], dzDm(u, v), fuv};
            edges_out_[cur[v]++] = EdgeCSR{u, static_cast<EdgeId>(e), base_m_[e], base_t_[e], base_name_[e], dzDm(v, u), fvu};
        }
    }
    construirIndicesBase();
    ++delta_version_;
    return true;
}

void GrafoVialCSR::construirIndicesBase() {
    const std::size_t n = base_nodes_;
    // CSR entrante (para Kosaraju SCC vehicular y consultas entrantes)
    head_in_.assign(n + 1, 0);
    for (const EdgeCSR& e : edges_out_) ++head_in_[e.target + 1];
    for (std::size_t i = 0; i < n; ++i) head_in_[i + 1] += head_in_[i];
    edges_in_ref_.assign(edges_out_.size(), 0);
    std::vector<std::uint32_t> cur(head_in_.begin(), head_in_.end() - 1);
    for (std::uint32_t i = 0; i < edges_out_.size(); ++i) edges_in_ref_[cur[edges_out_[i].target]++] = i;

    // indice invertido jiron -> aristas (conteo)
    const std::size_t k = pool_.size();
    jiron_head_.assign(k + 1, 0);
    for (std::size_t e = 0; e < base_edges_; ++e) ++jiron_head_[base_name_[e] + 1];
    for (std::size_t i = 0; i < k; ++i) jiron_head_[i + 1] += jiron_head_[i];
    jiron_edges_.assign(base_edges_, 0);
    std::vector<std::uint32_t> c2(jiron_head_.begin(), jiron_head_.end() - 1);
    for (std::uint32_t e = 0; e < base_edges_; ++e) jiron_edges_[c2[base_name_[e]]++] = e;

    calcularComponenteVehicularPrincipal();
}

void GrafoVialCSR::calcularComponenteVehicularPrincipal() {
    const std::size_t n = base_nodes_;
    main_scc_bits_.assign((n >> 6) + 2, 0ULL);
    main_scc_size_ = 0;
    if (n == 0) return;

    // Paso 1: DFS iterativo en grafo dirigido vehicular (head_out_ / edges_out_) para post-orden
    std::vector<std::uint8_t> vis(n, 0);
    std::vector<NodeId> order;
    order.reserve(n);
    std::vector<std::pair<NodeId, std::uint32_t>> stack;
    stack.reserve(std::min<std::size_t>(n, 4096));

    for (NodeId start = 0; start < n; ++start) {
        if (vis[start]) continue;
        vis[start] = 1;
        stack.emplace_back(start, head_out_[start]);
        while (!stack.empty()) {
            auto& top = stack.back();
            const NodeId u = top.first;
            const std::uint32_t end_i = head_out_[u + 1];
            bool pushed = false;
            while (top.second < end_i) {
                const EdgeCSR& ed = edges_out_[top.second++];
                if ((ed.flags & 3u) != 0) continue; // respeta contramano y solo peatonal
                const NodeId v = ed.target;
                if (v < n && !vis[v]) {
                    vis[v] = 1;
                    stack.emplace_back(v, head_out_[v]);
                    pushed = true;
                    break;
                }
            }
            if (!pushed) {
                order.push_back(u);
                stack.pop_back();
            }
        }
    }

    // Paso 2: DFS iterativo en grafo traspuesto (head_in_ / edges_in_ref_) en reversa de post-orden
    std::fill(vis.begin(), vis.end(), 0);
    std::vector<NodeId> best_scc;
    std::vector<NodeId> cur_scc;
    std::vector<NodeId> rstack;
    rstack.reserve(std::min<std::size_t>(n, 4096));

    for (std::size_t idx = order.size(); idx > 0; --idx) {
        const NodeId start = order[idx - 1];
        if (vis[start]) continue;
        vis[start] = 1;
        cur_scc.clear();
        rstack.push_back(start);
        while (!rstack.empty()) {
            const NodeId v = rstack.back();
            rstack.pop_back();
            cur_scc.push_back(v);
            const std::uint32_t b = head_in_[v], e = head_in_[v + 1];
            for (std::uint32_t i = b; i < e; ++i) {
                const EdgeCSR& ed = edges_out_[edges_in_ref_[i]];
                if ((ed.flags & 3u) != 0) continue;
                const NodeId u = (base_u_[ed.base_edge_id] == v) ? base_v_[ed.base_edge_id] : base_u_[ed.base_edge_id];
                if (u < n && !vis[u]) {
                    vis[u] = 1;
                    rstack.push_back(u);
                }
            }
        }
        if (cur_scc.size() > best_scc.size()) {
            best_scc.swap(cur_scc);
        }
    }

    main_scc_size_ = static_cast<std::uint32_t>(best_scc.size());
    for (NodeId node : best_scc) {
        main_scc_bits_[node >> 6] |= (1ULL << (node & 63));
    }
}

void GrafoVialCSR::asegurarBitsAristas(EdgeId e) {
    const std::size_t need = (static_cast<std::size_t>(e) >> 6) + 1;
    if (edge_blocked_bits_.size() < need) edge_blocked_bits_.resize(need, 0);
    if (edge_replaced_bits_.size() < need) edge_replaced_bits_.resize(need, 0);
}

NodeId GrafoVialCSR::nodoDeExterno(std::int32_t ext) const {
    if (ext >= 1 && static_cast<std::uint32_t>(ext) <= base_nodes_) return static_cast<NodeId>(ext - 1);
    auto it = ext_to_int_.find(ext);
    return it == ext_to_int_.end() ? INVALID_NODE : it->second;
}

std::int32_t GrafoVialCSR::externoDeNodo(NodeId n) const {
    if (n < base_nodes_) return static_cast<std::int32_t>(n) + 1;
    return delta_ext_ids_[n - base_nodes_];
}

bool GrafoVialCSR::coordNodo(NodeId n, double& lat, double& lon) const {
    if (n >= lat_e6_.size() || lat_e6_[n] == COORD_DESCONOCIDA) return false;
    lat = lat_e6_[n] / 1e6;
    lon = lon_e6_[n] / 1e6;
    return true;
}

std::string GrafoVialCSR::nombreNodo(NodeId n) const {
    auto it = node_names_.find(n);
    return it == node_names_.end() ? std::string() : it->second;
}

bool GrafoVialCSR::nodoVivo(NodeId n) const { return n < lat_e6_.size() && (dead_.empty() || !dead_[n]); }

NodeId GrafoVialCSR::agregarNodo(std::int32_t ext, bool tiene_coord, double lat, double lon, std::int16_t elev,
                                 std::string_view nombre, std::uint32_t layer) {
    if (ext <= 0) ext = asignarIdExterno();
    const NodeId existente = nodoDeExterno(ext);
    if (existente != INVALID_NODE) {
        if (tiene_coord && !tieneCoord(existente)) {
            lat_e6_[existente] = static_cast<std::int32_t>(std::lround(lat * 1e6));
            lon_e6_[existente] = static_cast<std::int32_t>(std::lround(lon * 1e6));
        }
        if (!nombre.empty()) node_names_[existente] = std::string(nombre);
        return existente;
    }
    const NodeId id = numNodes();
    if (tiene_coord) {
        lat_e6_.push_back(static_cast<std::int32_t>(std::lround(lat * 1e6)));
        lon_e6_.push_back(static_cast<std::int32_t>(std::lround(lon * 1e6)));
    } else {
        lat_e6_.push_back(COORD_DESCONOCIDA);
        lon_e6_.push_back(COORD_DESCONOCIDA);
    }
    elev_m_.push_back(elev);
    delta_ext_ids_.push_back(ext);
    ext_to_int_[ext] = id;
    delta_slot_.push_back(INVALID_NODE);
    delta_in_slot_.push_back(INVALID_NODE);
    if (dead_.size()) dead_.push_back(false);
    if (node_blocked_bits_.size() < (id >> 6) + 2) node_blocked_bits_.resize((id >> 6) + 2, 0);
    if (!nombre.empty()) node_names_[id] = std::string(nombre);
    if (layer != 0 || layers_.count(0) == 0) layers_[layer].created_nodes.push_back(id);
    else layers_[0].created_nodes.push_back(id);
    ++delta_version_;
    return id;
}

void GrafoVialCSR::insertarAdyDelta(std::size_t di) {
    const DeltaEdge& d = delta_edges_[di];
    const EdgeId id = base_edges_ + static_cast<EdgeId>(di);
    auto push_out = [&](NodeId a, NodeId b, std::uint16_t f, std::int16_t dz) {
        std::uint32_t& s = delta_slot_[a];
        if (s == INVALID_NODE) {
            s = static_cast<std::uint32_t>(delta_adj_.size());
            delta_adj_.emplace_back();
        }
        delta_adj_[s].push_back(EdgeCSR{b, id, d.distance_m, d.travel_time_s, d.name, dz, f});
    };
    auto push_in = [&](NodeId dest, NodeId src, std::uint16_t f, std::int16_t dz) {
        std::uint32_t& s = delta_in_slot_[dest];
        if (s == INVALID_NODE) {
            s = static_cast<std::uint32_t>(delta_in_adj_.size());
            delta_in_adj_.emplace_back();
        }
        delta_in_adj_[s].push_back(EdgeCSR{src, id, d.distance_m, d.travel_time_s, d.name, dz, f});
    };
    push_out(d.u, d.v, d.flags_uv, d.dz_dm);
    push_out(d.v, d.u, d.flags_vu, static_cast<std::int16_t>(-d.dz_dm));
    push_in(d.v, d.u, d.flags_uv, d.dz_dm);
    push_in(d.u, d.v, d.flags_vu, static_cast<std::int16_t>(-d.dz_dm));
}

void GrafoVialCSR::borrarAdyDelta(std::size_t di) {
    const DeltaEdge& d = delta_edges_[di];
    const EdgeId id = base_edges_ + static_cast<EdgeId>(di);
    for (NodeId n : {d.u, d.v}) {
        const std::uint32_t s = delta_slot_[n];
        if (s != INVALID_NODE) {
            std::erase_if(delta_adj_[s], [id](const EdgeCSR& e) { return e.base_edge_id == id; });
        }
        const std::uint32_t si = delta_in_slot_[n];
        if (si != INVALID_NODE) {
            std::erase_if(delta_in_adj_[si], [id](const EdgeCSR& e) { return e.base_edge_id == id; });
        }
    }
}

void GrafoVialCSR::matarDelta(std::size_t di) {
    if (!delta_edges_[di].alive) return;
    delta_edges_[di].alive = false;
    borrarAdyDelta(di);
    ++delta_version_;
}

void GrafoVialCSR::revivirDelta(std::size_t di) {
    if (delta_edges_[di].alive) return;
    delta_edges_[di].alive = true;
    insertarAdyDelta(di);
    ++delta_version_;
}

void GrafoVialCSR::marcarReemplazada(EdgeId e, bool v) {
    if (e < base_edges_) {
        asegurarBitsAristas(e);
        if (v) edge_replaced_bits_[e >> 6] |= (1ull << (e & 63));
        else edge_replaced_bits_[e >> 6] &= ~(1ull << (e & 63));
        ++delta_version_;
    } else {
        const std::size_t di = e - base_edges_;
        if (v) matarDelta(di);
        else revivirDelta(di);
    }
}

EdgeId GrafoVialCSR::agregarArista(NodeId u, NodeId v, float metros, float tiempo_s, NameId nombre,
                                   std::uint16_t flags_uv, std::uint16_t flags_vu, std::uint32_t layer,
                                   std::vector<std::int32_t> glat, std::vector<std::int32_t> glon,
                                   std::string cod_cat) {
    DeltaEdge d;
    d.u = u;
    d.v = v;
    d.distance_m = metros;
    d.travel_time_s = tiempo_s;
    d.name = nombre;
    d.flags_uv = flags_uv;
    d.flags_vu = flags_vu;
    d.dz_dm = dzDm(u, v);
    d.layer = layer;
    d.glat = std::move(glat);
    d.glon = std::move(glon);
    d.cod_cat = std::move(cod_cat);
    const std::size_t di = delta_edges_.size();
    delta_edges_.push_back(std::move(d));
    const EdgeId id = base_edges_ + static_cast<EdgeId>(di);
    asegurarBitsAristas(id);
    insertarAdyDelta(di);
    delta_jiron_[nombre].push_back(id);
    ++delta_version_;
    return id;
}

std::string_view GrafoVialCSR::edgeCodCat(EdgeId e) const {
    if (e < base_edges_) {
        if (e < base_cod_cat_.size()) return base_cod_cat_[e];
        return {};
    }
    const std::size_t di = e - base_edges_;
    if (di < delta_edges_.size()) return delta_edges_[di].cod_cat;
    return {};
}

bool GrafoVialCSR::edgeUsable(EdgeId e) const {
    if (e < base_edges_) return !((edge_replaced_bits_[e >> 6] >> (e & 63)) & 1ull);
    const std::size_t di = e - base_edges_;
    return di < delta_edges_.size() && delta_edges_[di].alive;
}

void GrafoVialCSR::bloquearArista(EdgeId e, bool estado) {
    asegurarBitsAristas(e);
    if (estado) edge_blocked_bits_[e >> 6] |= (1ull << (e & 63));
    else edge_blocked_bits_[e >> 6] &= ~(1ull << (e & 63));
}

void GrafoVialCSR::bloquearNodo(NodeId n, bool estado) {
    if (n >= numNodes()) return;
    if (estado) node_blocked_bits_[n >> 6] |= (1ull << (n & 63));
    else node_blocked_bits_[n >> 6] &= ~(1ull << (n & 63));
}

std::size_t GrafoVialCSR::bloquearAristasEntre(NodeId a, NodeId b, bool estado) {
    std::vector<EdgeId> ids;
    if (a >= numNodes() || b >= numNodes()) return 0;
    forEachOutgoing(a, [&](const EdgeCSR& e) {
        if (e.target == b) ids.push_back(e.base_edge_id);
    });
    for (EdgeId e : ids) bloquearArista(e, estado);
    return ids.size();
}

void GrafoVialCSR::eliminarAristasEntre(NodeId a, NodeId b) {
    if (a >= numNodes() || b >= numNodes()) return;
    std::vector<EdgeId> ids;
    forEachOutgoing(a, [&](const EdgeCSR& e) {
        if (e.target == b) ids.push_back(e.base_edge_id);
    });
    for (EdgeId e : ids) marcarReemplazada(e, true);
}

std::size_t GrafoVialCSR::bloquearJiron(NameId nombre, bool estado) {
    if (nombre == INVALID_NAME) return 0;
    std::size_t c = 0;
    if (nombre + 1 < jiron_head_.size()) {
        for (std::uint32_t i = jiron_head_[nombre]; i < jiron_head_[nombre + 1]; ++i) {
            bloquearArista(jiron_edges_[i], estado);
            ++c;
        }
    }
    auto it = delta_jiron_.find(nombre);
    if (it != delta_jiron_.end()) {
        for (EdgeId e : it->second)
            if (edgeUsable(e)) {
                bloquearArista(e, estado);
                ++c;
            }
    }
    return c;
}

std::vector<EdgeId> GrafoVialCSR::aristasDeJiron(NameId nombre) const {
    std::vector<EdgeId> out;
    if (nombre == INVALID_NAME) return out;
    if (nombre + 1 < jiron_head_.size()) {
        const std::uint32_t b = jiron_head_[nombre];
        const std::uint32_t e = jiron_head_[nombre + 1];
        out.reserve(e - b);
        for (std::uint32_t i = b; i < e; ++i) {
            const EdgeId eid = jiron_edges_[i];
            if (edgeUsable(eid)) out.push_back(eid);
        }
    }
    auto it = delta_jiron_.find(nombre);
    if (it != delta_jiron_.end()) {
        for (EdgeId eid : it->second) {
            if (edgeUsable(eid)) out.push_back(eid);
        }
    }
    return out;
}

EdgeInfo GrafoVialCSR::edgeInfo(EdgeId e) const {
    EdgeInfo i;
    if (e < base_edges_) {
        i.u = base_u_[e];
        i.v = base_v_[e];
        i.distance_m = base_m_[e];
        i.travel_time_s = base_t_[e];
        i.name = base_name_[e];
        i.flags_uv = flagsDir(base_via_[e], base_clase_[e], false);
        i.flags_vu = flagsDir(base_via_[e], base_clase_[e], true);
        i.dz_dm = dzDm(i.u, i.v);
        i.is_base = true;
    } else {
        const DeltaEdge& d = delta_edges_[e - base_edges_];
        i.u = d.u;
        i.v = d.v;
        i.distance_m = d.distance_m;
        i.travel_time_s = d.travel_time_s;
        i.name = d.name;
        i.flags_uv = d.flags_uv;
        i.flags_vu = d.flags_vu;
        i.dz_dm = d.dz_dm;
        i.layer = d.layer;
        i.is_base = false;
    }
    return i;
}

void GrafoVialCSR::edgeGeometry(EdgeId e, std::vector<double>& lat, std::vector<double>& lon) const {
    lat.clear();
    lon.clear();
    if (e < base_edges_) {
        const std::uint32_t a = base_geom_head_[e], b = base_geom_head_[e + 1];
        if (b - a >= 2) {
            for (std::uint32_t i = a; i < b; ++i) {
                lat.push_back(base_geom_lat_[i] / 1e6);
                lon.push_back(base_geom_lon_[i] / 1e6);
            }
            return;
        }
        double la, lo;
        if (coordNodo(base_u_[e], la, lo)) { lat.push_back(la); lon.push_back(lo); }
        if (coordNodo(base_v_[e], la, lo)) { lat.push_back(la); lon.push_back(lo); }
        if (lat.size() < 2) { lat.clear(); lon.clear(); }
        return;
    }
    const DeltaEdge& d = delta_edges_[e - base_edges_];
    if (d.glat.size() >= 2) {
        for (std::size_t i = 0; i < d.glat.size(); ++i) {
            lat.push_back(d.glat[i] / 1e6);
            lon.push_back(d.glon[i] / 1e6);
        }
        return;
    }
    double la, lo;
    if (coordNodo(d.u, la, lo)) { lat.push_back(la); lon.push_back(lo); }
    if (coordNodo(d.v, la, lo)) { lat.push_back(la); lon.push_back(lo); }
    if (lat.size() < 2) { lat.clear(); lon.clear(); }
}

SplitResult GrafoVialCSR::dividirArista(EdgeId e, double t, std::int32_t ext_nuevo, std::uint32_t layer) {
    SplitResult r;
    if (e >= totalEdgeIds() || !edgeUsable(e)) return r;
    t = std::clamp(t, 1e-6, 1.0 - 1e-6);
    const EdgeInfo info = edgeInfo(e);
    std::vector<double> la, lo;
    edgeGeometry(e, la, lo);
    if (la.size() < 2) return r;

    // punto de corte por longitud geometrica
    const ProyectorLocal pr(la[0], lo[0]);
    std::vector<double> acc(la.size(), 0.0);
    for (std::size_t i = 1; i < la.size(); ++i) {
        double x0, y0, x1, y1;
        pr.a_xy(la[i - 1], lo[i - 1], x0, y0);
        pr.a_xy(la[i], lo[i], x1, y1);
        acc[i] = acc[i - 1] + std::hypot(x1 - x0, y1 - y0);
    }
    const double total = acc.back();
    if (total <= 1e-9) return r;
    const double target = t * total;
    std::size_t seg = 1;
    while (seg + 1 < la.size() && acc[seg] < target) ++seg;
    const double segLen = acc[seg] - acc[seg - 1];
    const double u = segLen > 1e-12 ? (target - acc[seg - 1]) / segLen : 0.0;
    const double cutLat = la[seg - 1] + (la[seg] - la[seg - 1]) * u;
    const double cutLon = lo[seg - 1] + (lo[seg] - lo[seg - 1]) * u;

    auto e6 = [](double v) { return static_cast<std::int32_t>(std::lround(v * 1e6)); };
    std::vector<std::int32_t> g1lat, g1lon, g2lat, g2lon;
    for (std::size_t i = 0; i < seg; ++i) { g1lat.push_back(e6(la[i])); g1lon.push_back(e6(lo[i])); }
    g1lat.push_back(e6(cutLat)); g1lon.push_back(e6(cutLon));
    g2lat.push_back(e6(cutLat)); g2lon.push_back(e6(cutLon));
    for (std::size_t i = seg; i < la.size(); ++i) { g2lat.push_back(e6(la[i])); g2lon.push_back(e6(lo[i])); }

    // nodo nuevo con elevacion interpolada
    const int elev = static_cast<int>(std::lround(elev_m_[info.u] + (elev_m_[info.v] - elev_m_[info.u]) * t));
    const NodeId p = agregarNodo(ext_nuevo, true, cutLat, cutLon, static_cast<std::int16_t>(elev), {}, layer);
    const float m1 = static_cast<float>(info.distance_m * t), m2 = info.distance_m - m1;
    const float t1 = static_cast<float>(info.travel_time_s * t), t2 = info.travel_time_s - t1;
    const bool bloqueada = isEdgeBlocked(e);
    r.node = p;
    r.e1 = agregarArista(info.u, p, m1, t1, info.name, info.flags_uv, info.flags_vu, layer, std::move(g1lat), std::move(g1lon));
    r.e2 = agregarArista(p, info.v, m2, t2, info.name, info.flags_uv, info.flags_vu, layer, std::move(g2lat), std::move(g2lon));
    if (bloqueada) {
        bloquearArista(r.e1, true);
        bloquearArista(r.e2, true);
    }
    marcarReemplazada(e, true);
    layers_[layer].replaced.push_back(e);
    return r;
}

std::vector<EdgeId> GrafoVialCSR::aristasDeCapa(std::uint32_t layer) const {
    std::vector<EdgeId> out;
    for (std::size_t i = 0; i < delta_edges_.size(); ++i)
        if (delta_edges_[i].alive && delta_edges_[i].layer == layer) out.push_back(base_edges_ + static_cast<EdgeId>(i));
    return out;
}

void GrafoVialCSR::quitarCapa(std::uint32_t layer) {
    for (std::size_t i = 0; i < delta_edges_.size(); ++i)
        if (delta_edges_[i].layer == layer) {
            matarDelta(i);
            bloquearArista(base_edges_ + static_cast<EdgeId>(i), false);
        }
    auto it = layers_.find(layer);
    if (it == layers_.end()) return;
    Ledger led = std::move(it->second);
    layers_.erase(it);
    for (auto r = led.replaced.rbegin(); r != led.replaced.rend(); ++r) {
        const EdgeId e = *r;
        if (e >= base_edges_) {
            // restaurar solo si su capa propietaria sigue viva
            const std::uint32_t own = delta_edges_[e - base_edges_].layer;
            if (own != layer && own != 0 && layers_.count(own) == 0) continue;
        }
        marcarReemplazada(e, false);
    }
    if (dead_.empty()) dead_.assign(numNodes(), false);
    for (NodeId n : led.created_nodes) {
        if (n < base_nodes_ || dead_[n]) continue;
        dead_[n] = true;
        ++dead_nodes_count_;
        ext_to_int_.erase(delta_ext_ids_[n - base_nodes_]);
        node_names_.erase(n);
    }
    ++delta_version_;
}

}  // namespace routing_core
