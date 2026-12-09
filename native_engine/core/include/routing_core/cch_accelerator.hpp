#pragma once
// Customizable Contraction Hierarchies (CCH) sobre GrafoVialCSR + DeltaOverlay.
// Sin `using namespace std;` en cabecera.

#include <cstdint>
#include <vector>

#include "routing_core/accelerator.hpp"

namespace routing_core {

struct CchStats {
    bool ready = false;
    std::uint32_t num_nodes = 0;
    std::uint32_t cch_edges = 0;
    std::uint32_t elim_tree_height = 0;
    double topology_build_ms = 0.0;
    double customization_ms = 0.0;
    std::uint64_t customized_delta_version = 0;
};

class CchAccelerator final : public IAceleradorRuteo {
public:
    void ensureTopology(const GrafoVialCSR& g) const;
    void ensureCustomized(const GrafoVialCSR& g, std::uint8_t mode_mask, bool optimize_time) const;
    CchStats stats() const;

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
    struct EdgeSlotRef {
        std::uint32_t slot = INVALID_EDGE;
        bool lo_is_u = true;
    };

    void computeOrder(const GrafoVialCSR& g,
                      const std::vector<std::vector<NodeId>>& adj,
                      std::vector<NodeId>& order_out,
                      std::vector<NodeId>& rank_out) const;
    void buildChordalGraph(std::uint32_t n,
                           const std::vector<std::vector<NodeId>>& adj,
                           const std::vector<NodeId>& order,
                           const std::vector<NodeId>& rank);
    std::uint32_t findSlot(NodeId lo, NodeId hi) const;
    void unpackUp(NodeId lo, NodeId hi, std::vector<NodeId>& out_nodes, std::vector<EdgeId>& out_edges) const;
    void unpackDown(NodeId lo, NodeId hi, std::vector<NodeId>& out_nodes, std::vector<EdgeId>& out_edges) const;

    // Topologia independiente de pesos/bloqueos
    mutable bool topo_ready_ = false;
    mutable std::uint32_t topo_nodes_ = 0;
    mutable EdgeId topo_edge_count_ = 0;
    mutable std::uint32_t elim_tree_height_ = 0;
    mutable double topology_build_ms_ = 0.0;

    mutable std::vector<NodeId> order_;
    mutable std::vector<NodeId> rank_;
    mutable std::vector<NodeId> elim_parent_;
    mutable std::vector<std::uint32_t> up_head_;
    mutable std::vector<NodeId> up_target_;
    mutable std::vector<EdgeSlotRef> edge_slots_;

    // Estado de customizacion (pesos + bloqueos + modo)
    mutable std::uint64_t customized_version_ = ~0ULL;
    mutable std::uint8_t customized_mode_ = 0xFF;
    mutable bool customized_opt_time_ = false;
    mutable double customization_ms_ = 0.0;

    mutable std::vector<double> up_w_;
    mutable std::vector<double> down_w_;
    mutable std::vector<NodeId> up_mid_;
    mutable std::vector<NodeId> down_mid_;
    mutable std::vector<EdgeId> up_orig_;
    mutable std::vector<EdgeId> down_orig_;

    // Buffers de consulta (generation counter O(1))
    mutable std::vector<double> dist_f_, dist_b_;
    mutable std::vector<NodeId> parent_f_, parent_b_;
    mutable std::vector<std::uint32_t> seen_f_, seen_b_;
    mutable std::uint32_t query_gen_ = 1;
};

}  // namespace routing_core
