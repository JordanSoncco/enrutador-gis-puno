#pragma once
// Optimizacion de carga vehicular mediante Mochila 0/1 (Programacion Dinamica) y Fraccional (Voraz O(N log N)).
// Sin `using namespace std;` en cabecera.

#include <cstdint>
#include <vector>

namespace routing_core {

struct CargoItem {
    std::int32_t item_id = 0;
    double weight_kg = 0.0;
    double value = 0.0;
};

struct CargoSelection {
    std::int32_t item_id = 0;
    double fraction = 0.0; // 1.0 en Mochila 0/1; en (0.0, 1.0] en Mochila Fraccional
    double used_weight_kg = 0.0;
    double gained_value = 0.0;
};

struct KnapsackResult {
    bool is_fractional = false;
    double capacity_kg = 0.0;
    double total_weight_kg = 0.0;
    double total_value = 0.0;
    double compute_time_us = 0.0;
    std::vector<CargoSelection> selected;
};

class KnapsackSolver {
public:
    static KnapsackResult solve01(const std::vector<CargoItem>& items, double capacity_kg);
    static KnapsackResult solveFractional(const std::vector<CargoItem>& items, double capacity_kg);
};

}  // namespace routing_core
