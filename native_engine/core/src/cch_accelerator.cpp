#include "routing_core/cch_accelerator.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <limits>
#include <numeric>

namespace routing_core {

namespace {

bool stopUsableCch(const GrafoVialCSR& g, const ProjectedStop& st, std::uint8_t mode_mask) {
    if (st.node_ext > 0) {
        const NodeId nid = g.nodoDeExterno(st.node_ext);
        return nid != INVALID_NODE && g.nodoVivo(nid) && !g.isNodeBlocked(nid);
    }
    if (st.edge_id == INVALID_EDGE || !g.edgeUsable(st.edge_id) || g.isEdgeBlocked(st.edge_id)) return false;
    const EdgeInfo info = g.edgeInfo(st.edge_id);
    if (g.isNodeBlocked(info.u) || g.isNodeBlocked(info.v)) return false;
    return ((info.flags_uv & mode_mask) == 0) || ((info.flags_vu & mode_mask) == 0);
}

void minDegreeOrderSub(const std::vector<NodeId>& sub,
                       const std::vector<std::vector<NodeId>>& adj,
                       std::vector<std::uint8_t>& mark,
                       std::vector<NodeId>& out_order,
                       std::size_t out_offset) {
    const std::size_t n = sub.size();
    for (NodeId u : sub) mark[u] = 1;
    std::vector<std::pair<std::uint32_t, NodeId>> items;
    items.reserve(n);
    for (NodeId u : sub) {
        std::uint32_t deg = 0;
        for (NodeId v : adj[u]) {
            if (mark[v] == 1) ++deg;
        }
        items.emplace_back(deg, u);
    }
    std::sort(items.begin(), items.end());
    for (std::size_t i = 0; i < n; ++i) {
        out_order[out_offset + i] = items[i].second;
        mark[items[i].second] = 0;
    }
}

void nestedDissectionRec(const GrafoVialCSR& g,
                         const std::vector<std::vector<NodeId>>& adj,
                         std::vector<NodeId>& sub,
                         std::vector<std::uint8_t>& mark,
                         std::vector<std::int64_t>& coord_cache,
                         std::vector<std::uint32_t>& cut_deg,
                         std::vector<NodeId>& out_order,
                         std::size_t out_offset) {
    const std::size_t n = sub.size();
    if (n == 0) return;
    if (n <= 48) {
        minDegreeOrderSub(sub, adj, mark, out_order, out_offset);
        return;
    }

    // Verificar coordenadas en el subconjunto
    bool has_coords = true;
    for (NodeId u : sub) {
        if (!g.tieneCoord(u)) {
            has_coords = false;
            break;
        }
    }
    if (!has_coords) {
        minDegreeOrderSub(sub, adj, mark, out_order, out_offset);
        return;
    }

    // Probar 4 ejes inerciales para hallar el separador de vertice minimo (approx)
    static constexpr int AX[4] = {1, 0, 1, 1};
    static constexpr int AY[4] = {0, 1, 1, -1};

    std::size_t best_sep_sz = n + 1;
    std::vector<NodeId> best_L;
    std::vector<NodeId> best_R;
    std::vector<NodeId> best_S;

    std::vector<std::pair<std::int64_t, NodeId>> proj(n);
    std::vector<std::pair<NodeId, NodeId>> cut_edges;
    std::vector<NodeId> active_cut_nodes;

    for (int axis = 0; axis < 4; ++axis) {
        const std::int64_t ax = AX[axis];
        const std::int64_t ay = AY[axis];
        for (std::size_t i = 0; i < n; ++i) {
            const NodeId u = sub[i];
            double la = 0.0, lo = 0.0;
            g.coordNodo(u, la, lo);
            const std::int64_t px = static_cast<std::int64_t>(la * 1e6);
            const std::int64_t py = static_cast<std::int64_t>(lo * 1e6);
            const std::int64_t val = ax * px + ay * py;
            coord_cache[u] = val;
            proj[i] = {val, u};
        }
        const std::size_t mid = n / 2;
        std::nth_element(proj.begin(), proj.begin() + mid, proj.end());

        // mark: 1 = L, 2 = R
        for (std::size_t i = 0; i < mid; ++i) mark[proj[i].second] = 1;
        for (std::size_t i = mid; i < n; ++i) mark[proj[i].second] = 2;

        cut_edges.clear();
        active_cut_nodes.clear();
        for (std::size_t i = 0; i < mid; ++i) {
            const NodeId u = proj[i].second;
            for (NodeId v : adj[u]) {
                if (mark[v] == 2) {
                    cut_edges.emplace_back(u, v);
                    if (cut_deg[u] == 0) active_cut_nodes.push_back(u);
                    if (cut_deg[v] == 0) active_cut_nodes.push_back(v);
                    ++cut_deg[u];
                    ++cut_deg[v];
                }
            }
        }

        // Construir separador minimo aproximado eligiendo el extremo de mayor grado de corte
        for (const auto& [u, v] : cut_edges) {
            if (mark[u] == 3 || mark[v] == 3) continue;
            if (cut_deg[u] > cut_deg[v]) mark[u] = 3;
            else if (cut_deg[v] > cut_deg[u]) mark[v] = 3;
            else mark[u] = 3;
        }

        std::vector<NodeId> L, R, S;
        L.reserve(mid);
        R.reserve(n - mid);
        for (std::size_t i = 0; i < n; ++i) {
            const NodeId u = proj[i].second;
            if (mark[u] == 3) S.push_back(u);
            else if (mark[u] == 1) L.push_back(u);
            else if (mark[u] == 2) R.push_back(u);
            mark[u] = 0;
        }
        for (NodeId u : active_cut_nodes) cut_deg[u] = 0;

        if (!L.empty() && !R.empty() && S.size() < best_sep_sz) {
            best_sep_sz = S.size();
            best_L = std::move(L);
            best_R = std::move(R);
            best_S = std::move(S);
            if (best_sep_sz == 0) break;
        }
    }

    if (best_sep_sz > n || best_L.empty() || best_R.empty() || best_S.size() >= (n * 3) / 4) {
        minDegreeOrderSub(sub, adj, mark, out_order, out_offset);
        return;
    }

    const std::size_t l_sz = best_L.size();
    const std::size_t r_sz = best_R.size();
    // Liberar memoria temporal de `sub` antes de recursar
    {
        std::vector<NodeId> empty;
        sub.swap(empty);
    }

    nestedDissectionRec(g, adj, best_L, mark, coord_cache, cut_deg, out_order, out_offset);
    nestedDissectionRec(g, adj, best_R, mark, coord_cache, cut_deg, out_order, out_offset + l_sz);
    minDegreeOrderSub(best_S, adj, mark, out_order, out_offset + l_sz + r_sz);
}

}  // namespace

void CchAccelerator::computeOrder(const GrafoVialCSR& g,
                                  const std::vector<std::vector<NodeId>>& adj,
                                  std::vector<NodeId>& order_out,
                                  std::vector<NodeId>& rank_out) const {
    const std::uint32_t n = static_cast<std::uint32_t>(adj.size());
    order_out.assign(n, 0);
    rank_out.assign(n, 0);
    if (n == 0) return;

    std::vector<NodeId> sub(n);
    std::iota(sub.begin(), sub.end(), NodeId{0});
    std::vector<std::uint8_t> mark(n, 0);
    std::vector<std::int64_t> coord_cache(n, 0);
    std::vector<std::uint32_t> cut_deg(n, 0);

    nestedDissectionRec(g, adj, sub, mark, coord_cache, cut_deg, order_out, 0);

    for (std::uint32_t r = 0; r < n; ++r) {
        rank_out[order_out[r]] = r;
    }
}

void CchAccelerator::buildChordalGraph(std::uint32_t n,
                                       const std::vector<std::vector<NodeId>>& adj,
                                       const std::vector<NodeId>& order,
                                       const std::vector<NodeId>& rank) {
    std::vector<std::vector<NodeId>> up_adj(n);
    for (NodeId u = 0; u < n; ++u) {
        for (NodeId v : adj[u]) {
            if (rank[v] > rank[u]) up_adj[u].push_back(v);
        }
    }

    elim_parent_.assign(n, INVALID_NODE);
    auto cmp_rank = [&](NodeId a, NodeId b) { return rank[a] < rank[b]; };

    std::size_t total_cch_edges = 0;
    for (std::uint32_t r = 0; r < n; ++r) {
        const NodeId u = order[r];
        auto& vec = up_adj[u];
        if (vec.empty()) continue;
        std::sort(vec.begin(), vec.end(), cmp_rank);
        vec.erase(std::unique(vec.begin(), vec.end()), vec.end());
        total_cch_edges += vec.size();

        const NodeId p = vec[0];
        elim_parent_[u] = p;
        if (vec.size() > 1) {
            auto& pvec = up_adj[p];
            pvec.insert(pvec.end(), vec.begin() + 1, vec.end());
        }
    }

    up_head_.assign(n + 1, 0);
    up_target_.resize(total_cch_edges);
    std::uint32_t pos = 0;
    for (NodeId u = 0; u < n; ++u) {
        up_head_[u] = pos;
        for (NodeId v : up_adj[u]) up_target_[pos++] = v;
    }
    up_head_[n] = pos;

    // Altura del arbol de eliminacion (de mayor rango a menor rango)
    std::vector<std::uint32_t> depth(n, 1);
    std::uint32_t max_h = 0;
    for (std::uint32_t r = n; r-- > 0;) {
        const NodeId u = order[r];
        const NodeId p = elim_parent_[u];
        if (p != INVALID_NODE) depth[u] = depth[p] + 1;
        if (depth[u] > max_h) max_h = depth[u];
    }
    elim_tree_height_ = max_h;
}

std::uint32_t CchAccelerator::findSlot(NodeId lo, NodeId hi) const {
    const std::uint32_t b = up_head_[lo];
    const std::uint32_t e = up_head_[lo + 1];
    const std::uint32_t r_hi = rank_[hi];
    auto it = std::lower_bound(
        up_target_.begin() + b,
        up_target_.begin() + e,
        r_hi,
        [&](NodeId cand, std::uint32_t target_r) { return rank_[cand] < target_r; });
    if (it == up_target_.begin() + e || *it != hi) return INVALID_EDGE;
    return static_cast<std::uint32_t>(it - up_target_.begin());
}

void CchAccelerator::ensureTopology(const GrafoVialCSR& g) const {
    const std::uint32_t n = g.numNodes();
    const EdgeId e_cnt = g.totalEdgeIds();
    if (topo_ready_ && topo_nodes_ == n && topo_edge_count_ == e_cnt) return;

    const auto t0 = std::chrono::steady_clock::now();

    std::vector<std::vector<NodeId>> adj(n);
    for (EdgeId eid = 0; eid < e_cnt; ++eid) {
        if (!g.edgeUsable(eid)) continue;
        const EdgeInfo info = g.edgeInfo(eid);
        if (info.u == info.v || info.u >= n || info.v >= n) continue;
        adj[info.u].push_back(info.v);
        adj[info.v].push_back(info.u);
    }
    for (NodeId u = 0; u < n; ++u) {
        std::sort(adj[u].begin(), adj[u].end());
        adj[u].erase(std::unique(adj[u].begin(), adj[u].end()), adj[u].end());
    }

    computeOrder(g, adj, order_, rank_);
    const_cast<CchAccelerator*>(this)->buildChordalGraph(n, adj, order_, rank_);

    edge_slots_.assign(e_cnt, EdgeSlotRef{});
    for (EdgeId eid = 0; eid < e_cnt; ++eid) {
        if (!g.edgeUsable(eid)) continue;
        const EdgeInfo info = g.edgeInfo(eid);
        if (info.u == info.v || info.u >= n || info.v >= n) continue;
        if (rank_[info.u] < rank_[info.v]) {
            edge_slots_[eid] = {findSlot(info.u, info.v), true};
        } else {
            edge_slots_[eid] = {findSlot(info.v, info.u), false};
        }
    }

    const std::size_t m_cch = up_target_.size();
    up_w_.assign(m_cch, INF_COST);
    down_w_.assign(m_cch, INF_COST);
    up_mid_.assign(m_cch, INVALID_NODE);
    down_mid_.assign(m_cch, INVALID_NODE);
    up_orig_.assign(m_cch, INVALID_EDGE);
    down_orig_.assign(m_cch, INVALID_EDGE);

    dist_f_.assign(n, INF_COST);
    dist_b_.assign(n, INF_COST);
    parent_f_.assign(n, INVALID_NODE);
    parent_b_.assign(n, INVALID_NODE);
    seen_f_.assign(n, 0);
    seen_b_.assign(n, 0);

    topo_nodes_ = n;
    topo_edge_count_ = e_cnt;
    topo_ready_ = true;
    customized_version_ = ~0ULL;

    const auto t1 = std::chrono::steady_clock::now();
    topology_build_ms_ = std::chrono::duration<double, std::milli>(t1 - t0).count();
}

void CchAccelerator::ensureCustomized(const GrafoVialCSR& g, std::uint8_t mode_mask, bool optimize_time) const {
    ensureTopology(g);
    const std::uint64_t ver = g.deltaVersion();
    if (customized_version_ == ver && customized_mode_ == mode_mask && customized_opt_time_ == optimize_time) {
        return;
    }

    const auto t0 = std::chrono::steady_clock::now();

    std::fill(up_w_.begin(), up_w_.end(), INF_COST);
    std::fill(down_w_.begin(), down_w_.end(), INF_COST);
    std::fill(up_mid_.begin(), up_mid_.end(), INVALID_NODE);
    std::fill(down_mid_.begin(), down_mid_.end(), INVALID_NODE);
    std::fill(up_orig_.begin(), up_orig_.end(), INVALID_EDGE);
    std::fill(down_orig_.begin(), down_orig_.end(), INVALID_EDGE);

    const EdgeId e_cnt = topo_edge_count_;
    for (EdgeId eid = 0; eid < e_cnt; ++eid) {
        const EdgeSlotRef ref = edge_slots_[eid];
        if (ref.slot == INVALID_EDGE) continue;
        if (!g.edgeUsable(eid) || g.isEdgeBlocked(eid)) continue;
        const EdgeInfo info = g.edgeInfo(eid);
        if (g.isNodeBlocked(info.u) || g.isNodeBlocked(info.v)) continue;

        const double w = optimize_time ? static_cast<double>(info.travel_time_s) : static_cast<double>(info.distance_m);
        const bool ok_uv = ((info.flags_uv & mode_mask) == 0);
        const bool ok_vu = ((info.flags_vu & mode_mask) == 0);
        const bool ok_up = ref.lo_is_u ? ok_uv : ok_vu;
        const bool ok_dn = ref.lo_is_u ? ok_vu : ok_uv;

        if (ok_up && w < up_w_[ref.slot]) {
            up_w_[ref.slot] = w;
            up_orig_[ref.slot] = eid;
            up_mid_[ref.slot] = INVALID_NODE;
        }
        if (ok_dn && w < down_w_[ref.slot]) {
            down_w_[ref.slot] = w;
            down_orig_[ref.slot] = eid;
            down_mid_[ref.slot] = INVALID_NODE;
        }
    }

    const std::uint32_t n = topo_nodes_;
    for (std::uint32_t r = 0; r < n; ++r) {
        const NodeId u = order_[r];
        if (!g.nodoVivo(u) || g.isNodeBlocked(u)) continue;
        const std::uint32_t ub = up_head_[u];
        const std::uint32_t ue = up_head_[u + 1];
        for (std::uint32_t i = ub; i < ue; ++i) {
            const double d_ui = down_w_[i];
            const double u_ui = up_w_[i];
            if (!std::isfinite(d_ui) && !std::isfinite(u_ui)) continue;

            const NodeId a = up_target_[i];
            std::uint32_t k = up_head_[a];
            const std::uint32_t ke = up_head_[a + 1];

            for (std::uint32_t j = i + 1; j < ue; ++j) {
                const double u_uj = up_w_[j];
                const double d_uj = down_w_[j];
                if (!std::isfinite(u_uj) && !std::isfinite(d_uj)) continue;

                const NodeId b = up_target_[j];
                const NodeId rb = rank_[b];
                while (k < ke && rank_[up_target_[k]] < rb) ++k;
                if (k >= ke || up_target_[k] != b) continue;

                const double cand_ab = d_ui + u_uj;
                if (cand_ab < up_w_[k]) {
                    up_w_[k] = cand_ab;
                    up_mid_[k] = u;
                    up_orig_[k] = INVALID_EDGE;
                }
                const double cand_ba = d_uj + u_ui;
                if (cand_ba < down_w_[k]) {
                    down_w_[k] = cand_ba;
                    down_mid_[k] = u;
                    down_orig_[k] = INVALID_EDGE;
                }
            }
        }
    }

    customized_version_ = ver;
    customized_mode_ = mode_mask;
    customized_opt_time_ = optimize_time;

    const auto t1 = std::chrono::steady_clock::now();
    customization_ms_ = std::chrono::duration<double, std::milli>(t1 - t0).count();
}

CchStats CchAccelerator::stats() const {
    CchStats s;
    s.ready = topo_ready_;
    s.num_nodes = topo_nodes_;
    s.cch_edges = static_cast<std::uint32_t>(up_target_.size());
    s.elim_tree_height = elim_tree_height_;
    s.topology_build_ms = topology_build_ms_;
    s.customization_ms = customization_ms_;
    s.customized_delta_version = (customized_version_ == ~0ULL) ? 0 : customized_version_;
    return s;
}

void CchAccelerator::onGraphWeightsChanged(const GrafoVialCSR&) {
    customized_version_ = ~0ULL;
}

void CchAccelerator::unpackUp(NodeId lo, NodeId hi, std::vector<NodeId>& out_nodes, std::vector<EdgeId>& out_edges) const {
    const std::uint32_t slot = findSlot(lo, hi);
    if (slot == INVALID_EDGE) return;
    if (up_orig_[slot] != INVALID_EDGE) {
        out_edges.push_back(up_orig_[slot]);
        out_nodes.push_back(hi);
        return;
    }
    const NodeId mid = up_mid_[slot];
    if (mid == INVALID_NODE) return;
    unpackDown(mid, lo, out_nodes, out_edges);
    unpackUp(mid, hi, out_nodes, out_edges);
}

void CchAccelerator::unpackDown(NodeId lo, NodeId hi, std::vector<NodeId>& out_nodes, std::vector<EdgeId>& out_edges) const {
    const std::uint32_t slot = findSlot(lo, hi);
    if (slot == INVALID_EDGE) return;
    if (down_orig_[slot] != INVALID_EDGE) {
        out_edges.push_back(down_orig_[slot]);
        out_nodes.push_back(lo);
        return;
    }
    const NodeId mid = down_mid_[slot];
    if (mid == INVALID_NODE) return;
    unpackDown(mid, hi, out_nodes, out_edges);
    unpackUp(mid, lo, out_nodes, out_edges);
}

void CchAccelerator::dijkstraOneToMany(
    const GrafoVialCSR& g,
    const ProjectedStop& origin,
    const std::vector<ProjectedStop>& targets,
    std::uint8_t mode_mask,
    bool optimize_time,
    SearchContext& ctx,
    std::vector<double>& out_costs,
    std::vector<NodeId>& out_target_exit_node,
    std::vector<EdgeId>& out_target_entry_edge) const {
    (void)ctx;
    const std::size_t T = targets.size();
    out_costs.assign(T, INF_COST);
    out_target_exit_node.assign(T, INVALID_NODE);
    out_target_entry_edge.assign(T, INVALID_EDGE);

    ensureCustomized(g, mode_mask, optimize_time);
    PointToPointPath p;
    for (std::size_t i = 0; i < T; ++i) {
        if (shortestPathOneToOne(g, origin, targets[i], mode_mask, optimize_time, p) && p.found) {
            out_costs[i] = p.total_cost;
            out_target_exit_node[i] = p.exit_node;
            out_target_entry_edge[i] = p.same_edge_direct ? targets[i].edge_id : p.target_entry_edge;
        }
    }
}

bool CchAccelerator::shortestPathOneToOne(
    const GrafoVialCSR& g,
    const ProjectedStop& origin,
    const ProjectedStop& target,
    std::uint8_t mode_mask,
    bool optimize_time,
    PointToPointPath& out_path) const {
    out_path = PointToPointPath{};
    out_path.solver_code = SOLVER_CCH;

    if (!stopUsableCch(g, origin, mode_mask) || !stopUsableCch(g, target, mode_mask)) {
        return false;
    }

    if (origin.node_ext > 0 && target.node_ext > 0 && origin.node_ext == target.node_ext) {
        const NodeId nid = g.nodoDeExterno(origin.node_ext);
        out_path.found = true;
        out_path.total_cost = 0.0;
        out_path.start_node = nid;
        out_path.exit_node = nid;
        out_path.nodes.push_back(nid);
        return true;
    }

    ensureCustomized(g, mode_mask, optimize_time);

    double best_same_cost = INF_COST;
    double best_same_dist = 0.0;
    double best_same_time = 0.0;
    if (origin.node_ext <= 0 && target.node_ext <= 0 && origin.edge_id == target.edge_id) {
        const EdgeInfo info = g.edgeInfo(origin.edge_id);
        const double to = std::clamp(origin.fraction_t, 0.0, 1.0);
        const double tf = std::clamp(target.fraction_t, 0.0, 1.0);
        const bool ok_uv = (tf >= to) && ((info.flags_uv & mode_mask) == 0);
        const bool ok_vu = (tf <= to) && ((info.flags_vu & mode_mask) == 0);
        if (ok_uv || ok_vu) {
            const double span = std::abs(tf - to);
            best_same_dist = span * static_cast<double>(info.distance_m);
            best_same_time = span * static_cast<double>(info.travel_time_s);
            best_same_cost = optimize_time ? best_same_time : best_same_dist;
        }
    }

    ++query_gen_;
    if (query_gen_ == 0) {
        std::fill(seen_f_.begin(), seen_f_.end(), 0);
        std::fill(seen_b_.begin(), seen_b_.end(), 0);
        query_gen_ = 1;
    }

    std::vector<NodeId> fwd_anc;
    std::vector<NodeId> bwd_anc;
    auto push_ancestors = [&](NodeId start, std::vector<NodeId>& out) {
        for (NodeId cur = start; cur != INVALID_NODE; cur = elim_parent_[cur]) {
            out.push_back(cur);
        }
    };

    auto set_f = [&](NodeId u, double d, NodeId p) {
        if (seen_f_[u] != query_gen_ || d < dist_f_[u]) {
            seen_f_[u] = query_gen_;
            dist_f_[u] = d;
            parent_f_[u] = p;
        }
    };
    auto set_b = [&](NodeId u, double d, NodeId p) {
        if (seen_b_[u] != query_gen_ || d < dist_b_[u]) {
            seen_b_[u] = query_gen_;
            dist_b_[u] = d;
            parent_b_[u] = p;
        }
    };

    if (origin.node_ext > 0) {
        const NodeId s = g.nodoDeExterno(origin.node_ext);
        set_f(s, 0.0, INVALID_NODE);
        push_ancestors(s, fwd_anc);
    } else {
        const EdgeInfo info = g.edgeInfo(origin.edge_id);
        const double w = optimize_time ? static_cast<double>(info.travel_time_s) : static_cast<double>(info.distance_m);
        const double t = std::clamp(origin.fraction_t, 0.0, 1.0);
        if ((info.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(info.v)) {
            set_f(info.v, (1.0 - t) * w, INVALID_NODE);
            push_ancestors(info.v, fwd_anc);
        }
        if ((info.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(info.u)) {
            set_f(info.u, t * w, INVALID_NODE);
            push_ancestors(info.u, fwd_anc);
        }
    }

    EdgeId target_u_entry_edge = INVALID_EDGE;
    if (target.node_ext > 0) {
        const NodeId tn = g.nodoDeExterno(target.node_ext);
        set_b(tn, 0.0, INVALID_NODE);
        push_ancestors(tn, bwd_anc);
    } else {
        const EdgeInfo info = g.edgeInfo(target.edge_id);
        const double w = optimize_time ? static_cast<double>(info.travel_time_s) : static_cast<double>(info.distance_m);
        const double t = std::clamp(target.fraction_t, 0.0, 1.0);
        target_u_entry_edge = target.edge_id;
        if ((info.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(info.u)) {
            set_b(info.u, t * w, INVALID_NODE);
            push_ancestors(info.u, bwd_anc);
        }
        if ((info.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(info.v)) {
            set_b(info.v, (1.0 - t) * w, INVALID_NODE);
            push_ancestors(info.v, bwd_anc);
        }
    }

    auto cmp_rank = [&](NodeId a, NodeId b) { return rank_[a] < rank_[b]; };
    std::sort(fwd_anc.begin(), fwd_anc.end(), cmp_rank);
    fwd_anc.erase(std::unique(fwd_anc.begin(), fwd_anc.end()), fwd_anc.end());
    std::sort(bwd_anc.begin(), bwd_anc.end(), cmp_rank);
    bwd_anc.erase(std::unique(bwd_anc.begin(), bwd_anc.end()), bwd_anc.end());

    // Barrido ascendente sin cola de prioridad sobre los ancestros del arbol de eliminacion
    for (NodeId u : fwd_anc) {
        if (seen_f_[u] != query_gen_) continue;
        const double du = dist_f_[u];
        const std::uint32_t ub = up_head_[u];
        const std::uint32_t ue = up_head_[u + 1];
        for (std::uint32_t i = ub; i < ue; ++i) {
            const double w = up_w_[i];
            if (!std::isfinite(w)) continue;
            set_f(up_target_[i], du + w, u);
        }
    }

    double mu = best_same_cost;
    NodeId meet = INVALID_NODE;
    for (NodeId u : bwd_anc) {
        if (seen_b_[u] != query_gen_) continue;
        const double du = dist_b_[u];
        if (seen_f_[u] == query_gen_) {
            const double cand = dist_f_[u] + du;
            if (cand < mu) {
                mu = cand;
                meet = u;
            }
        }
        const std::uint32_t ub = up_head_[u];
        const std::uint32_t ue = up_head_[u + 1];
        for (std::uint32_t i = ub; i < ue; ++i) {
            const double w = down_w_[i];
            if (!std::isfinite(w)) continue;
            set_b(up_target_[i], du + w, u);
        }
    }

    out_path.nodes_expanded = static_cast<std::uint32_t>(fwd_anc.size() + bwd_anc.size());

    if (!std::isfinite(mu)) return false;

    out_path.found = true;
    out_path.total_cost = mu;

    if (meet == INVALID_NODE) {
        out_path.same_edge_direct = true;
        out_path.total_distance_m = best_same_dist;
        out_path.total_time_s = best_same_time;
        return true;
    }

    // Reconstruir lista forward (de semilla hasta meet) y desempaquetar
    std::vector<NodeId> f_chain;
    for (NodeId cur = meet; cur != INVALID_NODE; cur = parent_f_[cur]) f_chain.push_back(cur);
    std::reverse(f_chain.begin(), f_chain.end());

    out_path.start_node = f_chain.front();
    out_path.nodes.push_back(out_path.start_node);
    for (std::size_t i = 0; i + 1 < f_chain.size(); ++i) {
        unpackUp(f_chain[i], f_chain[i + 1], out_path.nodes, out_path.edges);
    }

    // Reconstruir mitad backward (de meet hasta exit_node) y desempaquetar
    NodeId cur = meet;
    while (parent_b_[cur] != INVALID_NODE) {
        const NodeId nxt = parent_b_[cur];
        unpackDown(nxt, cur, out_path.nodes, out_path.edges);
        cur = nxt;
    }
    out_path.exit_node = cur;
    out_path.target_entry_edge = (target.node_ext <= 0) ? target_u_entry_edge : INVALID_EDGE;

    // Acumular distancia y tiempo reales exactos
    double total_dist = 0.0;
    double total_time = 0.0;
    if (origin.node_ext <= 0) {
        const EdgeInfo sinfo = g.edgeInfo(origin.edge_id);
        const double t0 = std::clamp(origin.fraction_t, 0.0, 1.0);
        const double span = (out_path.start_node == sinfo.v) ? (1.0 - t0) : t0;
        total_dist += span * static_cast<double>(sinfo.distance_m);
        total_time += span * static_cast<double>(sinfo.travel_time_s);
    }
    for (EdgeId eid : out_path.edges) {
        const EdgeInfo einfo = g.edgeInfo(eid);
        total_dist += static_cast<double>(einfo.distance_m);
        total_time += static_cast<double>(einfo.travel_time_s);
    }
    if (target.node_ext <= 0 && out_path.target_entry_edge != INVALID_EDGE) {
        const EdgeInfo tinfo = g.edgeInfo(out_path.target_entry_edge);
        const double tf = std::clamp(target.fraction_t, 0.0, 1.0);
        const double span = (out_path.exit_node == tinfo.u) ? tf : (1.0 - tf);
        total_dist += span * static_cast<double>(tinfo.distance_m);
        total_time += span * static_cast<double>(tinfo.travel_time_s);
    }
    out_path.total_distance_m = total_dist;
    out_path.total_time_s = total_time;
    return true;
}

}  // namespace routing_core
