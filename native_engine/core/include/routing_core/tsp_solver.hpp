#pragma once
// Solucionador TSP multi-parada: Simulated Annealing + 2-opt/Or-opt (Unidad II) y baseline Voraz (Unidad I).
// Sin `using namespace std;` en cabecera.

#include <cstddef>
#include <cstdint>
#include <vector>

#include "routing_core/types.hpp"

namespace routing_core {

struct TspOutput {
    // Indices 1..M referidos a la matriz D de tamano (M+1)x(M+1), donde 0 es el origen.
    std::vector<std::size_t> order;
    std::vector<std::size_t> unreachable_indices;
    double total_cost = 0.0;
    double compute_time_us = 0.0;
    std::uint8_t algorithm_code = SOLVER_DIJKSTRA_SA_2OPT;
};

class TspSolver {
public:
    // Optimiza recorridos multi-parada usando Simulated Annealing + 2-opt/Or-opt.
    static TspOutput solve(const std::vector<std::vector<double>>& dist_matrix);

    // Exposicion directa de algoritmos especificos (pruebas / comparativas Unidad I vs Unidad II).
    static TspOutput solveSimulatedAnnealing2Opt(const std::vector<std::vector<double>>& dist_matrix);
    static TspOutput solveGreedy(const std::vector<std::vector<double>>& dist_matrix);
};

}  // namespace routing_core
