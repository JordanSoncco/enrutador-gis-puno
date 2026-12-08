#include "routing_core/tsp_solver.hpp"

#include <algorithm>
#include <bit>
#include <chrono>
#include <cmath>
#include <limits>
#include <random>

namespace routing_core {

namespace {

constexpr double kInfeasiblePenalty = 1e12;

struct EvalCost {
    double raw_cost = 0.0;
    double penalized_cost = 0.0;
    std::size_t infeasible_hops = 0;
};

EvalCost evaluateOpenTour(const std::vector<std::vector<double>>& d, const std::vector<std::size_t>& ord) {
    EvalCost e;
    std::size_t cur = 0;
    for (std::size_t nxt : ord) {
        const double w = d[cur][nxt];
        if (!std::isfinite(w)) {
            ++e.infeasible_hops;
            e.penalized_cost += kInfeasiblePenalty;
        } else {
            e.raw_cost += w;
            e.penalized_cost += w;
        }
        cur = nxt;
    }
    return e;
}

void localSearch2OptAndOrOpt(const std::vector<std::vector<double>>& d, std::vector<std::size_t>& ord) {
    const std::size_t m = ord.size();
    if (m < 2) return;

    double best_p = evaluateOpenTour(d, ord).penalized_cost;
    bool improved = true;
    int passes = 0;
    while (improved && passes < 40) {
        improved = false;
        ++passes;

        // 2-opt dirigido sobre camino abierto
        for (std::size_t i = 0; i + 1 < m; ++i) {
            for (std::size_t j = i + 1; j < m; ++j) {
                std::reverse(ord.begin() + static_cast<std::ptrdiff_t>(i),
                             ord.begin() + static_cast<std::ptrdiff_t>(j + 1));
                const double cand = evaluateOpenTour(d, ord).penalized_cost;
                if (cand + 1e-7 < best_p) {
                    best_p = cand;
                    improved = true;
                } else {
                    std::reverse(ord.begin() + static_cast<std::ptrdiff_t>(i),
                                 ord.begin() + static_cast<std::ptrdiff_t>(j + 1));
                }
            }
        }

        // Or-opt: reubicacion de 1 elemento (clave cuando hay vias unidireccionales)
        for (std::size_t i = 0; i < m; ++i) {
            const std::size_t val = ord[i];
            std::vector<std::size_t> work = ord;
            work.erase(work.begin() + static_cast<std::ptrdiff_t>(i));
            for (std::size_t j = 0; j < m; ++j) {
                if (j == i) continue;
                work.insert(work.begin() + static_cast<std::ptrdiff_t>(j), val);
                const double cand = evaluateOpenTour(d, work).penalized_cost;
                if (cand + 1e-7 < best_p) {
                    best_p = cand;
                    ord = work;
                    improved = true;
                    break;
                }
                work.erase(work.begin() + static_cast<std::ptrdiff_t>(j));
            }
            if (improved) break;
        }
    }
}

}  // namespace

TspOutput TspSolver::solve(const std::vector<std::vector<double>>& dist_matrix) {
    if (dist_matrix.size() <= 1) return TspOutput{};
    const std::size_t m = dist_matrix.size() - 1;
    if (m <= kHeldKarpLimit) {
        return solveHeldKarp(dist_matrix);
    }
    return solveSimulatedAnnealing2Opt(dist_matrix);
}

TspOutput TspSolver::solveHeldKarp(const std::vector<std::vector<double>>& d) {
    const auto t0 = std::chrono::steady_clock::now();
    TspOutput out;
    out.algorithm_code = SOLVER_ASTAR_HELD_KARP;
    if (d.size() <= 1) return out;

    const std::size_t m = d.size() - 1;
    if (m > kHeldKarpLimit) {
        return solveSimulatedAnnealing2Opt(d);
    }

    if (m == 1) {
        if (std::isfinite(d[0][1])) {
            out.order.push_back(1);
            out.total_cost = d[0][1];
        } else {
            out.unreachable_indices.push_back(1);
        }
        const auto t1 = std::chrono::steady_clock::now();
        out.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return out;
    }

    const std::uint32_t full_mask = (1u << m) - 1u;
    const std::size_t num_masks = 1ull << m;
    std::vector<double> dp(num_masks * m, INF_COST);
    std::vector<std::uint8_t> parent(num_masks * m, 255);

    for (std::size_t i = 0; i < m; ++i) {
        if (std::isfinite(d[0][i + 1])) {
            dp[(1ull << i) * m + i] = d[0][i + 1];
        }
    }

    int best_pop = 0;
    std::uint32_t best_mask = 0;
    std::size_t best_last = 0;
    double best_cost = INF_COST;

    for (std::uint32_t mask = 1; mask <= full_mask; ++mask) {
        const int pop = std::popcount(mask);
        std::uint32_t m_act = mask;
        while (m_act) {
            const std::size_t i = static_cast<std::size_t>(std::countr_zero(m_act));
            m_act &= (m_act - 1u);

            const double cur_c = dp[static_cast<std::size_t>(mask) * m + i];
            if (!std::isfinite(cur_c)) continue;

            if (pop > best_pop || (pop == best_pop && cur_c < best_cost)) {
                best_pop = pop;
                best_mask = mask;
                best_last = i;
                best_cost = cur_c;
            }

            std::uint32_t rem = full_mask ^ mask;
            while (rem) {
                const std::size_t j = static_cast<std::size_t>(std::countr_zero(rem));
                rem &= (rem - 1u);
                const double w = d[i + 1][j + 1];
                if (!std::isfinite(w)) continue;
                const std::uint32_t nxt_mask = mask | (1u << j);
                const std::size_t slot = static_cast<std::size_t>(nxt_mask) * m + j;
                const double cand = cur_c + w;
                if (cand < dp[slot]) {
                    dp[slot] = cand;
                    parent[slot] = static_cast<std::uint8_t>(i);
                }
            }
        }
    }

    if (best_mask != 0) {
        std::vector<std::size_t> rev;
        rev.reserve(static_cast<std::size_t>(best_pop));
        std::uint32_t cmask = best_mask;
        std::size_t clast = best_last;
        while (clast < m) {
            rev.push_back(clast + 1);
            const std::uint8_t prev = parent[static_cast<std::size_t>(cmask) * m + clast];
            cmask ^= (1u << clast);
            if (prev == 255) break;
            clast = static_cast<std::size_t>(prev);
        }
        std::reverse(rev.begin(), rev.end());
        out.order = std::move(rev);
        out.total_cost = best_cost;
    }

    for (std::size_t i = 0; i < m; ++i) {
        if ((best_mask & (1u << i)) == 0) {
            out.unreachable_indices.push_back(i + 1);
        }
    }

    const auto t1 = std::chrono::steady_clock::now();
    out.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return out;
}

TspOutput TspSolver::solveSimulatedAnnealing2Opt(const std::vector<std::vector<double>>& d) {
    const auto t0 = std::chrono::steady_clock::now();
    TspOutput out;
    out.algorithm_code = SOLVER_ASTAR_SA_2OPT;
    if (d.size() <= 1) return out;

    const std::size_t m = d.size() - 1;
    TspOutput greedy = solveGreedy(d);
    std::vector<std::size_t> cur = greedy.order;
    for (std::size_t idx : greedy.unreachable_indices) cur.push_back(idx);

    if (cur.size() >= 2) {
        localSearch2OptAndOrOpt(d, cur);
        std::vector<std::size_t> best_ord = cur;
        EvalCost cur_e = evaluateOpenTour(d, cur);
        EvalCost best_e = cur_e;

        std::mt19937_64 rng(0x50554E4FULL);
        std::uniform_real_distribution<double> u01(0.0, 1.0);
        const double scale_base = std::max(50.0, cur_e.raw_cost / static_cast<double>(std::max<std::size_t>(1, m)));
        double temp = 0.25 * scale_base;
        constexpr double alpha = 0.996;
        constexpr int max_iters = 5000;

        for (int it = 0; it < max_iters; ++it) {
            const int move_type = static_cast<int>(rng() % 3);
            std::vector<std::size_t> cand_ord = cur;
            const std::size_t i = static_cast<std::size_t>(rng() % m);
            std::size_t j = static_cast<std::size_t>(rng() % m);
            if (i == j) j = (i + 1) % m;

            if (move_type == 0) {
                const std::size_t lo = std::min(i, j);
                const std::size_t hi = std::max(i, j);
                std::reverse(cand_ord.begin() + static_cast<std::ptrdiff_t>(lo),
                             cand_ord.begin() + static_cast<std::ptrdiff_t>(hi + 1));
            } else if (move_type == 1) {
                std::swap(cand_ord[i], cand_ord[j]);
            } else {
                const std::size_t v = cand_ord[i];
                cand_ord.erase(cand_ord.begin() + static_cast<std::ptrdiff_t>(i));
                cand_ord.insert(cand_ord.begin() + static_cast<std::ptrdiff_t>(j), v);
            }

            const EvalCost cand_e = evaluateOpenTour(d, cand_ord);
            const double delta = cand_e.penalized_cost - cur_e.penalized_cost;
            if (delta < 0.0 || (temp > 1e-6 && u01(rng) < std::exp(-delta / temp))) {
                cur = std::move(cand_ord);
                cur_e = cand_e;
                if (cur_e.penalized_cost + 1e-7 < best_e.penalized_cost) {
                    best_ord = cur;
                    best_e = cur_e;
                }
            }
            temp *= alpha;
        }

        localSearch2OptAndOrOpt(d, best_ord);
        cur = std::move(best_ord);
    }

    // Extraer prefijo factible continuo; los posteriores a un salto INF quedan en unreachable_indices.
    std::size_t prev = 0;
    double sum = 0.0;
    bool broken = false;
    for (std::size_t idx : cur) {
        if (!broken && std::isfinite(d[prev][idx])) {
            sum += d[prev][idx];
            out.order.push_back(idx);
            prev = idx;
        } else {
            broken = true;
            out.unreachable_indices.push_back(idx);
        }
    }
    out.total_cost = sum;

    const auto t1 = std::chrono::steady_clock::now();
    out.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return out;
}

TspOutput TspSolver::solveGreedy(const std::vector<std::vector<double>>& d) {
    const auto t0 = std::chrono::steady_clock::now();
    TspOutput out;
    out.algorithm_code = SOLVER_DIJKSTRA_VORAZ;
    if (d.size() <= 1) return out;

    const std::size_t m = d.size() - 1;
    std::vector<bool> vis(m + 1, false);
    std::size_t cur = 0;
    double sum = 0.0;

    for (std::size_t step = 0; step < m; ++step) {
        double best_c = INF_COST;
        std::size_t best_j = 0;
        for (std::size_t j = 1; j <= m; ++j) {
            if (!vis[j] && std::isfinite(d[cur][j]) && d[cur][j] < best_c) {
                best_c = d[cur][j];
                best_j = j;
            }
        }
        if (best_j == 0) break;
        vis[best_j] = true;
        out.order.push_back(best_j);
        sum += best_c;
        cur = best_j;
    }

    for (std::size_t j = 1; j <= m; ++j) {
        if (!vis[j]) out.unreachable_indices.push_back(j);
    }
    out.total_cost = sum;

    const auto t1 = std::chrono::steady_clock::now();
    out.compute_time_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    return out;
}

}  // namespace routing_core
