#include "routing_core/bellman_ford_energy.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <deque>
#include <limits>
#include <unordered_map>

namespace routing_core {

namespace {

inline constexpr double GRAVITY_MS2 = 9.80665;
inline constexpr std::uint32_t MAX_CORRIDOR_NODES = 18000;

bool stopUsableBf(const GrafoVialCSR& g, const ProjectedStop& st, std::uint8_t mode_mask) {
    if (st.node_ext > 0) {
        const NodeId nid = g.nodoDeExterno(st.node_ext);
        return nid != INVALID_NODE && g.nodoVivo(nid) && !g.isNodeBlocked(nid);
    }
    if (st.edge_id == INVALID_EDGE || !g.edgeUsable(st.edge_id) || g.isEdgeBlocked(st.edge_id)) return false;
    const EdgeInfo info = g.edgeInfo(st.edge_id);
    if (g.isNodeBlocked(info.u) || g.isNodeBlocked(info.v)) return false;
    return ((info.flags_uv & mode_mask) == 0) || ((info.flags_vu & mode_mask) == 0);
}

bool stopCoordsBf(const GrafoVialCSR& g, const ProjectedStop& st, double& lat, double& lon) {
    if (st.node_ext > 0) {
        const NodeId nid = g.nodoDeExterno(st.node_ext);
        return nid != INVALID_NODE && g.coordNodo(nid, lat, lon);
    }
    if (st.lat != 0.0 || st.lon != 0.0) {
        lat = st.lat;
        lon = st.lon;
        return true;
    }
    if (st.edge_id == INVALID_EDGE || st.edge_id >= g.totalEdgeIds()) return false;
    const EdgeInfo info = g.edgeInfo(st.edge_id);
    double la1 = 0.0, lo1 = 0.0, la2 = 0.0, lo2 = 0.0;
    if (!g.coordNodo(info.u, la1, lo1) || !g.coordNodo(info.v, la2, lo2)) return false;
    const double t = std::clamp(st.fraction_t, 0.0, 1.0);
    lat = la1 + (la2 - la1) * t;
    lon = lo1 + (lo2 - lo1) * t;
    return true;
}

void appendSubPolyBf(const std::vector<double>& la,
                     const std::vector<double>& lo,
                     double t0,
                     double t1,
                     std::vector<double>& out_lat,
                     std::vector<double>& out_lon) {
    if (la.size() < 2) return;
    t0 = std::clamp(t0, 0.0, 1.0);
    t1 = std::clamp(t1, 0.0, 1.0);
    const bool reverse_dir = (t0 > t1);
    const double ta = std::min(t0, t1);
    const double tb = std::max(t0, t1);

    const ProyectorLocal pr(la[0], lo[0]);
    std::vector<double> acc(la.size(), 0.0);
    for (std::size_t i = 1; i < la.size(); ++i) {
        double x0, y0, x1, y1;
        pr.a_xy(la[i - 1], lo[i - 1], x0, y0);
        pr.a_xy(la[i], lo[i], x1, y1);
        acc[i] = acc[i - 1] + std::hypot(x1 - x0, y1 - y0);
    }
    const double total = acc.back();
    auto interp = [&](double tf, std::size_t& seg_idx, double& rlat, double& rlon) {
        if (total <= 1e-9) {
            seg_idx = 0;
            rlat = la.front();
            rlon = lo.front();
            return;
        }
        const double target = tf * total;
        std::size_t s = 1;
        while (s + 1 < la.size() && acc[s] < target) ++s;
        const double seg_len = acc[s] - acc[s - 1];
        const double u = seg_len > 1e-12 ? (target - acc[s - 1]) / seg_len : 0.0;
        seg_idx = s - 1;
        rlat = la[s - 1] + (la[s] - la[s - 1]) * u;
        rlon = lo[s - 1] + (lo[s] - lo[s - 1]) * u;
    };

    std::size_t s0 = 0, s1 = 0;
    double lat0 = 0.0, lon0 = 0.0, lat1 = 0.0, lon1 = 0.0;
    interp(ta, s0, lat0, lon0);
    interp(tb, s1, lat1, lon1);

    std::vector<double> seg_la{lat0}, seg_lo{lon0};
    for (std::size_t i = s0 + 1; i <= s1; ++i) {
        seg_la.push_back(la[i]);
        seg_lo.push_back(lo[i]);
    }
    seg_la.push_back(lat1);
    seg_lo.push_back(lon1);
    if (reverse_dir) {
        std::reverse(seg_la.begin(), seg_la.end());
        std::reverse(seg_lo.begin(), seg_lo.end());
    }
    for (std::size_t i = 0; i < seg_la.size(); ++i) {
        if (!out_lat.empty() && std::abs(out_lat.back() - seg_la[i]) < 1e-7 &&
            std::abs(out_lon.back() - seg_lo[i]) < 1e-7) {
            continue;
        }
        out_lat.push_back(seg_la[i]);
        out_lon.push_back(seg_lo[i]);
    }
}

void appendFullEdgeGeomBf(const GrafoVialCSR& g,
                          EdgeId eid,
                          NodeId from_u,
                          NodeId to_v,
                          std::vector<double>& out_lat,
                          std::vector<double>& out_lon) {
    std::vector<double> la, lo;
    g.edgeGeometry(eid, la, lo);
    if (la.size() < 2) return;
    const EdgeInfo info = g.edgeInfo(eid);
    if (info.u == to_v && info.v == from_u) {
        std::reverse(la.begin(), la.end());
        std::reverse(lo.begin(), lo.end());
    }
    for (std::size_t i = 0; i < la.size(); ++i) {
        if (!out_lat.empty() && std::abs(out_lat.back() - la[i]) < 1e-7 &&
            std::abs(out_lon.back() - lo[i]) < 1e-7) {
            continue;
        }
        out_lat.push_back(la[i]);
        out_lon.push_back(lo[i]);
    }
}

struct SubEdge {
    std::uint32_t from = 0;
    std::uint32_t to = 0;
    EdgeId base_edge_id = INVALID_EDGE;
    double distance_m = 0.0;
    double dz_m = 0.0;
    double energy_wh = 0.0;
};

struct CorridorRunResult {
    bool found = false;
    bool negative_cycle = false;
    double best_energy = INF_COST;
    double same_edge_dist = 0.0;
    double same_edge_dz = 0.0;
    bool used_same_edge = false;
    std::uint32_t relaxations = 0;
    std::uint32_t iterations = 0;
    std::uint32_t subgraph_nodes = 0;
    std::vector<NodeId> sub_to_glob;
    std::vector<std::uint32_t> parent_sub;
    std::vector<EdgeId> parent_edge;
    std::vector<double> parent_energy;
    std::vector<double> parent_dist;
    std::vector<double> parent_dz;
    std::uint32_t exit_sub = INVALID_NODE;
    EdgeId target_entry_edge = INVALID_EDGE;
    double target_entry_energy = 0.0;
    double target_entry_dist = 0.0;
    double target_entry_dz = 0.0;
};

CorridorRunResult runCorridor(const GrafoVialCSR& g,
                              const ProjectedStop& origin,
                              const ProjectedStop& target,
                              std::uint8_t mode_mask,
                              const EnergyModelParams& params,
                              double pad_deg) {
    CorridorRunResult run;

    double olat = 0.0, olon = 0.0, tlat = 0.0, tlon = 0.0;
    const bool has_coords = stopCoordsBf(g, origin, olat, olon) && stopCoordsBf(g, target, tlat, tlon);
    const bool use_full = (g.numNodes() <= 4000) || !has_coords || (pad_deg >= 90.0);

    const double min_lat = std::min(olat, tlat) - pad_deg;
    const double max_lat = std::max(olat, tlat) + pad_deg;
    const double min_lon = std::min(olon, tlon) - pad_deg;
    const double max_lon = std::max(olon, tlon) + pad_deg;

    std::unordered_map<NodeId, std::uint32_t> glob_to_sub;
    auto add_node = [&](NodeId nid) -> std::uint32_t {
        auto [it, ins] = glob_to_sub.emplace(nid, static_cast<std::uint32_t>(run.sub_to_glob.size()));
        if (ins) run.sub_to_glob.push_back(nid);
        return it->second;
    };

    if (origin.node_ext > 0) add_node(g.nodoDeExterno(origin.node_ext));
    else {
        const EdgeInfo oi = g.edgeInfo(origin.edge_id);
        add_node(oi.u);
        add_node(oi.v);
    }
    if (target.node_ext > 0) add_node(g.nodoDeExterno(target.node_ext));
    else {
        const EdgeInfo ti = g.edgeInfo(target.edge_id);
        add_node(ti.u);
        add_node(ti.v);
    }

    const NodeId N = g.numNodes();
    for (NodeId nid = 0; nid < N; ++nid) {
        if (!g.nodoVivo(nid) || g.isNodeBlocked(nid)) continue;
        if (use_full) {
            add_node(nid);
        } else {
            double la = 0.0, lo = 0.0;
            if (!g.coordNodo(nid, la, lo)) continue;
            if (la >= min_lat && la <= max_lat && lo >= min_lon && lo <= max_lon) {
                add_node(nid);
                if (run.sub_to_glob.size() >= MAX_CORRIDOR_NODES) break;
            }
        }
    }

    const std::uint32_t V = static_cast<std::uint32_t>(run.sub_to_glob.size());
    run.subgraph_nodes = V;
    if (V == 0) return run;

    std::vector<SubEdge> edges;
    std::vector<std::vector<std::size_t>> adj(V);
    for (std::uint32_t u_sub = 0; u_sub < V; ++u_sub) {
        const NodeId u_glob = run.sub_to_glob[u_sub];
        g.forEachOutgoing(u_glob, [&](const EdgeCSR& ed) {
            if ((ed.flags & mode_mask) != 0) return;
            if (g.isEdgeBlocked(ed.base_edge_id) || g.isNodeBlocked(ed.target)) return;
            const auto it = glob_to_sub.find(ed.target);
            if (it == glob_to_sub.end()) return;
            const double d = static_cast<double>(ed.distance_m);
            const double dz = static_cast<double>(ed.delta_z_dm) * 0.1;
            const double ew = BellmanFordEnergySolver::edgeEnergyWh(d, dz, params);
            const std::size_t idx = edges.size();
            edges.push_back(SubEdge{u_sub, it->second, ed.base_edge_id, d, dz, ew});
            adj[u_sub].push_back(idx);
        });
    }

    std::vector<double> dist(V, INF_COST);
    run.parent_sub.assign(V, INVALID_NODE);
    run.parent_edge.assign(V, INVALID_EDGE);
    run.parent_energy.assign(V, 0.0);
    run.parent_dist.assign(V, 0.0);
    run.parent_dz.assign(V, 0.0);

    std::deque<std::uint32_t> q;
    std::vector<bool> in_q(V, false);
    std::vector<std::uint32_t> relax_cnt(V, 0);

    auto seed_vertex = [&](NodeId glob, double init_e, double init_d, double init_dz, EdgeId peid) {
        const auto it = glob_to_sub.find(glob);
        if (it == glob_to_sub.end()) return;
        const std::uint32_t s = it->second;
        if (init_e < dist[s]) {
            dist[s] = init_e;
            run.parent_sub[s] = INVALID_NODE;
            run.parent_edge[s] = peid;
            run.parent_energy[s] = init_e;
            run.parent_dist[s] = init_d;
            run.parent_dz[s] = init_dz;
            if (params.use_spfa && !in_q[s]) {
                q.push_back(s);
                in_q[s] = true;
            }
        }
    };

    if (origin.node_ext > 0) {
        seed_vertex(g.nodoDeExterno(origin.node_ext), 0.0, 0.0, 0.0, INVALID_EDGE);
    } else {
        const EdgeInfo oi = g.edgeInfo(origin.edge_id);
        const double t = std::clamp(origin.fraction_t, 0.0, 1.0);
        const double dz_uv = static_cast<double>(oi.dz_dm) * 0.1;
        if ((oi.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(oi.v)) {
            const double sp = 1.0 - t;
            const double dm = sp * static_cast<double>(oi.distance_m);
            const double dz = sp * dz_uv;
            seed_vertex(oi.v, BellmanFordEnergySolver::edgeEnergyWh(dm, dz, params), dm, dz, origin.edge_id);
        }
        if ((oi.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(oi.u)) {
            const double sp = t;
            const double dm = sp * static_cast<double>(oi.distance_m);
            const double dz = -sp * dz_uv;
            seed_vertex(oi.u, BellmanFordEnergySolver::edgeEnergyWh(dm, dz, params), dm, dz, origin.edge_id);
        }
    }

    if (params.use_spfa) {
        while (!q.empty()) {
            const std::uint32_t u = q.front();
            q.pop_front();
            in_q[u] = false;
            ++run.iterations;
            const double du = dist[u];
            if (!std::isfinite(du)) continue;

            for (std::size_t idx : adj[u]) {
                const SubEdge& e = edges[idx];
                const double nd = du + e.energy_wh;
                if (nd + 1e-10 < dist[e.to]) {
                    dist[e.to] = nd;
                    run.parent_sub[e.to] = u;
                    run.parent_edge[e.to] = e.base_edge_id;
                    run.parent_energy[e.to] = e.energy_wh;
                    run.parent_dist[e.to] = e.distance_m;
                    run.parent_dz[e.to] = e.dz_m;
                    ++run.relaxations;
                    if (++relax_cnt[e.to] >= V) {
                        run.negative_cycle = true;
                        return run;
                    }
                    if (!in_q[e.to]) {
                        if (!q.empty() && nd < dist[q.front()]) q.push_front(e.to);
                        else q.push_back(e.to);
                        in_q[e.to] = true;
                    }
                }
            }
        }
    } else {
        for (std::uint32_t iter = 0; iter + 1 < V; ++iter) {
            bool any = false;
            ++run.iterations;
            for (const SubEdge& e : edges) {
                if (!std::isfinite(dist[e.from])) continue;
                const double nd = dist[e.from] + e.energy_wh;
                if (nd + 1e-10 < dist[e.to]) {
                    dist[e.to] = nd;
                    run.parent_sub[e.to] = e.from;
                    run.parent_edge[e.to] = e.base_edge_id;
                    run.parent_energy[e.to] = e.energy_wh;
                    run.parent_dist[e.to] = e.distance_m;
                    run.parent_dz[e.to] = e.dz_m;
                    ++run.relaxations;
                    any = true;
                }
            }
            if (!any) break;
        }
        for (const SubEdge& e : edges) {
            if (!std::isfinite(dist[e.from])) continue;
            if (dist[e.from] + e.energy_wh + 1e-10 < dist[e.to]) {
                run.negative_cycle = true;
                return run;
            }
        }
    }

    // Evaluar llegada al destino (incluyendo mismo segmento si origen/destino estan sobre la misma arista)
    if (origin.node_ext <= 0 && target.node_ext <= 0 && origin.edge_id == target.edge_id) {
        const EdgeInfo ti = g.edgeInfo(origin.edge_id);
        const double to = std::clamp(origin.fraction_t, 0.0, 1.0);
        const double tf = std::clamp(target.fraction_t, 0.0, 1.0);
        const double dz_uv = static_cast<double>(ti.dz_dm) * 0.1;
        const bool ok_uv = (tf >= to) && ((ti.flags_uv & mode_mask) == 0);
        const bool ok_vu = (tf <= to) && ((ti.flags_vu & mode_mask) == 0);
        if (ok_uv || ok_vu) {
            const double span = std::abs(tf - to);
            const double dm = span * static_cast<double>(ti.distance_m);
            const double dz = ((tf >= to) ? 1.0 : -1.0) * span * dz_uv;
            const double ew = BellmanFordEnergySolver::edgeEnergyWh(dm, dz, params);
            run.found = true;
            run.best_energy = ew;
            run.same_edge_dist = dm;
            run.same_edge_dz = dz;
            run.used_same_edge = true;
        }
    }

    if (target.node_ext > 0) {
        const auto it = glob_to_sub.find(g.nodoDeExterno(target.node_ext));
        if (it != glob_to_sub.end() && std::isfinite(dist[it->second])) {
            if (dist[it->second] < run.best_energy) {
                run.found = true;
                run.used_same_edge = false;
                run.best_energy = dist[it->second];
                run.exit_sub = it->second;
            }
        }
    } else {
        const EdgeInfo ti = g.edgeInfo(target.edge_id);
        const double tf = std::clamp(target.fraction_t, 0.0, 1.0);
        const double dz_uv = static_cast<double>(ti.dz_dm) * 0.1;
        auto try_end = [&](NodeId end_glob, double span, double dz_sign) {
            const auto it = glob_to_sub.find(end_glob);
            if (it == glob_to_sub.end() || !std::isfinite(dist[it->second])) return;
            const double dm = span * static_cast<double>(ti.distance_m);
            const double dz = dz_sign * span * dz_uv;
            const double tail_e = BellmanFordEnergySolver::edgeEnergyWh(dm, dz, params);
            const double cand = dist[it->second] + tail_e;
            if (cand < run.best_energy) {
                run.found = true;
                run.used_same_edge = false;
                run.best_energy = cand;
                run.exit_sub = it->second;
                run.target_entry_edge = target.edge_id;
                run.target_entry_energy = tail_e;
                run.target_entry_dist = dm;
                run.target_entry_dz = dz;
            }
        };
        if ((ti.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(ti.u)) try_end(ti.u, tf, 1.0);
        if ((ti.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(ti.v)) try_end(ti.v, 1.0 - tf, -1.0);
    }

    return run;
}

}  // namespace

double BellmanFordEnergySolver::edgeEnergyWh(double distance_m, double dz_m, const EnergyModelParams& params) {
    const double m = std::max(1.0, params.mass_kg);
    const double d = std::max(0.0, distance_m);
    const double crr = std::max(0.0, params.rolling_coeff);
    const double eta_d = std::clamp(params.drive_efficiency, 0.05, 1.0);
    const double eta_r = std::clamp(params.regen_efficiency, 0.0, 1.0);

    const double e_roll = crr * m * GRAVITY_MS2 * d;
    const double e_pot = m * GRAVITY_MS2 * dz_m;
    const double e_net_j = e_roll + e_pot;
    const double e_batt_j = (e_net_j >= 0.0) ? (e_net_j / eta_d) : (e_net_j * eta_r);
    return e_batt_j / 3600.0;
}

EnergyRouteResult BellmanFordEnergySolver::solve(const GrafoVialCSR& g,
                                                 const ProjectedStop& origin,
                                                 const ProjectedStop& target,
                                                 std::uint8_t mode_mask,
                                                 const EnergyModelParams& params) {
    const auto t0 = std::chrono::steady_clock::now();
    EnergyRouteResult res;

    if (!stopUsableBf(g, origin, mode_mask) || !stopUsableBf(g, target, mode_mask)) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    if (origin.node_ext > 0 && target.node_ext > 0 && origin.node_ext == target.node_ext) {
        res.found = true;
        res.external_nodes.push_back(origin.node_ext);
        double la = 0.0, lo = 0.0;
        if (stopCoordsBf(g, origin, la, lo)) {
            res.poly_lat.push_back(la);
            res.poly_lon.push_back(lo);
        }
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    double olat = 0.0, olon = 0.0, tlat = 0.0, tlon = 0.0;
    double span = 0.05;
    if (stopCoordsBf(g, origin, olat, olon) && stopCoordsBf(g, target, tlat, tlon)) {
        span = std::max(std::abs(olat - tlat), std::abs(olon - tlon));
    }

    CorridorRunResult run = runCorridor(g, origin, target, mode_mask, params, std::max(0.035, 0.35 * span));
    if (!run.negative_cycle && !run.found && g.numNodes() > 4000) {
        run = runCorridor(g, origin, target, mode_mask, params, std::max(0.12, 0.85 * span));
    }

    res.subgraph_nodes = run.subgraph_nodes;
    res.relaxations = run.relaxations;
    res.iterations = run.iterations;

    if (run.negative_cycle) {
        res.negative_cycle_detected = true;
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }
    if (!run.found) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    res.found = true;
    res.total_energy_wh = run.best_energy;

    if (run.used_same_edge) {
        res.total_distance_m = run.same_edge_dist;
        if (run.same_edge_dz >= 0.0) res.elevation_gain_m += run.same_edge_dz;
        else res.elevation_loss_m += -run.same_edge_dz;
        if (run.best_energy < 0.0) {
            res.regen_recovered_wh += -run.best_energy;
            ++res.negative_edges_traversed;
        }
        std::vector<double> la, lo;
        g.edgeGeometry(origin.edge_id, la, lo);
        appendSubPolyBf(la, lo, origin.fraction_t, target.fraction_t, res.poly_lat, res.poly_lon);
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    std::vector<std::uint32_t> path_subs;
    std::vector<EdgeId> path_edges;
    std::uint32_t cur = run.exit_sub;
    while (cur != INVALID_NODE) {
        path_subs.push_back(cur);
        const EdgeId pe = run.parent_edge[cur];
        const std::uint32_t ps = run.parent_sub[cur];
        if (ps != INVALID_NODE) {
            path_edges.push_back(pe);
            res.total_distance_m += run.parent_dist[cur];
            const double dz = run.parent_dz[cur];
            if (dz >= 0.0) res.elevation_gain_m += dz;
            else res.elevation_loss_m += -dz;
            if (run.parent_energy[cur] < 0.0) {
                res.regen_recovered_wh += -run.parent_energy[cur];
                ++res.negative_edges_traversed;
            }
        } else {
            // Semilla en arista proyectada origen
            res.total_distance_m += run.parent_dist[cur];
            const double dz = run.parent_dz[cur];
            if (dz >= 0.0) res.elevation_gain_m += dz;
            else res.elevation_loss_m += -dz;
            if (pe != INVALID_EDGE && run.parent_energy[cur] < 0.0) {
                res.regen_recovered_wh += -run.parent_energy[cur];
                ++res.negative_edges_traversed;
            }
        }
        cur = ps;
    }
    std::reverse(path_subs.begin(), path_subs.end());
    std::reverse(path_edges.begin(), path_edges.end());

    for (std::uint32_t s : path_subs) {
        res.external_nodes.push_back(g.externoDeNodo(run.sub_to_glob[s]));
    }

    if (origin.node_ext <= 0 && !path_subs.empty()) {
        const NodeId s0 = run.sub_to_glob[path_subs.front()];
        const EdgeInfo oi = g.edgeInfo(origin.edge_id);
        std::vector<double> la, lo;
        g.edgeGeometry(origin.edge_id, la, lo);
        appendSubPolyBf(la, lo, origin.fraction_t, (s0 == oi.v) ? 1.0 : 0.0, res.poly_lat, res.poly_lon);
    }
    for (std::size_t i = 0; i < path_edges.size(); ++i) {
        const NodeId u = run.sub_to_glob[path_subs[i]];
        const NodeId v = run.sub_to_glob[path_subs[i + 1]];
        appendFullEdgeGeomBf(g, path_edges[i], u, v, res.poly_lat, res.poly_lon);
    }
    if (target.node_ext <= 0 && run.target_entry_edge != INVALID_EDGE && !path_subs.empty()) {
        res.total_distance_m += run.target_entry_dist;
        if (run.target_entry_dz >= 0.0) res.elevation_gain_m += run.target_entry_dz;
        else res.elevation_loss_m += -run.target_entry_dz;
        if (run.target_entry_energy < 0.0) {
            res.regen_recovered_wh += -run.target_entry_energy;
            ++res.negative_edges_traversed;
        }
        const NodeId ex = run.sub_to_glob[path_subs.back()];
        const EdgeInfo ti = g.edgeInfo(run.target_entry_edge);
        std::vector<double> la, lo;
        g.edgeGeometry(run.target_entry_edge, la, lo);
        appendSubPolyBf(la, lo, (ex == ti.u) ? 0.0 : 1.0, target.fraction_t, res.poly_lat, res.poly_lon);
    }

    const auto t1 = std::chrono::steady_clock::now();
    res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return res;
}

EnergyRouteResult BellmanFordEnergySolver::solveClassicOnWeightedEdges(
    std::uint32_t num_nodes,
    const std::vector<std::tuple<NodeId, NodeId, double>>& edges,
    NodeId src,
    NodeId dst) {
    const auto t0 = std::chrono::steady_clock::now();
    EnergyRouteResult res;
    res.subgraph_nodes = num_nodes;
    if (num_nodes == 0 || src >= num_nodes || dst >= num_nodes) return res;

    std::vector<double> dist(num_nodes, INF_COST);
    std::vector<NodeId> parent(num_nodes, INVALID_NODE);
    std::vector<double> parent_w(num_nodes, 0.0);
    dist[src] = 0.0;

    for (std::uint32_t it = 0; it + 1 < num_nodes; ++it) {
        bool changed = false;
        ++res.iterations;
        for (const auto& [u, v, w] : edges) {
            if (u >= num_nodes || v >= num_nodes) continue;
            if (!std::isfinite(dist[u])) continue;
            if (dist[u] + w + 1e-10 < dist[v]) {
                dist[v] = dist[u] + w;
                parent[v] = u;
                parent_w[v] = w;
                ++res.relaxations;
                changed = true;
            }
        }
        if (!changed) break;
    }

    for (const auto& [u, v, w] : edges) {
        if (u >= num_nodes || v >= num_nodes || !std::isfinite(dist[u])) continue;
        if (dist[u] + w + 1e-10 < dist[v]) {
            res.negative_cycle_detected = true;
            const auto t1 = std::chrono::steady_clock::now();
            res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
            return res;
        }
    }

    if (std::isfinite(dist[dst])) {
        res.found = true;
        res.total_energy_wh = dist[dst];
        std::vector<NodeId> rev;
        for (NodeId c = dst; c != INVALID_NODE; c = parent[c]) {
            rev.push_back(c);
            if (parent[c] != INVALID_NODE && parent_w[c] < 0.0) {
                ++res.negative_edges_traversed;
                res.regen_recovered_wh += -parent_w[c];
            }
        }
        std::reverse(rev.begin(), rev.end());
        for (NodeId n : rev) res.external_nodes.push_back(static_cast<std::int32_t>(n));
    }

    const auto t1 = std::chrono::steady_clock::now();
    res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return res;
}

}  // namespace routing_core
