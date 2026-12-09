#include "routing_core/mst_solver.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <numeric>
#include <queue>
#include <sstream>
#include <unordered_map>

namespace routing_core {

namespace {

struct CandidateEdge {
    EdgeId edge_id = INVALID_EDGE;
    NodeId u_glob = INVALID_NODE;
    NodeId v_glob = INVALID_NODE;
    std::uint32_t u_sub = 0;
    std::uint32_t v_sub = 0;
    double length_m = 0.0;
    double center_dist2 = 0.0;
};

class UnionFind {
public:
    explicit UnionFind(std::size_t n) : parent_(n), rank_(n, 0) {
        std::iota(parent_.begin(), parent_.end(), std::uint32_t{0});
    }

    std::uint32_t find(std::uint32_t x) {
        std::uint32_t r = x;
        while (parent_[r] != r) r = parent_[r];
        while (parent_[x] != r) {
            const std::uint32_t nxt = parent_[x];
            parent_[x] = r;
            x = nxt;
        }
        return r;
    }

    bool unite(std::uint32_t a, std::uint32_t b) {
        a = find(a);
        b = find(b);
        if (a == b) return false;
        if (rank_[a] < rank_[b]) std::swap(a, b);
        parent_[b] = a;
        if (rank_[a] == rank_[b]) ++rank_[a];
        return true;
    }

private:
    std::vector<std::uint32_t> parent_;
    std::vector<std::uint8_t> rank_;
};

void append_json_str(std::string& out, std::string_view sv) {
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

}  // namespace

MstResult MstSolver::solve(const GrafoVialCSR& g, const MstOptions& opts) {
    const auto t0 = std::chrono::steady_clock::now();
    MstResult res;
    res.algorithm_code = opts.use_prim ? 2 : 1;

    const bool use_bbox = (opts.min_lat < opts.max_lat) && (opts.min_lon < opts.max_lon);
    const double clat = 0.5 * (opts.min_lat + opts.max_lat);
    const double clon = 0.5 * (opts.min_lon + opts.max_lon);

    std::vector<CandidateEdge> candidates;
    g.forEachUsableEdge([&](EdgeId eid) {
        if (g.isEdgeBlocked(eid)) return;
        const EdgeInfo info = g.edgeInfo(eid);
        if (info.u == info.v) return;
        if (!g.nodoVivo(info.u) || !g.nodoVivo(info.v)) return;
        if (g.isNodeBlocked(info.u) || g.isNodeBlocked(info.v)) return;

        double dist2 = 0.0;
        if (use_bbox) {
            double la1 = 0.0, lo1 = 0.0, la2 = 0.0, lo2 = 0.0;
            if (!g.coordNodo(info.u, la1, lo1) || !g.coordNodo(info.v, la2, lo2)) return;
            const double mla = 0.5 * (la1 + la2);
            const double mlo = 0.5 * (lo1 + lo2);
            const bool u_in = (la1 >= opts.min_lat && la1 <= opts.max_lat && lo1 >= opts.min_lon && lo1 <= opts.max_lon);
            const bool v_in = (la2 >= opts.min_lat && la2 <= opts.max_lat && lo2 >= opts.min_lon && lo2 <= opts.max_lon);
            const bool m_in = (mla >= opts.min_lat && mla <= opts.max_lat && mlo >= opts.min_lon && mlo <= opts.max_lon);
            if (!u_in && !v_in && !m_in) return;
            const double dy = mla - clat;
            const double dx = mlo - clon;
            dist2 = dx * dx + dy * dy;
        }

        CandidateEdge ce;
        ce.edge_id = eid;
        ce.u_glob = info.u;
        ce.v_glob = info.v;
        ce.length_m = static_cast<double>(info.distance_m);
        ce.center_dist2 = dist2;
        candidates.push_back(ce);
    });

    if (candidates.empty()) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    if (opts.max_edges > 0 && candidates.size() > opts.max_edges) {
        std::nth_element(candidates.begin(),
                         candidates.begin() + opts.max_edges,
                         candidates.end(),
                         [](const CandidateEdge& a, const CandidateEdge& b) {
                             if (a.center_dist2 != b.center_dist2) return a.center_dist2 < b.center_dist2;
                             return a.edge_id < b.edge_id;
                         });
        candidates.resize(opts.max_edges);
    }

    res.candidate_edges = static_cast<std::uint32_t>(candidates.size());

    std::unordered_map<NodeId, std::uint32_t> node_to_sub;
    node_to_sub.reserve(candidates.size() * 2);
    auto sub_of = [&](NodeId nid) -> std::uint32_t {
        auto [it, inserted] = node_to_sub.emplace(nid, static_cast<std::uint32_t>(node_to_sub.size()));
        return it->second;
    };

    double orig_sum = 0.0;
    for (auto& ce : candidates) {
        ce.u_sub = sub_of(ce.u_glob);
        ce.v_sub = sub_of(ce.v_glob);
        orig_sum += ce.length_m;
    }

    const std::uint32_t V = static_cast<std::uint32_t>(node_to_sub.size());
    res.nodes_covered = V;
    res.original_length_m = orig_sum;

    if (!opts.use_prim) {
        std::sort(candidates.begin(), candidates.end(), [](const CandidateEdge& a, const CandidateEdge& b) {
            if (a.length_m != b.length_m) return a.length_m < b.length_m;
            return a.edge_id < b.edge_id;
        });

        UnionFind uf(V);
        res.selected_edges.reserve(V > 0 ? V - 1 : 0);
        for (const auto& ce : candidates) {
            if (uf.unite(ce.u_sub, ce.v_sub)) {
                res.selected_edges.push_back(ce.edge_id);
                res.total_length_m += ce.length_m;
            }
        }
    } else {
        struct AdjItem {
            std::uint32_t to;
            EdgeId edge_id;
            double length_m;
        };
        std::vector<std::vector<AdjItem>> adj(V);
        for (const auto& ce : candidates) {
            adj[ce.u_sub].push_back({ce.v_sub, ce.edge_id, ce.length_m});
            adj[ce.v_sub].push_back({ce.u_sub, ce.edge_id, ce.length_m});
        }

        struct HeapNode {
            double w;
            EdgeId eid;
            std::uint32_t to;
            bool operator>(const HeapNode& o) const {
                if (w != o.w) return w > o.w;
                return eid > o.eid;
            }
        };

        std::vector<bool> vis(V, false);
        std::priority_queue<HeapNode, std::vector<HeapNode>, std::greater<HeapNode>> pq;
        res.selected_edges.reserve(V > 0 ? V - 1 : 0);

        for (std::uint32_t start = 0; start < V; ++start) {
            if (vis[start]) continue;
            vis[start] = true;
            for (const auto& e : adj[start]) {
                if (!vis[e.to]) pq.push({e.length_m, e.edge_id, e.to});
            }
            while (!pq.empty()) {
                const auto cur = pq.top();
                pq.pop();
                if (vis[cur.to]) continue;
                vis[cur.to] = true;
                res.selected_edges.push_back(cur.eid);
                res.total_length_m += cur.w;
                for (const auto& e : adj[cur.to]) {
                    if (!vis[e.to]) pq.push({e.length_m, e.edge_id, e.to});
                }
            }
        }
    }

    res.edges_selected = static_cast<std::uint32_t>(res.selected_edges.size());
    res.components = (V >= res.edges_selected) ? (V - res.edges_selected) : 0;
    res.estimated_cost_soles = res.total_length_m * std::max(0.0, opts.cost_per_meter_soles);
    res.ok = true;

    const auto t1 = std::chrono::steady_clock::now();
    res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return res;
}

std::string MstSolver::exportGeoJson(const GrafoVialCSR& g, const MstResult& res) {
    std::ostringstream os;
    os.precision(6);
    os << std::fixed << "{\"type\":\"FeatureCollection\",\"features\":[";
    bool first = true;
    std::vector<double> la;
    std::vector<double> lo;

    for (EdgeId eid : res.selected_edges) {
        g.edgeGeometry(eid, la, lo);
        if (la.size() < 2) continue;
        const EdgeInfo info = g.edgeInfo(eid);
        if (!first) os << ',';
        first = false;
        std::string jiron_esc;
        append_json_str(jiron_esc, g.pool().get(info.name));
        os << "{\"type\":\"Feature\",\"properties\":{\"kind\":\"mst_edge\",\"edge_id\":" << eid
           << ",\"jiron\":" << jiron_esc << ",\"metros\":" << info.distance_m
           << "},\"geometry\":{\"type\":\"LineString\",\"coordinates\":[";
        for (std::size_t i = 0; i < la.size(); ++i) {
            if (i > 0) os << ',';
            os << '[' << lo[i] << ',' << la[i] << ']';
        }
        os << "]}}";
    }
    os << "]}";
    return os.str();
}

}  // namespace routing_core
