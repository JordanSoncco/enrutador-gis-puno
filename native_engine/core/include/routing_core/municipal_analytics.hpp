#pragma once
// Analitica municipal de presupuesto de asfaltado sobre Mochila 0/1 (DP) y Fraccional (cota superior).
// Sin `using namespace std;` en cabecera.

#include <cstdint>
#include <string>
#include <vector>

#include "routing_core/graph_csr.hpp"
#include "routing_core/types.hpp"

namespace routing_core {

struct PavingCandidate {
    std::int32_t project_id = 0;
    std::string jiron_name;
    double length_m = 0.0;
    double cost_soles = 0.0;
    double impact_score = 0.0;
    std::uint32_t edge_count = 0;
    bool is_catastro_or_manual = false;
    std::vector<EdgeId> edge_ids;
};

struct PavingSelection {
    std::int32_t project_id = 0;
    std::string jiron_name;
    double length_m = 0.0;
    double cost_soles = 0.0;
    double impact_score = 0.0;
    double fraction = 0.0;
    std::uint32_t edge_count = 0;
};

struct PavingBudgetResult {
    bool ok = false;
    double budget_soles = 0.0;
    double used_budget_soles = 0.0;
    double total_impact = 0.0;
    double fractional_upper_bound = 0.0;
    double total_length_m = 0.0;
    std::uint32_t total_candidates = 0;
    double compute_time_us = 0.0;
    std::vector<PavingSelection> selected;
    std::vector<EdgeId> selected_edges;
};

class MunicipalAnalytics {
public:
    static PavingBudgetResult optimizePavingBudget(const GrafoVialCSR& g,
                                                   double min_lat,
                                                   double min_lon,
                                                   double max_lat,
                                                   double max_lon,
                                                   double budget_soles,
                                                   std::uint32_t max_projects = 60);

    static std::string exportPavingGeoJson(const GrafoVialCSR& g, const PavingBudgetResult& res);
};

}  // namespace routing_core
