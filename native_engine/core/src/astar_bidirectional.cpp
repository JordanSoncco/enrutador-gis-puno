#include "routing_core/astar_bidirectional.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

namespace routing_core {

namespace {

bool stopUsableBi(const GrafoVialCSR& g, const ProjectedStop& st, std::uint8_t mode_mask) {
    if (st.node_ext > 0) {
        const NodeId nid = g.nodoDeExterno(st.node_ext);
        return nid != INVALID_NODE && g.nodoVivo(nid) && !g.isNodeBlocked(nid);
    }
    if (st.edge_id == INVALID_EDGE || !g.edgeUsable(st.edge_id) || g.isEdgeBlocked(st.edge_id)) return false;
    const EdgeInfo info = g.edgeInfo(st.edge_id);
    if (g.isNodeBlocked(info.u) || g.isNodeBlocked(info.v)) return false;
    const bool uv_ok = ((info.flags_uv & mode_mask) == 0);
    const bool vu_ok = ((info.flags_vu & mode_mask) == 0);
    return uv_ok || vu_ok;
}

bool stopCoords(const GrafoVialCSR& g, const ProjectedStop& st, double& lat, double& lon) {
    if (st.node_ext > 0) {
        const NodeId nid = g.nodoDeExterno(st.node_ext);
        if (nid == INVALID_NODE) return false;
        return g.coordNodo(nid, lat, lon);
    }
    if (st.lat != 0.0 || st.lon != 0.0) {
        lat = st.lat;
        lon = st.lon;
        return true;
    }
    if (st.edge_id == INVALID_EDGE || st.edge_id >= g.totalEdgeIds()) return false;
    const EdgeInfo info = g.edgeInfo(st.edge_id);
    double la1 = 0, lo1 = 0, la2 = 0, lo2 = 0;
    if (!g.coordNodo(info.u, la1, lo1) || !g.coordNodo(info.v, la2, lo2)) return false;
    const double t = std::clamp(st.fraction_t, 0.0, 1.0);
    lat = la1 + (la2 - la1) * t;
    lon = lo1 + (lo2 - lo1) * t;
    return true;
}

}  // namespace

void BiSearchContext::reset(std::size_t n) {
    if (dist_f.size() < n) {
        dist_f.assign(n, INF_COST);
        dist_b.assign(n, INF_COST);
        parent_f.assign(n, INVALID_NODE);
        parent_b.assign(n, INVALID_NODE);
        pedge_f.assign(n, INVALID_EDGE);
        pedge_b.assign(n, INVALID_EDGE);
        seen_f.assign(n, 0);
        seen_b.assign(n, 0);
        settled_f.assign(n, 0);
        settled_b.assign(n, 0);
    }
    ++gen;
    if (gen == 0) {
        std::fill(seen_f.begin(), seen_f.end(), 0);
        std::fill(seen_b.begin(), seen_b.end(), 0);
        std::fill(settled_f.begin(), settled_f.end(), 0);
        std::fill(settled_b.begin(), settled_b.end(), 0);
        gen = 1;
    }
    heap_f.clear();
    heap_b.clear();
}

void BiSearchContext::pushMin(std::vector<std::pair<double, NodeId>>& h, double key, NodeId u) {
    h.emplace_back(key, u);
    std::size_t i = h.size() - 1;
    while (i > 0) {
        const std::size_t p = (i - 1) >> 1;
        if (h[p].first <= key) break;
        h[i] = h[p];
        i = p;
    }
    h[i] = {key, u};
}

std::pair<double, NodeId> BiSearchContext::popMin(std::vector<std::pair<double, NodeId>>& h) {
    const auto top = h.front();
    const auto last = h.back();
    h.pop_back();
    if (!h.empty()) {
        std::size_t i = 0;
        const std::size_t sz = h.size();
        const std::size_t half = sz >> 1;
        while (i < half) {
            std::size_t c = (i << 1) + 1;
            if (c + 1 < sz && h[c + 1].first < h[c].first) ++c;
            if (last.first <= h[c].first) break;
            h[i] = h[c];
            i = c;
        }
        h[i] = last;
    }
    return top;
}

void BidirectionalAStarAccelerator::onGraphWeightsChanged(const GrafoVialCSR&) {
    calib_version_ = ~0ULL;
}

void BidirectionalAStarAccelerator::ensureCalibration(const GrafoVialCSR& g) const {
    if (calib_version_ == g.deltaVersion()) return;
    calib_version_ = g.deltaVersion();
    coords_available_ = false;
    dist_scale_ = 0.0;
    time_scale_ = 0.0;

    const std::size_t n = g.numNodes();
    if (n == 0) return;

    double min_dist_ratio = 1.0;
    double max_speed_ms = 25.0; // >= 90 km/h cota minima segura para tiempo
    bool any_edge_with_coords = false;
    bool all_usable_have_coords = true;

    g.forEachUsableEdge([&](EdgeId eid) {
        const EdgeInfo info = g.edgeInfo(eid);
        double la1 = 0, lo1 = 0, la2 = 0, lo2 = 0;
        if (!g.coordNodo(info.u, la1, lo1) || !g.coordNodo(info.v, la2, lo2)) {
            all_usable_have_coords = false;
            return;
        }
        any_edge_with_coords = true;
        // Cota superior conservadora de distancia euclidiana en proyeccion plana local (Peru: cos(-18..0) en [0.95, 1.0]).
        const double dy = (la2 - la1) * M_POR_GRADO_LAT;
        const double dx = (lo2 - lo1) * M_POR_GRADO_LAT; // cos <= 1.0: cota maxima de separacion plana
        const double lin_max = std::hypot(dx, dy);
        if (lin_max > 0.25) {
            const double ratio = static_cast<double>(info.distance_m) / lin_max;
            if (ratio < min_dist_ratio) min_dist_ratio = ratio;
        }
        if (info.travel_time_s > 0.01f && info.distance_m > 0.1f) {
            const double v = static_cast<double>(info.distance_m) / static_cast<double>(info.travel_time_s);
            if (v > max_speed_ms) max_speed_ms = v;
        }
    });

    if (any_edge_with_coords && all_usable_have_coords) {
        coords_available_ = true;
        dist_scale_ = std::clamp(min_dist_ratio * 0.96, 0.0, 0.98);
        time_scale_ = (max_speed_ms > 0.1) ? (dist_scale_ / (max_speed_ms * 1.02)) : 0.0;
    }
}

void BidirectionalAStarAccelerator::dijkstraOneToMany(
    const GrafoVialCSR& g,
    const ProjectedStop& origin,
    const std::vector<ProjectedStop>& targets,
    std::uint8_t mode_mask,
    bool optimize_time,
    SearchContext& ctx,
    std::vector<double>& out_costs,
    std::vector<NodeId>& out_target_exit_node,
    std::vector<EdgeId>& out_target_entry_edge) const {
    fallback_one_to_many_.dijkstraOneToMany(
        g, origin, targets, mode_mask, optimize_time, ctx, out_costs, out_target_exit_node, out_target_entry_edge);
}

bool BidirectionalAStarAccelerator::shortestPathOneToOne(
    const GrafoVialCSR& g,
    const ProjectedStop& origin,
    const ProjectedStop& target,
    std::uint8_t mode_mask,
    bool optimize_time,
    PointToPointPath& out_path) const {
    out_path = PointToPointPath{};
    out_path.solver_code = SOLVER_ASTAR_BIDIR;

    if (!stopUsableBi(g, origin, mode_mask) || !stopUsableBi(g, target, mode_mask)) {
        return false;
    }

    ensureCalibration(g);

    double best_same_cost = INF_COST;
    double best_same_dist = 0.0;
    double best_same_time = 0.0;

    // Trivial: misma esquina origen y destino
    if (origin.node_ext > 0 && target.node_ext > 0 && origin.node_ext == target.node_ext) {
        const NodeId nid = g.nodoDeExterno(origin.node_ext);
        out_path.found = true;
        out_path.total_cost = 0.0;
        out_path.start_node = nid;
        out_path.exit_node = nid;
        out_path.nodes.push_back(nid);
        return true;
    }

    // Misma arista proyectada: paso directo sin salir del segmento (si el sentido legal lo permite)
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

    const std::size_t n = g.numNodes();
    ctx_.reset(n);

    // Configurar potencial promedio consistente pi_f(x) = 0.5 * scale * (d(x, target) - d(origin, x)), pi_b = -pi_f.
    double olat = 0.0, olon = 0.0, tlat = 0.0, tlon = 0.0;
    const bool use_h =
        coords_available_ && stopCoords(g, origin, olat, olon) && stopCoords(g, target, tlat, tlon);
    const double h_scale = use_h ? (optimize_time ? time_scale_ : dist_scale_) : 0.0;
    const ProyectorLocal proj(0.5 * (olat + tlat), 0.5 * (olon + tlon));
    double ox = 0.0, oy = 0.0, tx = 0.0, ty = 0.0;
    if (h_scale > 0.0) {
        proj.a_xy(olat, olon, ox, oy);
        proj.a_xy(tlat, tlon, tx, ty);
    }

    auto pot_f = [&](NodeId x) -> double {
        if (h_scale <= 0.0) return 0.0;
        double la = 0.0, lo = 0.0;
        if (!g.coordNodo(x, la, lo)) return 0.0;
        double xx = 0.0, yy = 0.0;
        proj.a_xy(la, lo, xx, yy);
        const double dt = std::hypot(xx - tx, yy - ty);
        const double do_ = std::hypot(xx - ox, yy - oy);
        return 0.5 * h_scale * (dt - do_);
    };

    double mu = best_same_cost;
    bool met_in_graph = false;
    NodeId meet_u = INVALID_NODE;
    NodeId meet_v = INVALID_NODE;
    EdgeId meet_edge = INVALID_EDGE;

    auto try_meet_vertex = [&](NodeId u) {
        if (!ctx_.isSeenF(u) || !ctx_.isSeenB(u)) return;
        const double cand = ctx_.dist_f[u] + ctx_.dist_b[u];
        if (cand < mu) {
            mu = cand;
            met_in_graph = true;
            meet_u = u;
            meet_v = u;
            meet_edge = INVALID_EDGE;
        }
    };

    // Sembrar forward desde origin
    if (origin.node_ext > 0) {
        const NodeId s = g.nodoDeExterno(origin.node_ext);
        ctx_.setF(s, 0.0, INVALID_NODE, INVALID_EDGE);
        BiSearchContext::pushMin(ctx_.heap_f, pot_f(s), s);
    } else {
        const EdgeInfo info = g.edgeInfo(origin.edge_id);
        const double w = optimize_time ? static_cast<double>(info.travel_time_s) : static_cast<double>(info.distance_m);
        const double t = std::clamp(origin.fraction_t, 0.0, 1.0);
        if ((info.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(info.v)) {
            const double cv = (1.0 - t) * w;
            ctx_.setF(info.v, cv, INVALID_NODE, origin.edge_id);
            BiSearchContext::pushMin(ctx_.heap_f, cv + pot_f(info.v), info.v);
        }
        if ((info.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(info.u)) {
            const double cu = t * w;
            if (cu < ctx_.getF(info.u)) {
                ctx_.setF(info.u, cu, INVALID_NODE, origin.edge_id);
                BiSearchContext::pushMin(ctx_.heap_f, cu + pot_f(info.u), info.u);
            }
        }
    }

    // Sembrar backward desde target
    if (target.node_ext > 0) {
        const NodeId tnode = g.nodoDeExterno(target.node_ext);
        ctx_.setB(tnode, 0.0, INVALID_NODE, INVALID_EDGE);
        BiSearchContext::pushMin(ctx_.heap_b, -pot_f(tnode), tnode);
        try_meet_vertex(tnode);
    } else {
        const EdgeInfo info = g.edgeInfo(target.edge_id);
        const double w = optimize_time ? static_cast<double>(info.travel_time_s) : static_cast<double>(info.distance_m);
        const double t = std::clamp(target.fraction_t, 0.0, 1.0);
        if ((info.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(info.u)) {
            const double cu = t * w;
            ctx_.setB(info.u, cu, INVALID_NODE, target.edge_id);
            BiSearchContext::pushMin(ctx_.heap_b, cu - pot_f(info.u), info.u);
            try_meet_vertex(info.u);
        }
        if ((info.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(info.v)) {
            const double cv = (1.0 - t) * w;
            if (cv < ctx_.getB(info.v)) {
                ctx_.setB(info.v, cv, INVALID_NODE, target.edge_id);
                BiSearchContext::pushMin(ctx_.heap_b, cv - pot_f(info.v), info.v);
                try_meet_vertex(info.v);
            }
        }
    }

    auto clean_top_f = [&]() {
        while (!ctx_.heap_f.empty()) {
            const NodeId u = ctx_.heap_f.front().second;
            if (!ctx_.isSettledF(u)) break;
            BiSearchContext::popMin(ctx_.heap_f);
        }
    };
    auto clean_top_b = [&]() {
        while (!ctx_.heap_b.empty()) {
            const NodeId u = ctx_.heap_b.front().second;
            if (!ctx_.isSettledB(u)) break;
            BiSearchContext::popMin(ctx_.heap_b);
        }
    };

    std::uint32_t expanded = 0;

    while (true) {
        clean_top_f();
        clean_top_b();
        if (ctx_.heap_f.empty() || ctx_.heap_b.empty()) break;

        const double top_f = ctx_.heap_f.front().first;
        const double top_b = ctx_.heap_b.front().first;
        if (std::isfinite(mu) && (top_f + top_b >= mu - 1e-7)) break;

        const bool expand_forward = ctx_.heap_f.size() <= ctx_.heap_b.size();

        if (expand_forward) {
            const auto [key, u] = BiSearchContext::popMin(ctx_.heap_f);
            (void)key;
            if (ctx_.isSettledF(u)) continue;
            ctx_.settled_f[u] = ctx_.gen;
            ++expanded;

            const double du = ctx_.dist_f[u];
            g.forEachOutgoing(u, [&](const EdgeCSR& ed) {
                if ((ed.flags & mode_mask) != 0) return;
                if (g.isEdgeBlocked(ed.base_edge_id) || g.isNodeBlocked(ed.target)) return;
                const double w =
                    optimize_time ? static_cast<double>(ed.travel_time_s) : static_cast<double>(ed.distance_m);
                const double nd = du + w;
                if (nd < ctx_.getF(ed.target)) {
                    ctx_.setF(ed.target, nd, u, ed.base_edge_id);
                    BiSearchContext::pushMin(ctx_.heap_f, nd + pot_f(ed.target), ed.target);
                }
                if (ctx_.isSeenB(ed.target)) {
                    const double cand = nd + ctx_.dist_b[ed.target];
                    if (cand < mu) {
                        mu = cand;
                        met_in_graph = true;
                        meet_u = u;
                        meet_v = ed.target;
                        meet_edge = ed.base_edge_id;
                    }
                }
            });
        } else {
            const auto [key, v] = BiSearchContext::popMin(ctx_.heap_b);
            (void)key;
            if (ctx_.isSettledB(v)) continue;
            ctx_.settled_b[v] = ctx_.gen;
            ++expanded;

            const double dv = ctx_.dist_b[v];
            g.forEachIncoming(v, [&](NodeId u, const EdgeCSR& ed) {
                if ((ed.flags & mode_mask) != 0) return;
                if (g.isEdgeBlocked(ed.base_edge_id) || g.isNodeBlocked(u)) return;
                const double w =
                    optimize_time ? static_cast<double>(ed.travel_time_s) : static_cast<double>(ed.distance_m);
                const double nd = dv + w;
                if (nd < ctx_.getB(u)) {
                    ctx_.setB(u, nd, v, ed.base_edge_id);
                    BiSearchContext::pushMin(ctx_.heap_b, nd - pot_f(u), u);
                }
                if (ctx_.isSeenF(u)) {
                    const double cand = ctx_.dist_f[u] + nd;
                    if (cand < mu) {
                        mu = cand;
                        met_in_graph = true;
                        meet_u = u;
                        meet_v = v;
                        meet_edge = ed.base_edge_id;
                    }
                }
            });
        }
    }

    out_path.nodes_expanded = expanded;

    if (!std::isfinite(mu)) return false;

    out_path.found = true;
    out_path.total_cost = mu;

    if (!met_in_graph) {
        out_path.same_edge_direct = true;
        out_path.total_distance_m = best_same_dist;
        out_path.total_time_s = best_same_time;
        return true;
    }

    // Reconstruir mitad forward: [start_node, ..., meet_u]
    std::vector<NodeId> f_nodes;
    std::vector<EdgeId> f_edges;
    NodeId cur = meet_u;
    while (cur != INVALID_NODE) {
        f_nodes.push_back(cur);
        const NodeId p = ctx_.parent_f[cur];
        if (p != INVALID_NODE) f_edges.push_back(ctx_.pedge_f[cur]);
        cur = p;
    }
    std::reverse(f_nodes.begin(), f_nodes.end());
    std::reverse(f_edges.begin(), f_edges.end());

    out_path.start_node = f_nodes.front();
    out_path.nodes = std::move(f_nodes);
    out_path.edges = std::move(f_edges);

    if (meet_edge != INVALID_EDGE) {
        out_path.edges.push_back(meet_edge);
        out_path.nodes.push_back(meet_v);
    }

    // Mitad backward directa desde meet_v hasta exit_node (sin invertir)
    cur = meet_v;
    while (ctx_.parent_b[cur] != INVALID_NODE) {
        out_path.edges.push_back(ctx_.pedge_b[cur]);
        cur = ctx_.parent_b[cur];
        out_path.nodes.push_back(cur);
    }
    out_path.exit_node = cur;
    out_path.target_entry_edge = (target.node_ext <= 0) ? ctx_.pedge_b[cur] : INVALID_EDGE;

    // Acumular distancia y tiempo exactos de aristas completas + extremos proyectados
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
