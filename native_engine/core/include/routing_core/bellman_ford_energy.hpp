#pragma once
// Bellman-Ford / SPFA energetico con pesos negativos reales por frenado regenerativo DEM SRTM.
// Sin `using namespace std;` en cabecera.

#include <cstdint>
#include <tuple>
#include <vector>

#include "routing_core/graph_csr.hpp"
#include "routing_core/types.hpp"

namespace routing_core {

struct EnergyModelParams {
    double mass_kg = 1600.0;
    double rolling_coeff = 0.012;
    double drive_efficiency = 0.85;
    double regen_efficiency = 0.65;
    bool use_spfa = true;
};

struct EnergyRouteResult {
    bool found = false;
    bool negative_cycle_detected = false;
    double total_energy_wh = 0.0;
    double regen_recovered_wh = 0.0;
    double total_distance_m = 0.0;
    double elevation_gain_m = 0.0;
    double elevation_loss_m = 0.0;
    std::uint32_t negative_edges_traversed = 0;
    std::uint32_t relaxations = 0;
    std::uint32_t iterations = 0;
    std::uint32_t subgraph_nodes = 0;
    double compute_time_us = 0.0;
    std::vector<std::int32_t> external_nodes;
    std::vector<double> poly_lat;
    std::vector<double> poly_lon;
};

class BellmanFordEnergySolver {
public:
    static double edgeEnergyWh(double distance_m, double dz_m, const EnergyModelParams& params);

    static EnergyRouteResult solve(const GrafoVialCSR& g,
                                   const ProjectedStop& origin,
                                   const ProjectedStop& target,
                                   std::uint8_t mode_mask,
                                   const EnergyModelParams& params);

    static EnergyRouteResult solveClassicOnWeightedEdges(
        std::uint32_t num_nodes,
        const std::vector<std::tuple<NodeId, NodeId, double>>& edges,
        NodeId src,
        NodeId dst);
};

}  // namespace routing_core
