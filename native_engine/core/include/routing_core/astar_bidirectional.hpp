#pragma once
// A* Bidireccional con potencial consistente (Goldberg-Harrelson) sobre GrafoVialCSR + DeltaOverlay.
// Sin `using namespace std;` en cabecera.

#include <cstdint>
#include <utility>
#include <vector>

#include "routing_core/accelerator.hpp"

namespace routing_core {

struct BiSearchContext {
    std::vector<double> dist_f, dist_b;
    std::vector<NodeId> parent_f, parent_b;
    std::vector<EdgeId> pedge_f, pedge_b;
    std::vector<std::uint32_t> seen_f, seen_b;
    std::vector<std::uint32_t> settled_f, settled_b;
    std::uint32_t gen = 1;
    std::vector<std::pair<double, NodeId>> heap_f, heap_b;

    void reset(std::size_t n);

    double getF(NodeId u) const { return seen_f[u] == gen ? dist_f[u] : INF_COST; }
    double getB(NodeId u) const { return seen_b[u] == gen ? dist_b[u] : INF_COST; }
    bool isSeenF(NodeId u) const { return seen_f[u] == gen; }
    bool isSeenB(NodeId u) const { return seen_b[u] == gen; }
    bool isSettledF(NodeId u) const { return settled_f[u] == gen; }
    bool isSettledB(NodeId u) const { return settled_b[u] == gen; }

    void setF(NodeId u, double d, NodeId p, EdgeId e) {
        seen_f[u] = gen;
        dist_f[u] = d;
        parent_f[u] = p;
        pedge_f[u] = e;
    }
    void setB(NodeId u, double d, NodeId p, EdgeId e) {
        seen_b[u] = gen;
        dist_b[u] = d;
        parent_b[u] = p;
        pedge_b[u] = e;
    }

    static void pushMin(std::vector<std::pair<double, NodeId>>& h, double key, NodeId u);
    static std::pair<double, NodeId> popMin(std::vector<std::pair<double, NodeId>>& h);
};

class BidirectionalAStarAccelerator final : public IAceleradorRuteo {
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
        std::vector<EdgeId>& out_target_entry_edge) const override;

    bool shortestPathOneToOne(
        const GrafoVialCSR& g,
        const ProjectedStop& origin,
        const ProjectedStop& target,
        std::uint8_t mode_mask,
        bool optimize_time,
        PointToPointPath& out_path) const override;

    void onGraphWeightsChanged(const GrafoVialCSR&) override;

private:
    void ensureCalibration(const GrafoVialCSR& g) const;

    DijkstraCSRAccelerator fallback_one_to_many_;
    mutable BiSearchContext ctx_;
    mutable std::uint64_t calib_version_ = ~0ULL;
    mutable bool coords_available_ = false;
    mutable double dist_scale_ = 0.0;
    mutable double time_scale_ = 0.0;
};

}  // namespace routing_core
