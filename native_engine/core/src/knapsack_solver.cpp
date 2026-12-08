#include "routing_core/knapsack_solver.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <numeric>

namespace routing_core {

KnapsackResult KnapsackSolver::solve01(const std::vector<CargoItem>& items, double capacity_kg) {
    const auto t0 = std::chrono::steady_clock::now();
    KnapsackResult res;
    res.is_fractional = false;
    res.capacity_kg = std::max(0.0, capacity_kg);
    if (items.empty() || res.capacity_kg <= 0.0) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    // Separar items gratuitos (weight <= 0, value > 0) y validos positivos
    std::vector<std::size_t> pos_indices;
    pos_indices.reserve(items.size());
    for (std::size_t i = 0; i < items.size(); ++i) {
        const auto& it = items[i];
        if (!std::isfinite(it.weight_kg) || !std::isfinite(it.value) || it.weight_kg < 0.0 || it.value <= 0.0) {
            continue;
        }
        if (it.weight_kg <= 1e-9) {
            res.selected.push_back(CargoSelection{it.item_id, 1.0, 0.0, it.value});
            res.total_value += it.value;
        } else if (it.weight_kg <= res.capacity_kg + 1e-9) {
            pos_indices.push_back(i);
        }
    }

    if (!pos_indices.empty()) {
        double step_kg = 0.1;
        // Limitar tabla de eleccion a ~32 MB aunque haya muchos items
        const std::size_t budget_cols = std::clamp<std::size_t>(32000000ULL / pos_indices.size(), 1000ULL, 200000ULL);
        const int max_units = static_cast<int>(budget_cols);
        const double max_est = res.capacity_kg / step_kg;
        if (max_est > static_cast<double>(max_units)) {
            step_kg = res.capacity_kg / static_cast<double>(max_units);
        }
        const int cap_u = std::clamp(static_cast<int>(std::floor((res.capacity_kg + 1e-9) / step_kg)), 0, max_units);
        const std::size_t k = pos_indices.size();
        const std::size_t stride = static_cast<std::size_t>(cap_u) + 1;

        std::vector<double> dp(stride, 0.0);
        std::vector<std::uint8_t> take(k * stride, 0);

        for (std::size_t row = 0; row < k; ++row) {
            const auto& it = items[pos_indices[row]];
            const int wi = std::max(1, static_cast<int>(std::ceil((it.weight_kg - 1e-9) / step_kg)));
            if (wi > cap_u) continue;
            for (int w = cap_u; w >= wi; --w) {
                const double cand = dp[static_cast<std::size_t>(w - wi)] + it.value;
                if (cand > dp[static_cast<std::size_t>(w)] + 1e-9) {
                    dp[static_cast<std::size_t>(w)] = cand;
                    take[row * stride + static_cast<std::size_t>(w)] = 1;
                }
            }
        }

        // Reconstruccion exacta de items seleccionados
        int w = cap_u;
        std::vector<CargoSelection> chosen;
        for (std::size_t row = k; row-- > 0;) {
            if (take[row * stride + static_cast<std::size_t>(w)] != 0) {
                const auto& it = items[pos_indices[row]];
                const int wi = std::max(1, static_cast<int>(std::ceil((it.weight_kg - 1e-9) / step_kg)));
                chosen.push_back(CargoSelection{it.item_id, 1.0, it.weight_kg, it.value});
                res.total_weight_kg += it.weight_kg;
                res.total_value += it.value;
                w -= wi;
            }
        }
        std::reverse(chosen.begin(), chosen.end());
        res.selected.insert(res.selected.end(), chosen.begin(), chosen.end());
    }

    const auto t1 = std::chrono::steady_clock::now();
    res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return res;
}

KnapsackResult KnapsackSolver::solveFractional(const std::vector<CargoItem>& items, double capacity_kg) {
    const auto t0 = std::chrono::steady_clock::now();
    KnapsackResult res;
    res.is_fractional = true;
    res.capacity_kg = std::max(0.0, capacity_kg);
    if (items.empty() || res.capacity_kg <= 0.0) {
        const auto t1 = std::chrono::steady_clock::now();
        res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return res;
    }

    std::vector<std::size_t> order;
    order.reserve(items.size());
    for (std::size_t i = 0; i < items.size(); ++i) {
        const auto& it = items[i];
        if (!std::isfinite(it.weight_kg) || !std::isfinite(it.value) || it.weight_kg < 0.0 || it.value <= 0.0) {
            continue;
        }
        if (it.weight_kg <= 1e-9) {
            res.selected.push_back(CargoSelection{it.item_id, 1.0, 0.0, it.value});
            res.total_value += it.value;
        } else {
            order.push_back(i);
        }
    }

    std::sort(order.begin(), order.end(), [&](std::size_t a, std::size_t b) {
        const double ra = items[a].value / items[a].weight_kg;
        const double rb = items[b].value / items[b].weight_kg;
        if (std::abs(ra - rb) > 1e-9) return ra > rb;
        return items[a].value > items[b].value;
    });

    double rem = res.capacity_kg;
    for (std::size_t idx : order) {
        if (rem <= 1e-9) break;
        const auto& it = items[idx];
        const double take_w = std::min(rem, it.weight_kg);
        const double frac = take_w / it.weight_kg;
        const double gain = it.value * frac;
        res.selected.push_back(CargoSelection{it.item_id, frac, take_w, gain});
        res.total_weight_kg += take_w;
        res.total_value += gain;
        rem -= take_w;
    }

    const auto t1 = std::chrono::steady_clock::now();
    res.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return res;
}

}  // namespace routing_core
