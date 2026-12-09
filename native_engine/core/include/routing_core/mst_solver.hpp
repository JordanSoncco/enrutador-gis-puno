#pragma once
// Arbol de Expansion Minima (MST) con Kruskal (Union-Find) y Prim (Min-Heap) sobre GrafoVialCSR.
// Sin `using namespace std;` en cabecera.

#include <cstdint>
#include <string>
#include <vector>

#include "routing_core/graph_csr.hpp"
#include "routing_core/types.hpp"

namespace routing_core {

struct MstOptions {
    double min_lat = 0.0;
    double min_lon = 0.0;
    double max_lat = 0.0;
    double max_lon = 0.0;
    std::uint32_t max_edges = 6000;
    bool use_prim = false;
    double cost_per_meter_soles = 180.0;
};

struct MstResult {
    bool ok = false;
    std::uint8_t algorithm_code = 1; // 1 = Kruskal, 2 = Prim
    std::uint32_t nodes_covered = 0;
    std::uint32_t edges_selected = 0;
    std::uint32_t candidate_edges = 0;
    std::uint32_t components = 0;
    double total_length_m = 0.0;
    double original_length_m = 0.0;
    double estimated_cost_soles = 0.0;
    double compute_time_us = 0.0;
    std::vector<EdgeId> selected_edges;
};

class MstSolver {
public:
    static MstResult solve(const GrafoVialCSR& g, const MstOptions& opts);
    static std::string exportGeoJson(const GrafoVialCSR& g, const MstResult& res);
};

}  // namespace routing_core
