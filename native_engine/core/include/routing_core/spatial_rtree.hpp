#pragma once
// Flat STR R-Tree contiguo (fanout 16) + Map-Matching con heading y mascara de modo.
#include <array>
#include <cstdint>
#include <vector>

#include "routing_core/graph_csr.hpp"
#include "routing_core/types.hpp"

namespace routing_core {

struct BBoxF {
    float min_lat = 0.0f;
    float min_lon = 0.0f;
    float max_lat = 0.0f;
    float max_lon = 0.0f;
};

class FlatRTree {
public:
    static constexpr std::size_t FANOUT = 16;

    void clear();
    void ensureUpToDate(const GrafoVialCSR& g) const;
    void rebuildBase(const GrafoVialCSR& g);

    SnapResult mapMatch(const GrafoVialCSR& g,
                        double lat,
                        double lon,
                        double heading_deg,
                        double max_meters,
                        std::uint8_t mode_mask) const;

    void queryBox(const GrafoVialCSR& g,
                  double min_lat,
                  double min_lon,
                  double max_lat,
                  double max_lon,
                  std::vector<EdgeId>& out_edges) const;

    std::size_t indexedBaseEdges() const { return base_indexed_count_; }

private:
    struct RTreeNode {
        BBoxF bbox;
        std::uint32_t child_start = 0; // si leaf: inicio en leaf_items_; si interno: inicio en nodes_
        std::uint16_t count = 0;
        bool is_leaf = true;
    };

    struct LeafItem {
        BBoxF bbox;
        EdgeId edge_id = INVALID_EDGE;
    };

    static BBoxF computeEdgeBBox(const GrafoVialCSR& g, EdgeId eid);
    static double pointToBBoxLowerBoundM(double lat, double lon, const BBoxF& b);

    void rebuildAll(const GrafoVialCSR& g) const;
    SnapResult mapMatchPass(const GrafoVialCSR& g,
                            double lat,
                            double lon,
                            double heading_deg,
                            double max_meters,
                            std::uint8_t mode_mask,
                            bool require_main_scc) const;
    void evaluateEdge(const GrafoVialCSR& g,
                      EdgeId eid,
                      double lat,
                      double lon,
                      double heading_deg,
                      std::uint8_t mode_mask,
                      bool require_main_scc,
                      double& best_score,
                      SnapResult& best) const;

    mutable std::vector<RTreeNode> nodes_;
    mutable std::vector<LeafItem> leaf_items_;
    mutable std::vector<EdgeId> dynamic_edges_;
    mutable std::uint32_t root_idx_ = INVALID_NODE;
    mutable std::uint32_t base_indexed_count_ = 0;
    mutable std::uint64_t built_version_ = 0;
};

}  // namespace routing_core
