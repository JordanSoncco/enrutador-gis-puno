#pragma once
// Solucionador TSP multi-parada: Held-Karp DP exacto (M <= 15), Simulated Annealing + 2-opt/Or-opt (M > 15) y Voraz.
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
    std::uint8_t algorithm_code = SOLVER_ASTAR_HELD_KARP;
};

class TspSolver {
public:
    static constexpr std::size_t kHeldKarpLimit = 15;

    // Selecciona Held-Karp exacto para M <= 15 o SA + 2-opt/Or-opt para M > 15.
    static TspOutput solve(const std::vector<std::vector<double>>& dist_matrix);

    // Exposicion directa de algoritmos especificos (pruebas / comparativas A/B).
    static TspOutput solveHeldKarp(const std::vector<std::vector<double>>& dist_matrix);
    static TspOutput solveSimulatedAnnealing2Opt(const std::vector<std::vector<double>>& dist_matrix);
    static TspOutput solveGreedy(const std::vector<std::vector<double>>& dist_matrix);
};

}  // namespace routing_core
