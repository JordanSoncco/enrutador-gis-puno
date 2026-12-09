#include "routing_core/accelerator.hpp"

#include "routing_core/astar_bidirectional.hpp"
#include "routing_core/bellman_ford_energy.hpp"
#include "routing_core/cch_accelerator.hpp"
#include "routing_core/mst_solver.hpp"
#include "routing_core/municipal_analytics.hpp"
#include "routing_core/prv2_io.hpp"
#include "routing_core/tsp_solver.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <sstream>

namespace routing_core {

namespace {

bool stopUsable(const GrafoVialCSR& g, const ProjectedStop& st, std::uint8_t mode_mask) {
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

// Corta una polilinea entre dos fracciones t0 y t1 en [0, 1] (en cualquier orden).
void appendSubPolyline(const std::vector<double>& la,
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
    double lat0 = 0, lon0 = 0, lat1 = 0, lon1 = 0;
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

void appendEdgeGeometry(const GrafoVialCSR& g,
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

}  // namespace

void DijkstraCSRAccelerator::dijkstraOneToMany(
    const GrafoVialCSR& g,
    const ProjectedStop& origin,
    const std::vector<ProjectedStop>& targets,
    std::uint8_t mode_mask,
    bool optimize_time,
    SearchContext& ctx,
    std::vector<double>& out_costs,
    std::vector<NodeId>& out_target_exit_node,
    std::vector<EdgeId>& out_target_entry_edge) const {
    const std::size_t T = targets.size();
    out_costs.assign(T, INF_COST);
    out_target_exit_node.assign(T, INVALID_NODE);
    out_target_entry_edge.assign(T, INVALID_EDGE);

    if (!stopUsable(g, origin, mode_mask)) return;

    const std::size_t N = g.numNodes();
    ctx.reset(N);

    // Mapeo de nodos clave que son entrada a los targets (para corte temprano exacto)
    std::vector<NodeId> watch_nodes;
    watch_nodes.reserve(T * 2);
    auto register_target_node = [&](NodeId nid) {
        if (nid != INVALID_NODE && !g.isNodeBlocked(nid)) watch_nodes.push_back(nid);
    };
    for (const auto& tg : targets) {
        if (!stopUsable(g, tg, mode_mask)) continue;
        if (tg.node_ext > 0) {
            register_target_node(g.nodoDeExterno(tg.node_ext));
        } else {
            const EdgeInfo info = g.edgeInfo(tg.edge_id);
            if ((info.flags_uv & mode_mask) == 0) register_target_node(info.u);
            if ((info.flags_vu & mode_mask) == 0) register_target_node(info.v);
        }
    }
    std::sort(watch_nodes.begin(), watch_nodes.end());
    watch_nodes.erase(std::unique(watch_nodes.begin(), watch_nodes.end()), watch_nodes.end());
    std::size_t remaining_watches = watch_nodes.size();

    // Siembra del origen (esquina exacta o ambos extremos alcanzables de la arista proyectada)
    if (origin.node_ext > 0) {
        const NodeId s = g.nodoDeExterno(origin.node_ext);
        ctx.setDist(s, 0.0f, INVALID_NODE, INVALID_EDGE);
        ctx.heapPush(0.0f, s);
    } else {
        const EdgeInfo info = g.edgeInfo(origin.edge_id);
        const float w = optimize_time ? info.travel_time_s : info.distance_m;
        const float t = static_cast<float>(std::clamp(origin.fraction_t, 0.0, 1.0));
        if ((info.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(info.v)) {
            const float c_v = (1.0f - t) * w;
            ctx.setDist(info.v, c_v, INVALID_NODE, origin.edge_id);
            ctx.heapPush(c_v, info.v);
        }
        if ((info.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(info.u)) {
            const float c_u = t * w;
            if (c_u < ctx.getDist(info.u)) {
                ctx.setDist(info.u, c_u, INVALID_NODE, origin.edge_id);
                ctx.heapPush(c_u, info.u);
            }
        }
    }

    while (!ctx.heap.empty()) {
        const auto [d_cur, u] = ctx.heapPop();
        if (d_cur > ctx.getDist(u)) continue;
        ++ctx.last_expanded;

        if (remaining_watches > 0 && std::binary_search(watch_nodes.begin(), watch_nodes.end(), u)) {
            if (--remaining_watches == 0) break;
        }

        g.forEachOutgoing(u, [&](const EdgeCSR& ed) {
            if ((ed.flags & mode_mask) != 0) return;
            if (g.isEdgeBlocked(ed.base_edge_id) || g.isNodeBlocked(ed.target)) return;
            const float w = optimize_time ? ed.travel_time_s : ed.distance_m;
            const float nd = d_cur + w;
            if (nd < ctx.getDist(ed.target)) {
                ctx.setDist(ed.target, nd, u, ed.base_edge_id);
                ctx.heapPush(nd, ed.target);
            }
        });
    }

    // Evaluar costo exacto a cada target (incluyendo caso especial: mismo segmento que origin)
    for (std::size_t idx = 0; idx < T; ++idx) {
        const auto& tg = targets[idx];
        if (!stopUsable(g, tg, mode_mask)) continue;

        double best = INF_COST;
        NodeId best_exit = INVALID_NODE;
        EdgeId best_edge = INVALID_EDGE;

        if (tg.node_ext > 0) {
            const NodeId tn = g.nodoDeExterno(tg.node_ext);
            const float d = ctx.getDist(tn);
            if (std::isfinite(d)) {
                best = d;
                best_exit = tn;
            }
        } else {
            const EdgeInfo info = g.edgeInfo(tg.edge_id);
            const double w = optimize_time ? info.travel_time_s : info.distance_m;
            const double tf = std::clamp(tg.fraction_t, 0.0, 1.0);

            // Caso 1: origin y target estan proyectados sobre la MISMA arista sin salir de ella
            if (origin.node_ext <= 0 && origin.edge_id == tg.edge_id) {
                const double to = std::clamp(origin.fraction_t, 0.0, 1.0);
                if (tf >= to && ((info.flags_uv & mode_mask) == 0)) {
                    const double d_same = (tf - to) * w;
                    if (d_same < best) {
                        best = d_same;
                        best_exit = INVALID_NODE;
                        best_edge = tg.edge_id;
                    }
                }
                if (tf <= to && ((info.flags_vu & mode_mask) == 0)) {
                    const double d_same = (to - tf) * w;
                    if (d_same < best) {
                        best = d_same;
                        best_exit = INVALID_NODE;
                        best_edge = tg.edge_id;
                    }
                }
            }

            // Caso 2: llegar por u -> target (sentido uv) o v -> target (sentido vu)
            if ((info.flags_uv & mode_mask) == 0 && !g.isNodeBlocked(info.u)) {
                const float du = ctx.getDist(info.u);
                if (std::isfinite(du)) {
                    const double cand = static_cast<double>(du) + tf * w;
                    if (cand < best) {
                        best = cand;
                        best_exit = info.u;
                        best_edge = tg.edge_id;
                    }
                }
            }
            if ((info.flags_vu & mode_mask) == 0 && !g.isNodeBlocked(info.v)) {
                const float dv = ctx.getDist(info.v);
                if (std::isfinite(dv)) {
                    const double cand = static_cast<double>(dv) + (1.0 - tf) * w;
                    if (cand < best) {
                        best = cand;
                        best_exit = info.v;
                        best_edge = tg.edge_id;
                    }
                }
            }
        }

        out_costs[idx] = best;
        out_target_exit_node[idx] = best_exit;
        out_target_entry_edge[idx] = best_edge;
    }
}

bool DijkstraCSRAccelerator::shortestPathOneToOne(
    const GrafoVialCSR& g,
    const ProjectedStop& origin,
    const ProjectedStop& target,
    std::uint8_t mode_mask,
    bool optimize_time,
    PointToPointPath& out_path) const {
    out_path = PointToPointPath{};
    out_path.solver_code = SOLVER_DIJKSTRA_CSR;
    if (!stopUsable(g, origin, mode_mask) || !stopUsable(g, target, mode_mask)) return false;

    std::vector<ProjectedStop> one{target};
    std::vector<double> costs;
    std::vector<NodeId> exits;
    std::vector<EdgeId> entries;
    dijkstraOneToMany(g, origin, one, mode_mask, optimize_time, p2p_ctx_, costs, exits, entries);
    out_path.nodes_expanded = p2p_ctx_.last_expanded;
    if (!std::isfinite(costs[0])) return false;

    out_path.found = true;
    out_path.total_cost = costs[0];

    const NodeId exit_n = exits[0];
    if (origin.node_ext <= 0 && target.node_ext <= 0 && origin.edge_id == target.edge_id && exit_n == INVALID_NODE) {
        out_path.same_edge_direct = true;
        const EdgeInfo einfo = g.edgeInfo(origin.edge_id);
        const double span = std::abs(target.fraction_t - origin.fraction_t);
        out_path.total_distance_m = span * einfo.distance_m;
        out_path.total_time_s = span * einfo.travel_time_s;
        return true;
    }

    std::vector<NodeId> rev_nodes;
    std::vector<EdgeId> rev_edges;
    NodeId cur = exit_n;
    while (cur != INVALID_NODE) {
        rev_nodes.push_back(cur);
        const NodeId p = p2p_ctx_.parent[cur];
        if (p != INVALID_NODE) rev_edges.push_back(p2p_ctx_.parent_edge[cur]);
        cur = p;
    }
    std::reverse(rev_nodes.begin(), rev_nodes.end());
    std::reverse(rev_edges.begin(), rev_edges.end());

    out_path.nodes = std::move(rev_nodes);
    out_path.edges = std::move(rev_edges);
    out_path.start_node = out_path.nodes.front();
    out_path.exit_node = exit_n;
    out_path.target_entry_edge = entries[0];

    double dist = 0.0, t_s = 0.0;
    if (origin.node_ext <= 0) {
        const EdgeInfo sinfo = g.edgeInfo(origin.edge_id);
        const double t0 = std::clamp(origin.fraction_t, 0.0, 1.0);
        const double span = (out_path.start_node == sinfo.v) ? (1.0 - t0) : t0;
        dist += span * sinfo.distance_m;
        t_s += span * sinfo.travel_time_s;
    }
    for (EdgeId eid : out_path.edges) {
        const EdgeInfo einfo = g.edgeInfo(eid);
        dist += einfo.distance_m;
        t_s += einfo.travel_time_s;
    }
    if (target.node_ext <= 0 && out_path.target_entry_edge != INVALID_EDGE) {
        const EdgeInfo dinfo = g.edgeInfo(out_path.target_entry_edge);
        const double tf = std::clamp(target.fraction_t, 0.0, 1.0);
        const double span = (out_path.exit_node == dinfo.u) ? tf : (1.0 - tf);
        dist += span * dinfo.distance_m;
        t_s += span * dinfo.travel_time_s;
    }
    out_path.total_distance_m = dist;
    out_path.total_time_s = t_s;
    return true;
}

namespace {

void appendLegToRouteResult(const GrafoVialCSR& g,
                            const ProjectedStop& from,
                            const ProjectedStop& to,
                            const PointToPointPath& path,
                            RouteResult& res) {
    auto push_ext = [&](std::int32_t ext) {
        if (res.external_nodes.empty() || res.external_nodes.back() != ext) {
            res.external_nodes.push_back(ext);
        }
    };

    if (path.same_edge_direct) {
        std::vector<double> la, lo;
        g.edgeGeometry(from.edge_id, la, lo);
        appendSubPolyline(la, lo, from.fraction_t, to.fraction_t, res.poly_lat, res.poly_lon);
        const EdgeInfo info = g.edgeInfo(from.edge_id);
        const double span = std::abs(to.fraction_t - from.fraction_t);
        res.stats.total_distance_m += span * info.distance_m;
        res.stats.total_time_s += span * info.travel_time_s;
    } else if (!path.nodes.empty()) {
        if (from.node_ext <= 0 && path.start_node != INVALID_NODE) {
            const EdgeInfo info_s = g.edgeInfo(from.edge_id);
            const double t_end = (path.start_node == info_s.v) ? 1.0 : 0.0;
            std::vector<double> la, lo;
            g.edgeGeometry(from.edge_id, la, lo);
            appendSubPolyline(la, lo, from.fraction_t, t_end, res.poly_lat, res.poly_lon);
            const double span = std::abs(t_end - from.fraction_t);
            res.stats.total_distance_m += span * info_s.distance_m;
            res.stats.total_time_s += span * info_s.travel_time_s;
            push_ext(g.externoDeNodo(path.start_node));
        } else {
            push_ext(g.externoDeNodo(path.start_node));
        }

        for (std::size_t i = 0; i < path.edges.size(); ++i) {
            const NodeId u = path.nodes[i];
            const NodeId v = path.nodes[i + 1];
            const EdgeId eid = path.edges[i];
            const EdgeInfo einfo = g.edgeInfo(eid);
            res.stats.total_distance_m += einfo.distance_m;
            res.stats.total_time_s += einfo.travel_time_s;
            appendEdgeGeometry(g, eid, u, v, res.poly_lat, res.poly_lon);
            push_ext(g.externoDeNodo(v));
        }

        if (to.node_ext <= 0 && path.target_entry_edge != INVALID_EDGE && path.exit_node != INVALID_NODE) {
            const EdgeInfo info_d = g.edgeInfo(path.target_entry_edge);
            const double t_start = (path.exit_node == info_d.u) ? 0.0 : 1.0;
            std::vector<double> la, lo;
            g.edgeGeometry(path.target_entry_edge, la, lo);
            appendSubPolyline(la, lo, t_start, to.fraction_t, res.poly_lat, res.poly_lon);
            const double span = std::abs(to.fraction_t - t_start);
            res.stats.total_distance_m += span * info_d.distance_m;
            res.stats.total_time_s += span * info_d.travel_time_s;
        }
    }

    push_ext(to.node_ext > 0 ? to.node_ext : to.stop_id);
}

}  // namespace

// ---------------------------------------------------------------------------
// RoutingEngine
// ---------------------------------------------------------------------------
RoutingEngine::RoutingEngine()
    : accel_(std::make_unique<BidirectionalAStarAccelerator>()),
      cch_accel_(std::make_unique<CchAccelerator>()) {}

RoutingEngine::~RoutingEngine() = default;

bool RoutingEngine::cargarBinario(const std::string& ruta) {
    if (!cargarBinarioPRV(ruta, grafo_)) return false;
    rtree_.rebuildBase(grafo_);
    return true;
}

bool RoutingEngine::cargarTxt(const std::string& ruta) {
    std::ifstream archivo;
    try {
        std::u8string u8(reinterpret_cast<const char8_t*>(ruta.data()), ruta.size());
        archivo.open(std::filesystem::path(u8));
    } catch (...) {
    }
    if (!archivo) archivo.open(ruta);
    if (!archivo) return false;

    std::string linea;
    while (std::getline(archivo, linea)) {
        if (linea.empty() || linea[0] == '#') continue;
        std::istringstream in(linea);
        char tipo = 0;
        in >> tipo;
        if (tipo == 'E') {
            int id = 0;
            std::string nom;
            in >> id >> nom;
            std::replace(nom.begin(), nom.end(), '_', ' ');
            grafo_.agregarNodo(id, false, 0, 0, 3827, nom, 0);
        } else if (tipo == 'C') {
            int a = 0, b = 0;
            double metros = 0.0;
            std::string jiron = "Via_Local";
            in >> a >> b >> metros;
            if (in >> jiron) std::replace(jiron.begin(), jiron.end(), '_', ' ');
            const NodeId u = grafo_.agregarNodo(a, false, 0, 0, 3827, {}, 0);
            const NodeId v = grafo_.agregarNodo(b, false, 0, 0, 3827, {}, 0);
            const NameId nid = grafo_.pool().intern(jiron);
            const float t_s = static_cast<float>(metros / velocidad_clase_ms(6));
            const std::uint16_t flags = static_cast<std::uint16_t>(6u << EDGE_CLASE_SHIFT);
            grafo_.agregarArista(u, v, static_cast<float>(metros), t_s, nid, flags, flags, 0);
        }
    }
    rtree_.ensureUpToDate(grafo_);
    return true;
}

std::uint32_t RoutingEngine::layerIdForName(const std::string& name) {
    auto it = layer_ids_.find(name);
    if (it != layer_ids_.end()) return it->second;
    const std::uint32_t id = next_layer_id_++;
    layer_ids_[name] = id;
    return id;
}

CadastreReport RoutingEngine::analizarGeoJson(const std::string& ruta_o_json, const CadastreOptions& opts) {
    CadastreOptions dry = opts;
    dry.commit = false;
    return CadastrePipeline::procesar(grafo_, rtree_, ruta_o_json, dry);
}

CadastreReport RoutingEngine::incorporarGeoJson(const std::string& ruta_o_json,
                                                const std::string& layer_name,
                                                CadastreOptions opts) {
    opts.commit = true;
    opts.layer_id = layerIdForName(layer_name);
    CadastreReport r = CadastrePipeline::procesar(grafo_, rtree_, ruta_o_json, opts);
    if (r.ok) rtree_.ensureUpToDate(grafo_);
    return r;
}

void RoutingEngine::quitarCapaCatastro(const std::string& layer_name) {
    auto it = layer_ids_.find(layer_name);
    if (it == layer_ids_.end()) return;
    grafo_.quitarCapa(it->second);
    layer_ids_.erase(it);
    rtree_.ensureUpToDate(grafo_);
}

SnapResult RoutingEngine::mapMatch(double lat, double lon, double heading_deg, double max_meters, std::uint8_t mode_mask) {
    return rtree_.mapMatch(grafo_, lat, lon, heading_deg, max_meters, mode_mask);
}

RouteResult RoutingEngine::calcularRutaProyectada(const ProjectedStop& origin,
                                                  const std::vector<ProjectedStop>& deliveries,
                                                  std::uint8_t mode_mask,
                                                  bool optimize_time) {
    const auto t0 = std::chrono::steady_clock::now();
    RouteResult res;
    res.stats.solver_code =
        (routing_mode_ == ROUTING_MODE_DIJKSTRA_VORAZ)
            ? (deliveries.size() > 1 ? SOLVER_DIJKSTRA_VORAZ : SOLVER_DIJKSTRA_CSR)
            : (routing_mode_ == ROUTING_MODE_CCH_FASE4 ? SOLVER_CCH : SOLVER_ASTAR_BIDIR);
    if (deliveries.empty()) return res;

    if (!stopUsable(grafo_, origin, mode_mask)) {
        for (const auto& d : deliveries) res.unreachable.push_back(d.stop_id);
        return res;
    }

    res.external_nodes.push_back(origin.node_ext > 0 ? origin.node_ext : origin.stop_id);
    std::uint32_t total_expanded = 0;

    // Modo legacy comparativo (Dijkstra CSR + TSP Voraz) o modo A* + Voraz
    if (routing_mode_ == ROUTING_MODE_DIJKSTRA_VORAZ || routing_mode_ == ROUTING_MODE_ASTAR_VORAZ) {
        const IAceleradorRuteo* p2p_solver =
            (routing_mode_ == ROUTING_MODE_ASTAR_VORAZ) ? accel_.get() : &dijkstra_accel_;
        std::vector<bool> visitado(deliveries.size(), false);
        ProjectedStop actual = origin;
        for (std::size_t paso = 0; paso < deliveries.size(); ++paso) {
            std::vector<ProjectedStop> pendientes;
            std::vector<std::size_t> orig_indices;
            for (std::size_t j = 0; j < deliveries.size(); ++j) {
                if (!visitado[j]) {
                    pendientes.push_back(deliveries[j]);
                    orig_indices.push_back(j);
                }
            }
            std::vector<double> costs;
            std::vector<NodeId> exits;
            std::vector<EdgeId> entries;
            dijkstra_accel_.dijkstraOneToMany(
                grafo_, actual, pendientes, mode_mask, optimize_time, ctx_, costs, exits, entries);
            total_expanded += ctx_.last_expanded;

            double best_c = INF_COST;
            int best_k = -1;
            for (std::size_t k = 0; k < pendientes.size(); ++k) {
                if (costs[k] < best_c) {
                    best_c = costs[k];
                    best_k = static_cast<int>(k);
                }
            }
            if (best_k < 0) break;

            const std::size_t j_sel = orig_indices[static_cast<std::size_t>(best_k)];
            PointToPointPath leg;
            if (!p2p_solver->shortestPathOneToOne(
                    grafo_, actual, deliveries[j_sel], mode_mask, optimize_time, leg) ||
                !leg.found) {
                break;
            }
            total_expanded += leg.nodes_expanded;
            visitado[j_sel] = true;
            appendLegToRouteResult(grafo_, actual, deliveries[j_sel], leg, res);
            res.delivery_order.push_back(deliveries[j_sel].stop_id);
            actual = deliveries[j_sel];
        }
        for (std::size_t j = 0; j < deliveries.size(); ++j) {
            if (!visitado[j]) res.unreachable.push_back(deliveries[j].stop_id);
        }
        const auto t1 = std::chrono::steady_clock::now();
        res.stats.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        res.stats.nodes_expanded = total_expanded;
        return res;
    }

    // Modo AUTO_FASE3 / CCH_FASE4:
    const bool use_cch = (routing_mode_ == ROUTING_MODE_CCH_FASE4);
    const IAceleradorRuteo* leg_solver = use_cch ? static_cast<const IAceleradorRuteo*>(cch_accel_.get()) : accel_.get();

    //  - 1 parada: consulta directa 1->1 sin Dijkstra previo
    if (deliveries.size() == 1) {
        PointToPointPath leg;
        if (leg_solver->shortestPathOneToOne(grafo_, origin, deliveries[0], mode_mask, optimize_time, leg) && leg.found) {
            total_expanded = leg.nodes_expanded;
            appendLegToRouteResult(grafo_, origin, deliveries[0], leg, res);
            res.delivery_order.push_back(deliveries[0].stop_id);
        } else {
            total_expanded = leg.nodes_expanded;
            res.unreachable.push_back(deliveries[0].stop_id);
        }
        res.stats.solver_code = use_cch ? SOLVER_CCH : SOLVER_ASTAR_BIDIR;
        const auto t1 = std::chrono::steady_clock::now();
        res.stats.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        res.stats.nodes_expanded = total_expanded;
        return res;
    }

    //  - >= 2 paradas: filtrar alcanzables, matriz (M+1)x(M+1) + Held-Karp / SA+2-opt + reconstruccion exacta
    std::vector<double> c0;
    std::vector<NodeId> ex0;
    std::vector<EdgeId> ee0;
    if (use_cch && deliveries.size() <= 20) {
        cch_accel_->ensureCustomized(grafo_, mode_mask, optimize_time);
        c0.assign(deliveries.size(), INF_COST);
        for (std::size_t j = 0; j < deliveries.size(); ++j) {
            PointToPointPath p0;
            if (cch_accel_->shortestPathOneToOne(grafo_, origin, deliveries[j], mode_mask, optimize_time, p0) && p0.found) {
                c0[j] = p0.total_cost;
            }
            total_expanded += p0.nodes_expanded;
        }
    } else {
        dijkstra_accel_.dijkstraOneToMany(grafo_, origin, deliveries, mode_mask, optimize_time, ctx_, c0, ex0, ee0);
        total_expanded += ctx_.last_expanded;
    }

    std::vector<std::size_t> reach_idx;
    std::vector<ProjectedStop> reach_stops;
    std::vector<bool> unreach_flag(deliveries.size(), false);
    for (std::size_t j = 0; j < deliveries.size(); ++j) {
        if (std::isfinite(c0[j])) {
            reach_idx.push_back(j);
            reach_stops.push_back(deliveries[j]);
        } else {
            unreach_flag[j] = true;
        }
    }

    const std::size_t m = reach_stops.size();
    if (m == 1) {
        PointToPointPath leg;
        if (leg_solver->shortestPathOneToOne(grafo_, origin, reach_stops[0], mode_mask, optimize_time, leg) && leg.found) {
            total_expanded += leg.nodes_expanded;
            appendLegToRouteResult(grafo_, origin, reach_stops[0], leg, res);
            res.delivery_order.push_back(reach_stops[0].stop_id);
        } else {
            unreach_flag[reach_idx[0]] = true;
        }
        res.stats.solver_code = use_cch ? SOLVER_CCH : SOLVER_ASTAR_BIDIR;
    } else if (m >= 2) {
        std::vector<std::vector<double>> dist_mat(m + 1, std::vector<double>(m + 1, INF_COST));
        dist_mat[0][0] = 0.0;
        for (std::size_t j = 0; j < m; ++j) dist_mat[0][j + 1] = c0[reach_idx[j]];

        if (use_cch && m <= 20) {
            for (std::size_t i = 0; i < m; ++i) {
                dist_mat[i + 1][i + 1] = 0.0;
                for (std::size_t j = 0; j < m; ++j) {
                    if (i == j) continue;
                    PointToPointPath pij;
                    if (cch_accel_->shortestPathOneToOne(grafo_, reach_stops[i], reach_stops[j], mode_mask, optimize_time, pij) && pij.found) {
                        dist_mat[i + 1][j + 1] = pij.total_cost;
                    }
                    total_expanded += pij.nodes_expanded;
                }
            }
        } else {
            std::vector<double> ci;
            std::vector<NodeId> exi;
            std::vector<EdgeId> eei;
            for (std::size_t i = 0; i < m; ++i) {
                dijkstra_accel_.dijkstraOneToMany(
                    grafo_, reach_stops[i], reach_stops, mode_mask, optimize_time, ctx_, ci, exi, eei);
                total_expanded += ctx_.last_expanded;
                dist_mat[i + 1][i + 1] = 0.0;
                for (std::size_t j = 0; j < m; ++j) {
                    if (i != j) dist_mat[i + 1][j + 1] = ci[j];
                }
            }
        }

        const TspOutput tsp = TspSolver::solve(dist_mat);
        if (use_cch) {
            res.stats.solver_code = (tsp.algorithm_code == SOLVER_ASTAR_SA_2OPT)
                ? SOLVER_CCH_SA_2OPT
                : SOLVER_CCH_HELD_KARP;
        } else {
            res.stats.solver_code = tsp.algorithm_code;
        }

        for (std::size_t uidx : tsp.unreachable_indices) {
            if (uidx >= 1 && uidx <= m) unreach_flag[reach_idx[uidx - 1]] = true;
        }

        ProjectedStop actual = origin;
        for (std::size_t k = 0; k < tsp.order.size(); ++k) {
            const std::size_t r_pos = tsp.order[k] - 1;
            const ProjectedStop& nxt = reach_stops[r_pos];
            PointToPointPath leg;
            if (!leg_solver->shortestPathOneToOne(grafo_, actual, nxt, mode_mask, optimize_time, leg) || !leg.found) {
                for (std::size_t rem = k; rem < tsp.order.size(); ++rem) {
                    unreach_flag[reach_idx[tsp.order[rem] - 1]] = true;
                }
                break;
            }
            total_expanded += leg.nodes_expanded;
            appendLegToRouteResult(grafo_, actual, nxt, leg, res);
            res.delivery_order.push_back(nxt.stop_id);
            actual = nxt;
        }
    }

    for (std::size_t j = 0; j < deliveries.size(); ++j) {
        if (unreach_flag[j]) res.unreachable.push_back(deliveries[j].stop_id);
    }

    const auto t1 = std::chrono::steady_clock::now();
    res.stats.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    res.stats.nodes_expanded = total_expanded;
    return res;
}

CchStats RoutingEngine::prepararCch(std::uint8_t mode_mask, bool optimize_time) {
    cch_accel_->ensureCustomized(grafo_, mode_mask, optimize_time);
    return cch_accel_->stats();
}

CchStats RoutingEngine::estadisticasCch() const {
    return cch_accel_->stats();
}

MstResult RoutingEngine::calcularMstSector(const MstOptions& opts) const {
    return MstSolver::solve(grafo_, opts);
}

EnergyRouteResult RoutingEngine::calcularRutaEnergeticaBellmanFord(const ProjectedStop& origin,
                                                                   const ProjectedStop& target,
                                                                   std::uint8_t mode_mask,
                                                                   const EnergyModelParams& params) const {
    return BellmanFordEnergySolver::solve(grafo_, origin, target, mode_mask, params);
}

PavingBudgetResult RoutingEngine::optimizarPresupuestoAsfaltado(double min_lat,
                                                                 double min_lon,
                                                                 double max_lat,
                                                                 double max_lon,
                                                                 double budget_soles,
                                                                 std::uint32_t max_projects) const {
    return MunicipalAnalytics::optimizePavingBudget(
        grafo_, min_lat, min_lon, max_lat, max_lon, budget_soles, max_projects);
}

void RoutingEngine::calcularDijkstraLegacy(std::int32_t inicio_ext,
                                           const std::vector<std::int32_t>& objetivos_ext,
                                           std::uint8_t mode_mask,
                                           std::unordered_map<int, double>& out_dist,
                                           std::unordered_map<int, int>& out_padres) {
    out_dist.clear();
    out_padres.clear();
    const NodeId s = grafo_.nodoDeExterno(inicio_ext);
    if (s == INVALID_NODE || !grafo_.nodoVivo(s) || grafo_.isNodeBlocked(s)) return;

    const std::size_t N = grafo_.numNodes();
    ctx_.reset(N);

    std::vector<NodeId> watch;
    for (std::int32_t oe : objetivos_ext) {
        const NodeId on = grafo_.nodoDeExterno(oe);
        if (on != INVALID_NODE && on != s && grafo_.nodoVivo(on) && !grafo_.isNodeBlocked(on)) {
            watch.push_back(on);
        }
    }
    std::sort(watch.begin(), watch.end());
    watch.erase(std::unique(watch.begin(), watch.end()), watch.end());
    std::size_t rem = watch.size();

    ctx_.setDist(s, 0.0f, INVALID_NODE, INVALID_EDGE);
    ctx_.heapPush(0.0f, s);

    while (!ctx_.heap.empty()) {
        const auto [d_cur, u] = ctx_.heapPop();
        if (d_cur > ctx_.getDist(u)) continue;
        ++ctx_.last_expanded;

        if (!watch.empty() && std::binary_search(watch.begin(), watch.end(), u)) {
            if (--rem == 0) break;
        }

        grafo_.forEachOutgoing(u, [&](const EdgeCSR& ed) {
            if ((ed.flags & mode_mask) != 0) return;
            if (grafo_.isEdgeBlocked(ed.base_edge_id) || grafo_.isNodeBlocked(ed.target)) return;
            const float nd = d_cur + ed.distance_m;
            if (nd < ctx_.getDist(ed.target)) {
                ctx_.setDist(ed.target, nd, u, ed.base_edge_id);
                ctx_.heapPush(nd, ed.target);
            }
        });
    }

    for (NodeId i = 0; i < N; ++i) {
        if (!grafo_.nodoVivo(i)) continue;
        const std::int32_t ext = grafo_.externoDeNodo(i);
        if (ctx_.visited(i)) {
            out_dist[ext] = ctx_.dist[i];
            if (ctx_.parent[i] != INVALID_NODE) {
                out_padres[ext] = grafo_.externoDeNodo(ctx_.parent[i]);
            }
        } else if (objetivos_ext.empty()) {
            out_dist[ext] = INF_COST;
        }
    }
}

namespace {

void append_json_escaped(std::string& out, std::string_view sv) {
    out.push_back('"');
    for (unsigned char c : sv) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) out.push_back(' ');
                else out.push_back(static_cast<char>(c));
                break;
        }
    }
    out.push_back('"');
}

void append_coord_pair(std::ostringstream& os, double lat, double lon) {
    os << '[' << lon << ',' << lat << ']';
}

struct Vec2D {
    double x = 0.0;
    double y = 0.0;
};

double cross2d(const Vec2D& o, const Vec2D& a, const Vec2D& b) {
    return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
}

std::vector<Vec2D> convex_hull(std::vector<Vec2D> pts) {
    if (pts.size() <= 1) return pts;
    std::sort(pts.begin(), pts.end(), [](const Vec2D& a, const Vec2D& b) {
        if (std::abs(a.x - b.x) > 1e-9) return a.x < b.x;
        return a.y < b.y;
    });
    pts.erase(std::unique(pts.begin(), pts.end(), [](const Vec2D& a, const Vec2D& b) {
        return std::hypot(a.x - b.x, a.y - b.y) < 0.05;
    }), pts.end());
    if (pts.size() <= 2) return pts;

    std::vector<Vec2D> hull(pts.size() * 2);
    std::size_t k = 0;
    for (const auto& p : pts) {
        while (k >= 2 && cross2d(hull[k - 2], hull[k - 1], p) <= 0.0) --k;
        hull[k++] = p;
    }
    const std::size_t t = k + 1;
    for (std::size_t i = pts.size() - 1; i-- > 0;) {
        while (k >= t && cross2d(hull[k - 2], hull[k - 1], pts[i]) <= 0.0) --k;
        hull[k++] = pts[i];
    }
    if (k > 1) hull.resize(k - 1);
    else hull.resize(k);
    return hull;
}

}  // namespace

void RoutingEngine::ensureSearchIndexUpToDate() {
    const std::uint64_t ver = grafo_.deltaVersion();
    if (search_version_ == ver) return;
    search_index_.rebuild(grafo_);
    search_version_ = ver;
}

bool RoutingEngine::existeCodigoCatastralBloom(const std::string& cod_cat) {
    ensureSearchIndexUpToDate();
    return search_index_.mightContainCadastreCode(cod_cat);
}

std::vector<SearchItem> RoutingEngine::buscarPrefijo(const std::string& query, std::uint8_t kind_mask, std::size_t limit) {
    ensureSearchIndexUpToDate();
    return search_index_.searchPrefix(query, kind_mask, limit);
}

bool RoutingEngine::centroJiron(const std::string& jiron, double& lat, double& lon, std::uint32_t& edge_count) {
    ensureSearchIndexUpToDate();
    return search_index_.centroJiron(jiron, lat, lon, edge_count);
}

SearchStats RoutingEngine::estadisticasBusqueda() {
    ensureSearchIndexUpToDate();
    return search_index_.stats();
}

std::string RoutingEngine::exportarBloqueosGeoJson() const {
    std::ostringstream os;
    os.precision(6);
    os << std::fixed << "{\"type\":\"FeatureCollection\",\"features\":[";
    bool first = true;

    auto emit_line = [&](EdgeId eid) {
        std::vector<double> la, lo;
        grafo_.edgeGeometry(eid, la, lo);
        if (la.size() < 2) return;
        const EdgeInfo info = grafo_.edgeInfo(eid);
        if (!first) os << ',';
        first = false;
        std::string jiron_esc;
        append_json_escaped(jiron_esc, grafo_.pool().get(info.name));
        os << "{\"type\":\"Feature\",\"properties\":{\"kind\":\"blocked_edge\",\"edge_id\":" << eid
           << ",\"u\":" << grafo_.externoDeNodo(info.u) << ",\"v\":" << grafo_.externoDeNodo(info.v)
           << ",\"jiron\":" << jiron_esc << ",\"metros\":" << info.distance_m
           << "},\"geometry\":{\"type\":\"LineString\",\"coordinates\":[";
        for (std::size_t i = 0; i < la.size(); ++i) {
            if (i > 0) os << ',';
            append_coord_pair(os, la[i], lo[i]);
        }
        os << "]}}";
    };

    const EdgeId total_e = grafo_.totalEdgeIds();
    for (EdgeId eid = 0; eid < total_e; ++eid) {
        if (!grafo_.edgeUsable(eid)) continue;
        const EdgeInfo info = grafo_.edgeInfo(eid);
        const bool bloq = grafo_.isEdgeBlocked(eid) || grafo_.isNodeBlocked(info.u) || grafo_.isNodeBlocked(info.v);
        if (bloq) emit_line(eid);
    }

    const NodeId total_n = grafo_.numNodes();
    for (NodeId nid = 0; nid < total_n; ++nid) {
        if (!grafo_.nodoVivo(nid) || !grafo_.isNodeBlocked(nid)) continue;
        double la = 0.0, lo = 0.0;
        if (!grafo_.coordNodo(nid, la, lo)) continue;
        if (!first) os << ',';
        first = false;
        std::string nom_esc;
        append_json_escaped(nom_esc, grafo_.nombreNodo(nid));
        os << "{\"type\":\"Feature\",\"properties\":{\"kind\":\"blocked_node\",\"id\":"
           << grafo_.externoDeNodo(nid) << ",\"nombre\":" << nom_esc
           << "},\"geometry\":{\"type\":\"Point\",\"coordinates\":";
        append_coord_pair(os, la, lo);
        os << "}}";
    }

    os << "]}";
    return os.str();
}

std::string RoutingEngine::exportarCatastroGeoJson() const {
    std::ostringstream os;
    os.precision(6);
    os << std::fixed << "{\"type\":\"FeatureCollection\",\"features\":[";
    bool first = true;

    const EdgeId total_e = grafo_.totalEdgeIds();
    for (EdgeId eid = grafo_.baseEdgeCount(); eid < total_e; ++eid) {
        if (!grafo_.edgeUsable(eid)) continue;
        const EdgeInfo info = grafo_.edgeInfo(eid);
        const bool es_cat = (info.flags_uv & EDGE_FLAG_CATASTRO) != 0 || (info.flags_uv & EDGE_FLAG_MANUAL) != 0;
        if (!es_cat) continue;
        std::vector<double> la, lo;
        grafo_.edgeGeometry(eid, la, lo);
        if (la.size() < 2) continue;
        if (!first) os << ',';
        first = false;
        std::string jiron_esc, cc_esc;
        append_json_escaped(jiron_esc, grafo_.pool().get(info.name));
        append_json_escaped(cc_esc, grafo_.edgeCodCat(eid));
        const bool manual = (info.flags_uv & EDGE_FLAG_MANUAL) != 0;
        const bool blocked = grafo_.isEdgeBlocked(eid) || grafo_.isNodeBlocked(info.u) || grafo_.isNodeBlocked(info.v);
        os << "{\"type\":\"Feature\",\"properties\":{\"edge_id\":" << eid
           << ",\"u\":" << grafo_.externoDeNodo(info.u) << ",\"v\":" << grafo_.externoDeNodo(info.v)
           << ",\"jiron\":" << jiron_esc << ",\"cod_cat\":" << cc_esc
           << ",\"manual\":" << (manual ? "true" : "false")
           << ",\"blocked\":" << (blocked ? "true" : "false")
           << ",\"metros\":" << info.distance_m
           << "},\"geometry\":{\"type\":\"LineString\",\"coordinates\":[";
        for (std::size_t i = 0; i < la.size(); ++i) {
            if (i > 0) os << ',';
            append_coord_pair(os, la[i], lo[i]);
        }
        os << "]}}";
    }

    os << "]}";
    return os.str();
}

std::string RoutingEngine::exportarMascaraCatastroGeoJson(double buffer_m) const {
    std::vector<double> lats, lons;
    const EdgeId total_e = grafo_.totalEdgeIds();
    for (EdgeId eid = grafo_.baseEdgeCount(); eid < total_e; ++eid) {
        if (!grafo_.edgeUsable(eid)) continue;
        const EdgeInfo info = grafo_.edgeInfo(eid);
        if ((info.flags_uv & EDGE_FLAG_CATASTRO) == 0 || (info.flags_uv & EDGE_FLAG_MANUAL) != 0) continue;
        std::vector<double> la, lo;
        grafo_.edgeGeometry(eid, la, lo);
        for (std::size_t i = 0; i < la.size(); ++i) {
            lats.push_back(la[i]);
            lons.push_back(lo[i]);
        }
    }
    if (lats.size() < 2) return {};

    double sum_lat = 0.0, sum_lon = 0.0;
    for (std::size_t i = 0; i < lats.size(); ++i) {
        sum_lat += lats[i];
        sum_lon += lons[i];
    }
    const double lat0 = sum_lat / static_cast<double>(lats.size());
    const double lon0 = sum_lon / static_cast<double>(lons.size());
    const ProyectorLocal pr(lat0, lon0);

    std::vector<Vec2D> pts;
    pts.reserve(lats.size() * 4);
    const double b = std::max(5.0, buffer_m);
    for (std::size_t i = 0; i < lats.size(); ++i) {
        double x = 0.0, y = 0.0;
        pr.a_xy(lats[i], lons[i], x, y);
        pts.push_back({x - b, y - b});
        pts.push_back({x + b, y - b});
        pts.push_back({x + b, y + b});
        pts.push_back({x - b, y + b});
    }

    const std::vector<Vec2D> hull = convex_hull(std::move(pts));
    if (hull.size() < 3) return {};

    std::ostringstream os;
    os.precision(6);
    os << std::fixed << "{\"type\":\"Polygon\",\"coordinates\":[[";
    for (std::size_t i = 0; i < hull.size(); ++i) {
        double la = 0.0, lo = 0.0;
        pr.a_latlon(hull[i].x, hull[i].y, la, lo);
        if (i > 0) os << ',';
        append_coord_pair(os, la, lo);
    }
    double la0 = 0.0, lo0 = 0.0;
    pr.a_latlon(hull.front().x, hull.front().y, la0, lo0);
    os << ',';
    append_coord_pair(os, la0, lo0);
    os << "]]}";
    return os.str();
}

std::string RoutingEngine::exportarMallaBboxGeoJson(double min_lat,
                                                   double min_lon,
                                                   double max_lat,
                                                   double max_lon,
                                                   std::uint32_t max_items,
                                                   bool como_nodos) const {
    const std::uint32_t lim = std::max<std::uint32_t>(1, std::min<std::uint32_t>(max_items, 2500));
    std::ostringstream os;
    os.precision(6);
    os << std::fixed << "{\"type\":\"FeatureCollection\",\"features\":[";
    bool first = true;

    if (como_nodos) {
        std::uint32_t count = 0;
        const NodeId n = grafo_.numNodes();
        for (NodeId nid = 0; nid < n && count < lim; ++nid) {
            if (!grafo_.nodoVivo(nid)) continue;
            double la = 0.0, lo = 0.0;
            if (!grafo_.coordNodo(nid, la, lo)) continue;
            if (la < min_lat || la > max_lat || lo < min_lon || lo > max_lon) continue;
            if (!first) os << ',';
            first = false;
            const bool bloq = grafo_.isNodeBlocked(nid);
            const bool named = !grafo_.nombreNodo(nid).empty();
            os << "{\"type\":\"Feature\",\"properties\":{\"id\":" << grafo_.externoDeNodo(nid)
               << ",\"blocked\":" << (bloq ? 1 : 0) << ",\"poi\":" << (named ? 1 : 0)
               << "},\"geometry\":{\"type\":\"Point\",\"coordinates\":";
            append_coord_pair(os, la, lo);
            os << "}}";
            ++count;
        }
    } else {
        std::uint32_t count = 0;
        const EdgeId total_e = grafo_.totalEdgeIds();
        for (EdgeId eid = 0; eid < total_e && count < lim; ++eid) {
            if (!grafo_.edgeUsable(eid)) continue;
            const EdgeInfo info = grafo_.edgeInfo(eid);
            double ula = 0.0, ulo = 0.0, vla = 0.0, vlo = 0.0;
            if (!grafo_.coordNodo(info.u, ula, ulo) || !grafo_.coordNodo(info.v, vla, vlo)) continue;
            const double el_min = std::min(ula, vla), el_max = std::max(ula, vla);
            const double eo_min = std::min(ulo, vlo), eo_max = std::max(ulo, vlo);
            if (el_max < min_lat || el_min > max_lat || eo_max < min_lon || eo_min > max_lon) continue;
            std::vector<double> la, lo;
            grafo_.edgeGeometry(eid, la, lo);
            if (la.size() < 2) continue;
            if (!first) os << ',';
            first = false;
            os << "{\"type\":\"Feature\",\"properties\":{\"edge_id\":" << eid
               << "},\"geometry\":{\"type\":\"LineString\",\"coordinates\":[";
            for (std::size_t i = 0; i < la.size(); ++i) {
                if (i > 0) os << ',';
                append_coord_pair(os, la[i], lo[i]);
            }
            os << "]}}";
            ++count;
        }
    }

    os << "]}";
    return os.str();
}

}  // namespace routing_core
