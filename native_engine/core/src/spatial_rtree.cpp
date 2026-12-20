#include "routing_core/spatial_rtree.hpp"

#include <algorithm>
#include <cmath>
#include <queue>

namespace routing_core {

void FlatRTree::clear() {
    nodes_.clear();
    leaf_items_.clear();
    dynamic_edges_.clear();
    root_idx_ = INVALID_NODE;
    base_indexed_count_ = 0;
    built_version_ = 0;
}

BBoxF FlatRTree::computeEdgeBBox(const GrafoVialCSR& g, EdgeId eid) {
    std::vector<double> lats, lons;
    g.edgeGeometry(eid, lats, lons);
    if (lats.empty()) {
        const EdgeInfo info = g.edgeInfo(eid);
        double la1 = 0, lo1 = 0, la2 = 0, lo2 = 0;
        const bool ok1 = g.coordNodo(info.u, la1, lo1);
        const bool ok2 = g.coordNodo(info.v, la2, lo2);
        if (ok1 && ok2) {
            lats = {la1, la2};
            lons = {lo1, lo2};
        }
    }
    BBoxF b{90.0f, 180.0f, -90.0f, -180.0f};
    if (lats.empty()) {
        return BBoxF{0.0f, 0.0f, 0.0f, 0.0f};
    }
    for (std::size_t i = 0; i < lats.size(); ++i) {
        const float la = static_cast<float>(lats[i]);
        const float lo = static_cast<float>(lons[i]);
        b.min_lat = std::min(b.min_lat, la);
        b.max_lat = std::max(b.max_lat, la);
        b.min_lon = std::min(b.min_lon, lo);
        b.max_lon = std::max(b.max_lon, lo);
    }
    return b;
}

double FlatRTree::pointToBBoxLowerBoundM(double lat, double lon, const BBoxF& b) {
    const double clamp_lat = std::clamp(lat, static_cast<double>(b.min_lat), static_cast<double>(b.max_lat));
    const double clamp_lon = std::clamp(lon, static_cast<double>(b.min_lon), static_cast<double>(b.max_lon));
    if (clamp_lat == lat && clamp_lon == lon) return 0.0;
    const double kx = M_POR_GRADO_LAT * std::cos(deg2rad(lat));
    const double dx = (lon - clamp_lon) * kx;
    const double dy = (lat - clamp_lat) * M_POR_GRADO_LAT;
    return std::hypot(dx, dy);
}

void FlatRTree::ensureUpToDate(const GrafoVialCSR& g) const {
    if (built_version_ == g.deltaVersion()) return;
    if (base_indexed_count_ != g.baseEdgeCount() || built_version_ == 0) {
        rebuildAll(g);
    } else {
        // Solo actualizar lista dinamica sin reconstruir el R-Tree base de millones de aristas.
        dynamic_edges_.clear();
        const std::uint32_t total = g.totalEdgeIds();
        for (EdgeId e = g.baseEdgeCount(); e < total; ++e) {
            if (g.edgeUsable(e)) dynamic_edges_.push_back(e);
        }
        built_version_ = g.deltaVersion();
    }
}

void FlatRTree::rebuildBase(const GrafoVialCSR& g) {
    built_version_ = 0;
    rebuildAll(g);
}

void FlatRTree::rebuildAll(const GrafoVialCSR& g) const {
    nodes_.clear();
    leaf_items_.clear();
    dynamic_edges_.clear();
    root_idx_ = INVALID_NODE;
    base_indexed_count_ = g.baseEdgeCount();

    const std::uint32_t total = g.totalEdgeIds();
    leaf_items_.reserve(g.baseEdgeCount());
    for (EdgeId e = 0; e < g.baseEdgeCount(); ++e) {
        const EdgeInfo info = g.edgeInfo(e);
        if (!g.tieneCoord(info.u) || !g.tieneCoord(info.v)) continue;
        leaf_items_.push_back(LeafItem{computeEdgeBBox(g, e), e});
    }
    for (EdgeId e = g.baseEdgeCount(); e < total; ++e) {
        if (g.edgeUsable(e)) dynamic_edges_.push_back(e);
    }

    if (leaf_items_.empty()) {
        built_version_ = g.deltaVersion();
        return;
    }

    // Bulk-load STR (Sort-Tile-Recursive)
    const std::size_t n = leaf_items_.size();
    const std::size_t num_leaves = (n + FANOUT - 1) / FANOUT;
    const std::size_t slices = std::max<std::size_t>(1, static_cast<std::size_t>(std::ceil(std::sqrt(static_cast<double>(num_leaves)))));
    const std::size_t slice_cap = slices * FANOUT;

    std::sort(leaf_items_.begin(), leaf_items_.end(), [](const LeafItem& a, const LeafItem& b) {
        return (a.bbox.min_lon + a.bbox.max_lon) < (b.bbox.min_lon + b.bbox.max_lon);
    });
    for (std::size_t i = 0; i < n; i += slice_cap) {
        const std::size_t end = std::min(n, i + slice_cap);
        std::sort(leaf_items_.begin() + i, leaf_items_.begin() + end, [](const LeafItem& a, const LeafItem& b) {
            return (a.bbox.min_lat + a.bbox.max_lat) < (b.bbox.min_lat + b.bbox.max_lat);
        });
    }

    std::vector<std::uint32_t> level;
    level.reserve(num_leaves);
    for (std::size_t i = 0; i < n; i += FANOUT) {
        const std::size_t end = std::min(n, i + FANOUT);
        RTreeNode node;
        node.is_leaf = true;
        node.child_start = static_cast<std::uint32_t>(i);
        node.count = static_cast<std::uint16_t>(end - i);
        node.bbox = leaf_items_[i].bbox;
        for (std::size_t k = i + 1; k < end; ++k) {
            node.bbox.min_lat = std::min(node.bbox.min_lat, leaf_items_[k].bbox.min_lat);
            node.bbox.min_lon = std::min(node.bbox.min_lon, leaf_items_[k].bbox.min_lon);
            node.bbox.max_lat = std::max(node.bbox.max_lat, leaf_items_[k].bbox.max_lat);
            node.bbox.max_lon = std::max(node.bbox.max_lon, leaf_items_[k].bbox.max_lon);
        }
        level.push_back(static_cast<std::uint32_t>(nodes_.size()));
        nodes_.push_back(node);
    }

    // Construir niveles internos manteniendo orden contiguo de hijos
    std::vector<RTreeNode> ordered_nodes;
    ordered_nodes.swap(nodes_);

    // Mantener indice simple donde cada nivel guarda nodos en vector principal
    std::vector<std::uint32_t> current_indices = level;
    while (current_indices.size() > 1) {
        std::sort(current_indices.begin(), current_indices.end(), [&](std::uint32_t ia, std::uint32_t ib) {
            const BBoxF& a = ordered_nodes[ia].bbox;
            const BBoxF& b = ordered_nodes[ib].bbox;
            return (a.min_lon + a.max_lon) < (b.min_lon + b.max_lon);
        });

        const std::size_t cnt = current_indices.size();
        const std::size_t num_parents = (cnt + FANOUT - 1) / FANOUT;
        const std::size_t p_slices = std::max<std::size_t>(1, static_cast<std::size_t>(std::ceil(std::sqrt(static_cast<double>(num_parents)))));
        const std::size_t p_cap = p_slices * FANOUT;
        for (std::size_t i = 0; i < cnt; i += p_cap) {
            const std::size_t end = std::min(cnt, i + p_cap);
            std::sort(current_indices.begin() + i, current_indices.begin() + end, [&](std::uint32_t ia, std::uint32_t ib) {
                const BBoxF& a = ordered_nodes[ia].bbox;
                const BBoxF& b = ordered_nodes[ib].bbox;
                return (a.min_lat + a.max_lat) < (b.min_lat + b.max_lat);
            });
        }

        // Reempaquetar hijos de cada padre de forma contigua al final de ordered_nodes
        // No se mueven los nodos ya insertados: solo los reordenamos ahora antes de crear padres.
        std::vector<RTreeNode> next_level_children;
        next_level_children.reserve(cnt);
        std::vector<std::uint32_t> new_child_ids(cnt);
        for (std::size_t i = 0; i < cnt; ++i) {
            // Mejor: copiar solo cuando no hay referencias previas? No! Sus hijos apuntan a indices anteriores en ordered_nodes.
            // Por eso no reubicamos nodos ya empujados; almacenamos indices de hijos en child_refs_ si no son contiguos,
            // O solo ordenamos los slots mediante child_start si agrupamos antes.
            (void)i;
        }
        break;
    }

    // Reconstruccion limpia por niveles desde leaves hacia arriba usando nodos contiguos sin mover indices previos:
    nodes_.clear();
    // Nivel 0: hojas ya ordenadas en orden STR
    std::vector<RTreeNode> cur_level;
    cur_level.reserve(num_leaves);
    for (std::size_t i = 0; i < n; i += FANOUT) {
        const std::size_t end = std::min(n, i + FANOUT);
        RTreeNode node;
        node.is_leaf = true;
        node.child_start = static_cast<std::uint32_t>(i);
        node.count = static_cast<std::uint16_t>(end - i);
        node.bbox = leaf_items_[i].bbox;
        for (std::size_t k = i + 1; k < end; ++k) {
            node.bbox.min_lat = std::min(node.bbox.min_lat, leaf_items_[k].bbox.min_lat);
            node.bbox.min_lon = std::min(node.bbox.min_lon, leaf_items_[k].bbox.min_lon);
            node.bbox.max_lat = std::max(node.bbox.max_lat, leaf_items_[k].bbox.max_lat);
            node.bbox.max_lon = std::max(node.bbox.max_lon, leaf_items_[k].bbox.max_lon);
        }
        cur_level.push_back(node);
    }

    while (cur_level.size() > 1) {
        const std::uint32_t base_offset = static_cast<std::uint32_t>(nodes_.size());
        nodes_.insert(nodes_.end(), cur_level.begin(), cur_level.end());

        std::vector<RTreeNode> parents;
        parents.reserve((cur_level.size() + FANOUT - 1) / FANOUT);
        for (std::size_t i = 0; i < cur_level.size(); i += FANOUT) {
            const std::size_t end = std::min(cur_level.size(), i + FANOUT);
            RTreeNode p;
            p.is_leaf = false;
            p.child_start = base_offset + static_cast<std::uint32_t>(i);
            p.count = static_cast<std::uint16_t>(end - i);
            p.bbox = cur_level[i].bbox;
            for (std::size_t k = i + 1; k < end; ++k) {
                p.bbox.min_lat = std::min(p.bbox.min_lat, cur_level[k].bbox.min_lat);
                p.bbox.min_lon = std::min(p.bbox.min_lon, cur_level[k].bbox.min_lon);
                p.bbox.max_lat = std::max(p.bbox.max_lat, cur_level[k].bbox.max_lat);
                p.bbox.max_lon = std::max(p.bbox.max_lon, cur_level[k].bbox.max_lon);
            }
            parents.push_back(p);
        }
        cur_level = std::move(parents);
    }

    root_idx_ = static_cast<std::uint32_t>(nodes_.size());
    nodes_.push_back(cur_level.front());
    built_version_ = g.deltaVersion();
}

void FlatRTree::evaluateEdge(const GrafoVialCSR& g,
                             EdgeId eid,
                             double lat,
                             double lon,
                             double heading_deg,
                             std::uint8_t mode_mask,
                             bool require_main_scc,
                             double& best_score,
                             SnapResult& best) const {
    if (!g.edgeUsable(eid)) return;
    if (require_main_scc && !g.isEdgeInMainScc(eid)) return;
    const EdgeInfo info = g.edgeInfo(eid);

    const bool uv_ok = ((info.flags_uv & mode_mask) == 0);
    const bool vu_ok = ((info.flags_vu & mode_mask) == 0);
    if (!uv_ok && !vu_ok) return;

    std::vector<double> lats, lons;
    g.edgeGeometry(eid, lats, lons);
    if (lats.size() < 2) return;

    const ProyectorLocal pr(lat, lon);
    double px = 0, py = 0;
    pr.a_xy(lat, lon, px, py);

    double best_d = 1e18;
    double best_t_seg = 0.0;
    std::size_t best_seg = 0;
    double best_proj_lat = lats[0], best_proj_lon = lons[0];
    std::vector<double> seg_lens(lats.size() - 1, 0.0);
    double total_len = 0.0;

    for (std::size_t i = 0; i + 1 < lats.size(); ++i) {
        double ax, ay, bx, by;
        pr.a_xy(lats[i], lons[i], ax, ay);
        pr.a_xy(lats[i + 1], lons[i + 1], bx, by);
        const double slen = std::hypot(bx - ax, by - ay);
        seg_lens[i] = slen;
        total_len += slen;

        double t_seg = 0.0;
        const double d = proyectar_en_segmento(px, py, ax, ay, bx, by, t_seg);
        if (d < best_d) {
            best_d = d;
            best_seg = i;
            best_t_seg = t_seg;
            const double rx = ax + t_seg * (bx - ax);
            const double ry = ay + t_seg * (by - ay);
            pr.a_latlon(rx, ry, best_proj_lat, best_proj_lon);
        }
    }

    double score = best_d;
    if (heading_deg >= 0.0 && heading_deg <= 360.0) {
        double ax, ay, bx, by;
        pr.a_xy(lats[best_seg], lons[best_seg], ax, ay);
        pr.a_xy(lats[best_seg + 1], lons[best_seg + 1], bx, by);
        const double edge_az = std::atan2(bx - ax, by - ay) * 180.0 / PI;
        const double norm_az = std::fmod(edge_az + 360.0, 360.0);
        double diff_uv = std::abs(norm_az - heading_deg);
        if (diff_uv > 180.0) diff_uv = 360.0 - diff_uv;

        double min_ang_diff = 180.0;
        if (uv_ok) min_ang_diff = std::min(min_ang_diff, diff_uv);
        if (vu_ok) {
            const double rev_az = std::fmod(norm_az + 180.0, 360.0);
            double diff_vu = std::abs(rev_az - heading_deg);
            if (diff_vu > 180.0) diff_vu = 360.0 - diff_vu;
            min_ang_diff = std::min(min_ang_diff, diff_vu);
        }
        // Penalizacion suave por discrepancia angular (max +25 m)
        score += 12.5 * (1.0 - std::cos(deg2rad(min_ang_diff)));
    }

    if (score < best_score) {
        double acc = 0.0;
        for (std::size_t i = 0; i < best_seg; ++i) acc += seg_lens[i];
        acc += seg_lens[best_seg] * best_t_seg;
        const double frac = total_len > 1e-9 ? std::clamp(acc / total_len, 0.0, 1.0) : 0.0;

        best_score = score;
        best.found = true;
        best.edge_id = eid;
        best.u_ext = g.externoDeNodo(info.u);
        best.v_ext = g.externoDeNodo(info.v);
        best.fraction_t = frac;
        best.proj_lat = best_proj_lat;
        best.proj_lon = best_proj_lon;
        best.dist_m = best_d;
        best.flags = info.flags_uv;
        best.is_blocked = g.isEdgeBlocked(eid) || g.isNodeBlocked(info.u) || g.isNodeBlocked(info.v);
    }
}

SnapResult FlatRTree::mapMatchPass(const GrafoVialCSR& g,
                                   double lat,
                                   double lon,
                                   double heading_deg,
                                   double max_meters,
                                   std::uint8_t mode_mask,
                                   bool require_main_scc) const {
    SnapResult best;
    double best_score = max_meters + 25.0; // margen para penalizacion de heading, luego filtramos dist_m <= max_meters

    if (root_idx_ != INVALID_NODE && !nodes_.empty()) {
        struct QItem {
            double lb;
            std::uint32_t idx;
            bool is_leaf_item;
            bool operator>(const QItem& o) const { return lb > o.lb; }
        };
        std::priority_queue<QItem, std::vector<QItem>, std::greater<QItem>> pq;
        const double root_lb = pointToBBoxLowerBoundM(lat, lon, nodes_[root_idx_].bbox);
        if (root_lb <= max_meters) {
            pq.push({root_lb, root_idx_, false});
        }

        while (!pq.empty()) {
            const auto [lb, idx, is_leaf_item] = pq.top();
            pq.pop();
            if (lb > best_score || lb > max_meters) break;

            if (is_leaf_item) {
                evaluateEdge(g, leaf_items_[idx].edge_id, lat, lon, heading_deg, mode_mask, require_main_scc, best_score, best);
                continue;
            }

            const RTreeNode& node = nodes_[idx];
            if (node.is_leaf) {
                for (std::uint16_t k = 0; k < node.count; ++k) {
                    const std::uint32_t item_idx = node.child_start + k;
                    const double ilb = pointToBBoxLowerBoundM(lat, lon, leaf_items_[item_idx].bbox);
                    if (ilb <= best_score && ilb <= max_meters) {
                        pq.push({ilb, item_idx, true});
                    }
                }
            } else {
                for (std::uint16_t k = 0; k < node.count; ++k) {
                    const std::uint32_t c_idx = node.child_start + k;
                    const double clb = pointToBBoxLowerBoundM(lat, lon, nodes_[c_idx].bbox);
                    if (clb <= best_score && clb <= max_meters) {
                        pq.push({clb, c_idx, false});
                    }
                }
            }
        }
    }

    // Evaluar aristas del DeltaOverlay (catastro / manuales)
    for (EdgeId eid : dynamic_edges_) {
        const BBoxF b = computeEdgeBBox(g, eid);
        const double lb = pointToBBoxLowerBoundM(lat, lon, b);
        if (lb <= best_score && lb <= max_meters) {
            evaluateEdge(g, eid, lat, lon, heading_deg, mode_mask, require_main_scc, best_score, best);
        }
    }

    if (best.found && best.dist_m > max_meters) {
        return SnapResult{};
    }
    return best;
}

SnapResult FlatRTree::mapMatch(const GrafoVialCSR& g,
                               double lat,
                               double lon,
                               double heading_deg,
                               double max_meters,
                               std::uint8_t mode_mask) const {
    ensureUpToDate(g);
    if (mode_mask != 0 && g.hasMainVehicularScc()) {
        SnapResult res = mapMatchPass(g, lat, lon, heading_deg, max_meters, mode_mask, true);
        if (res.found) return res;
        return mapMatchPass(g, lat, lon, heading_deg, max_meters, mode_mask, false);
    }
    return mapMatchPass(g, lat, lon, heading_deg, max_meters, mode_mask, false);
}

void FlatRTree::queryBox(const GrafoVialCSR& g,
                         double min_lat,
                         double min_lon,
                         double max_lat,
                         double max_lon,
                         std::vector<EdgeId>& out_edges) const {
    ensureUpToDate(g);
    out_edges.clear();
    auto intersects = [&](const BBoxF& b) {
        return !(b.max_lat < min_lat || b.min_lat > max_lat || b.max_lon < min_lon || b.min_lon > max_lon);
    };

    if (root_idx_ != INVALID_NODE && !nodes_.empty()) {
        std::vector<std::uint32_t> stack;
        stack.reserve(128);
        if (intersects(nodes_[root_idx_].bbox)) stack.push_back(root_idx_);

        while (!stack.empty()) {
            const std::uint32_t idx = stack.back();
            stack.pop_back();
            const RTreeNode& node = nodes_[idx];
            if (node.is_leaf) {
                for (std::uint16_t k = 0; k < node.count; ++k) {
                    const LeafItem& item = leaf_items_[node.child_start + k];
                    if (intersects(item.bbox) && g.edgeUsable(item.edge_id)) {
                        out_edges.push_back(item.edge_id);
                    }
                }
            } else {
                for (std::uint16_t k = 0; k < node.count; ++k) {
                    const std::uint32_t c = node.child_start + k;
                    if (intersects(nodes_[c].bbox)) stack.push_back(c);
                }
            }
        }
    }

    for (EdgeId eid : dynamic_edges_) {
        if (intersects(computeEdgeBBox(g, eid))) out_edges.push_back(eid);
    }
}

}  // namespace routing_core
