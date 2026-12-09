#include "routing_core/municipal_analytics.hpp"

#include "routing_core/knapsack_solver.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <sstream>
#include <unordered_map>

namespace routing_core {

namespace {

void append_json_str_ma(std::string& out, std::string_view sv) {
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

double costPerMeterForClass(std::uint8_t clase) {
    // Tarifas referenciales municipales en S/ por metro lineal segun jerarquia vial
    static const double tarifas[9] = {620.0, 620.0, 560.0, 510.0, 460.0, 420.0, 400.0, 390.0, 380.0};
    return tarifas[clase > 8 ? 6 : clase];
}

}  // namespace

PavingBudgetResult MunicipalAnalytics::optimizePavingBudget(const GrafoVialCSR& g,
                                                            double min_lat,
                                                            double min_lon,
                                                            double max_lat,
                                                            double max_lon,
                                                            double budget_soles,
                                                            std::uint32_t max_projects) {
    const auto t0 = std::chrono::steady_clock::now();
    PavingBudgetResult res;
    res.budget_soles = std::max(0.0, budget_soles);
    if (res.budget_soles <= 0.0) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    const bool use_bbox = (min_lat < max_lat) && (min_lon < max_lon);
    const double clat = 0.5 * (min_lat + max_lat);
    const double clon = 0.5 * (min_lon + max_lon);

    struct GroupAcc {
        std::string name;
        double length_m = 0.0;
        double cost_soles = 0.0;
        double dist2_sum = 0.0;
        bool is_cat_or_manual = false;
        std::vector<EdgeId> edge_ids;
    };

    std::unordered_map<NameId, GroupAcc> groups;

    g.forEachUsableEdge([&](EdgeId eid) {
        if (g.isEdgeBlocked(eid)) return;
        const EdgeInfo info = g.edgeInfo(eid);
        if (info.distance_m < 3.0f) return;
        if (!g.nodoVivo(info.u) || !g.nodoVivo(info.v)) return;
        if (g.isNodeBlocked(info.u) || g.isNodeBlocked(info.v)) return;

        double mla = 0.0, mlo = 0.0;
        if (use_bbox) {
            double la1 = 0.0, lo1 = 0.0, la2 = 0.0, lo2 = 0.0;
            if (!g.coordNodo(info.u, la1, lo1) || !g.coordNodo(info.v, la2, lo2)) return;
            mla = 0.5 * (la1 + la2);
            mlo = 0.5 * (lo1 + lo2);
            const bool u_in = (la1 >= min_lat && la1 <= max_lat && lo1 >= min_lon && lo1 <= max_lon);
            const bool v_in = (la2 >= min_lat && la2 <= max_lat && lo2 >= min_lon && lo2 <= max_lon);
            const bool m_in = (mla >= min_lat && mla <= max_lat && mlo >= min_lon && mlo <= max_lon);
            if (!u_in && !v_in && !m_in) return;
        }

        const std::string_view raw_name = g.pool().get(info.name);
        if (raw_name.empty() || raw_name == "Sin Nombre" || raw_name == "Via") return;

        const std::uint8_t clase = static_cast<std::uint8_t>((info.flags_uv >> EDGE_CLASE_SHIFT) & 0x0F);
        auto& acc = groups[info.name];
        if (acc.name.empty()) acc.name = std::string(raw_name);
        const double len = static_cast<double>(info.distance_m);
        acc.length_m += len;
        acc.cost_soles += len * costPerMeterForClass(clase);
        if (use_bbox) {
            const double dy = mla - clat;
            const double dx = mlo - clon;
            acc.dist2_sum += dx * dx + dy * dy;
        }
        if ((info.flags_uv & (EDGE_FLAG_CATASTRO | EDGE_FLAG_MANUAL)) != 0) acc.is_cat_or_manual = true;
        acc.edge_ids.push_back(eid);
    });

    if (groups.empty()) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    std::vector<PavingCandidate> candidates;
    candidates.reserve(groups.size());
    std::int32_t next_id = 1;
    for (auto& [nid, acc] : groups) {
        (void)nid;
        if (acc.cost_soles <= 10.0) continue;
        PavingCandidate pc;
        pc.project_id = next_id++;
        pc.jiron_name = std::move(acc.name);
        pc.length_m = acc.length_m;
        pc.cost_soles = acc.cost_soles;
        pc.edge_count = static_cast<std::uint32_t>(acc.edge_ids.size());
        pc.is_catastro_or_manual = acc.is_cat_or_manual;
        // Impacto social estimado: cobertura lineal + conectividad por cuadras + bono por brecha catastral
        const double bono_cat = pc.is_catastro_or_manual ? 1.35 : 1.0;
        pc.impact_score = (pc.length_m * 0.25 + static_cast<double>(pc.edge_count) * 18.0) * bono_cat;
        pc.edge_ids = std::move(acc.edge_ids);
        candidates.push_back(std::move(pc));
    }

    if (max_projects > 0 && candidates.size() > max_projects) {
        std::sort(candidates.begin(), candidates.end(), [](const PavingCandidate& a, const PavingCandidate& b) {
            const double ra = a.impact_score / std::max(1.0, a.cost_soles);
            const double rb = b.impact_score / std::max(1.0, b.cost_soles);
            if (ra != rb) return ra > rb;
            return a.project_id < b.project_id;
        });
        candidates.resize(max_projects);
    }

    res.total_candidates = static_cast<std::uint32_t>(candidates.size());

    // Escalamos costos a miles de soles para DP exacto y rapido
    constexpr double SCALE_SOLES = 1000.0;
    std::vector<CargoItem> k_items;
    k_items.reserve(candidates.size());
    std::unordered_map<std::int32_t, std::size_t> id_to_idx;
    for (std::size_t i = 0; i < candidates.size(); ++i) {
        const auto& pc = candidates[i];
        k_items.push_back(CargoItem{
            pc.project_id,
            std::max(0.5, std::ceil(pc.cost_soles / SCALE_SOLES)),
            pc.impact_score,
        });
        id_to_idx[pc.project_id] = i;
    }
    const double cap_scaled = std::floor(res.budget_soles / SCALE_SOLES);

    const KnapsackResult dp_res = KnapsackSolver::solve01(k_items, cap_scaled);
    const KnapsackResult lp_res = KnapsackSolver::solveFractional(k_items, res.budget_soles / SCALE_SOLES);

    res.fractional_upper_bound = lp_res.total_value;
    for (const auto& sel : dp_res.selected) {
        const auto it = id_to_idx.find(sel.item_id);
        if (it == id_to_idx.end()) continue;
        const PavingCandidate& pc = candidates[it->second];
        if (res.used_budget_soles + pc.cost_soles > res.budget_soles + 1e-6) continue;
        res.used_budget_soles += pc.cost_soles;
        res.total_impact += pc.impact_score;
        res.total_length_m += pc.length_m;
        res.selected.push_back(PavingSelection{
            pc.project_id,
            pc.jiron_name,
            pc.length_m,
            pc.cost_soles,
            pc.impact_score,
            sel.fraction,
            pc.edge_count,
        });
        res.selected_edges.insert(res.selected_edges.end(), pc.edge_ids.begin(), pc.edge_ids.end());
    }
    res.ok = true;

    const auto t1 = std::chrono::steady_clock::now();
    res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return res;
}

std::string MunicipalAnalytics::exportPavingGeoJson(const GrafoVialCSR& g, const PavingBudgetResult& res) {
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
        append_json_str_ma(jiron_esc, g.pool().get(info.name));
        os << "{\"type\":\"Feature\",\"properties\":{\"kind\":\"paving_edge\",\"edge_id\":" << eid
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
