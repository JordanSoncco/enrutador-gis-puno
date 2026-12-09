#include "enrutador.hpp"
#include "routing_core/astar_bidirectional.hpp"
#include "routing_core/bellman_ford_energy.hpp"
#include "routing_core/cch_accelerator.hpp"
#include "routing_core/knapsack_solver.hpp"
#include "routing_core/mst_solver.hpp"
#include "routing_core/municipal_analytics.hpp"
#include "routing_core/tsp_solver.hpp"
#include <algorithm>
#include <chrono>
#include <iomanip>
#include <iostream>
#include <random>
#include <unordered_map>
#include <vector>

using namespace std;

struct AristaSimple {
    int destino;
    double peso;
};

static double dijkstraLineal(int V, int inicio, int fin,
                             const vector<vector<AristaSimple>>& adj) {
    vector<double> dist(V + 1, INFINITO);
    vector<bool> visitado(V + 1, false);
    dist[inicio] = 0.0;

    for (int i = 1; i <= V; ++i) {
        int u = -1;
        double mejor = INFINITO;
        for (int v = 1; v <= V; ++v) {
            if (!visitado[v] && dist[v] < mejor) {
                mejor = dist[v];
                u = v;
            }
        }
        if (u == -1 || mejor == INFINITO) break;
        visitado[u] = true;
        for (const auto& a : adj[u]) {
            if (dist[u] + a.peso < dist[a.destino]) {
                dist[a.destino] = dist[u] + a.peso;
            }
        }
    }
    return dist[fin];
}

static double tspExactoFactorial(int inicio, const vector<int>& entregas,
                                 const EnrutadorUrbano& motor) {
    vector<int> nodos = {inicio};
    nodos.insert(nodos.end(), entregas.begin(), entregas.end());
    unordered_map<int, unordered_map<int, double>> matDist;

    for (int u : nodos) {
        unordered_map<int, double> d;
        unordered_map<int, int> p;
        motor.calcularRutaMasCorta(u, d, p);
        matDist[u] = std::move(d);
    }

    vector<int> perm = entregas;
    sort(perm.begin(), perm.end());
    double mejor = INFINITO;

    do {
        double suma = 0.0;
        int actual = inicio;
        for (int sig : perm) {
            suma += matDist[actual][sig];
            actual = sig;
        }
        if (suma < mejor) mejor = suma;
    } while (next_permutation(perm.begin(), perm.end()));

    return mejor;
}

int main(int argc, char* argv[]) {
    bool run_scale_peru = false;
    for (int i = 1; i < argc; ++i) {
        if (string(argv[i]) == "--scale-peru") run_scale_peru = true;
    }
    using Reloj = chrono::high_resolution_clock;
    mt19937 rng(42);

    cout << "=== BENCHMARK 1: DIJKSTRA CSR MIN-HEAP O((V+E)logV) vs LINEAL O(V^2) ===\n";
    for (int V : {500, 1500, 3000}) {
        EnrutadorUrbano motor;
        vector<vector<AristaSimple>> adj(V + 1);
        for (int i = 1; i <= V; ++i) motor.agregarEsquina(i, "E" + to_string(i));

        for (int i = 1; i < V; ++i) {
            double w = 50.0 + (rng() % 200);
            motor.agregarCalle(i, i + 1, w, "Via_Principal");
            adj[i].push_back({i + 1, w});
            adj[i + 1].push_back({i, w});
        }
        for (int e = 0; e < V * 2; ++e) {
            int u = 1 + (rng() % V);
            int v = 1 + (rng() % V);
            if (u == v) continue;
            double w = 80.0 + (rng() % 400);
            motor.agregarCalle(u, v, w, "Via_Secundaria");
            adj[u].push_back({v, w});
            adj[v].push_back({u, w});
        }

        auto t0 = Reloj::now();
        unordered_map<int, double> dist;
        unordered_map<int, int> padres;
        motor.calcularRutaMasCorta(1, dist, padres);
        auto t1 = Reloj::now();

        auto t2 = Reloj::now();
        double dLin = dijkstraLineal(V, 1, V, adj);
        auto t3 = Reloj::now();

        double usHeap = chrono::duration<double, micro>(t1 - t0).count();
        double usLin = chrono::duration<double, micro>(t3 - t2).count();
        cout << "V=" << setw(4) << V
             << " | CSR Min-Heap: " << setw(8) << fixed << setprecision(1) << usHeap << " us"
             << " | Lineal: " << setw(9) << usLin << " us"
             << " | Speedup: " << setprecision(2) << (usLin / max(1.0, usHeap)) << "x"
             << " | Match: " << (abs(dist[V] - dLin) < 1e-3 ? "OK" : "ERR") << "\n";
    }

    cout << "\n=== BENCHMARK 2: TSP VORAZ O(N(V+E)logV) vs EXACTO O(N!) ===\n";
    EnrutadorUrbano redPuno;
    const int Vp = 100;
    for (int i = 1; i <= Vp; ++i) redPuno.agregarEsquina(i, "N" + to_string(i));
    for (int i = 1; i < Vp; ++i) redPuno.agregarCalle(i, i + 1, 100.0 + (rng() % 150));
    for (int i = 1; i + 10 <= Vp; ++i) redPuno.agregarCalle(i, i + 10, 220.0 + (rng() % 200));

    for (int N : {7, 9, 10}) {
        vector<int> entregas;
        for (int k = 1; k <= N; ++k) entregas.push_back((k * (Vp / (N + 1))) + 1);

        auto t0 = Reloj::now();
        Recorrido rVoraz = redPuno.optimizarMultiplesEntregas(1, entregas);
        auto t1 = Reloj::now();

        auto t2 = Reloj::now();
        double dOpt = tspExactoFactorial(1, entregas, redPuno);
        auto t3 = Reloj::now();

        double msVoraz = chrono::duration<double, milli>(t1 - t0).count();
        double msExacto = chrono::duration<double, milli>(t3 - t2).count();
        double gap = ((rVoraz.distanciaTotal - dOpt) / dOpt) * 100.0;
        cout << "N=" << setw(2) << N
             << " | Voraz: " << setw(6) << fixed << setprecision(3) << msVoraz << " ms"
             << " | Exacto N!: " << setw(8) << msExacto << " ms"
             << " | Gap: " << setprecision(2) << gap << "%\n";
    }

    cout << "\n=== BENCHMARK 3: GRAFO REGIONAL PUNO (CSR + STR R-TREE) ===\n";
    EnrutadorUrbano region;
    const vector<string> rutas = {
        "flutter_app/assets/data/puno_region_v2.prv2",
        "../flutter_app/assets/data/puno_region_v2.prv2",
        "../../flutter_app/assets/data/puno_region_v2.prv2",
        "flutter_app/assets/data/puno_region_v1.bin",
        "../flutter_app/assets/data/puno_region_v1.bin",
        "../../flutter_app/assets/data/puno_region_v1.bin",
    };
    auto tc0 = Reloj::now();
    bool okBin = false;
    string rutaUsada;
    for (const auto& r : rutas) {
        if (region.cargarDesdeBinario(r)) {
            okBin = true;
            rutaUsada = r;
            break;
        }
    }
    auto tc1 = Reloj::now();

    if (okBin) {
        double msCarga = chrono::duration<double, milli>(tc1 - tc0).count();
        region.fijarMascaraModo(3);

        routing_core::ProjectedStop org;
        org.stop_id = 100;
        org.node_ext = 100;
        vector<routing_core::ProjectedStop> targets;
        for (int d : {5000, 15000, 25000, 35000}) {
            routing_core::ProjectedStop st;
            st.stop_id = d;
            st.node_ext = d;
            targets.push_back(st);
        }

        auto tr0 = Reloj::now();
        auto rr = region.core().calcularRutaProyectada(org, targets, 3, false);
        auto tr1 = Reloj::now();
        double msRuta = chrono::duration<double, milli>(tr1 - tr0).count();

        // Benchmark STR R-Tree map-matching (1000 consultas alrededor de Puno)
        auto tm0 = Reloj::now();
        int hits = 0;
        for (int i = 0; i < 1000; ++i) {
            double la = -15.8402 + ((i % 40) - 20) * 0.0005;
            double lo = -70.0219 + ((i / 40) - 12) * 0.0005;
            if (region.core().mapMatch(la, lo, -1.0, 80.0, 3).found) ++hits;
        }
        auto tm1 = Reloj::now();
        double usSnap = chrono::duration<double, micro>(tm1 - tm0).count() / 1000.0;

        cout << "Archivo: " << rutaUsada
             << " | Nodos: " << region.totalEsquinasGrafo()
             << " | Carga + RTree: " << setprecision(2) << msCarga << " ms"
             << " | Ruta regional (4 paradas): " << msRuta << " ms"
             << " | Nodos expandidos: " << rr.stats.nodes_expanded
             << " | Pasos: " << rr.external_nodes.size()
             << " | Poly pts: " << rr.poly_lat.size()
             << " | Km: " << setprecision(2) << (rr.stats.total_distance_m / 1000.0)
             << " | Snap RTree: " << setprecision(2) << usSnap << " us/query (" << hits << "/1000)\n";

        cout << "\n=== BENCHMARK 4: BLOOM + B+TREE vs ESCANEO LINEAL EN PUNO ===\n";
        region.core().ensureSearchIndexUpToDate();
        const auto bs = region.core().estadisticasBusqueda();
        vector<string> all_names;
        for (size_t ni = 0; ni < region.core().grafo().pool().size(); ++ni) {
            all_names.push_back(routing_core::normalizar_texto(region.core().grafo().pool().get(static_cast<routing_core::NameId>(ni))));
        }

        const vector<string> queries = {"sim", "lima", "boli", "titic", "zzz_inexistente", "xxx_nunca"};
        auto tb0 = Reloj::now();
        size_t total_bplus = 0;
        for (int rep = 0; rep < 200; ++rep) {
            for (const auto& q : queries) {
                total_bplus += region.core().buscarPrefijo(q, routing_core::SEARCH_ALL_MASK, 20).size();
            }
        }
        auto tb1 = Reloj::now();

        auto tl0 = Reloj::now();
        size_t total_lin = 0;
        for (int rep = 0; rep < 200; ++rep) {
            for (const auto& q : queries) {
                size_t cnt = 0;
                for (const auto& s : all_names) {
                    if (s.find(q) != string::npos && ++cnt >= 20) {}
                }
                total_lin += cnt;
            }
        }
        auto tl1 = Reloj::now();

        const double us_bp = chrono::duration<double, micro>(tb1 - tb0).count() / (200.0 * queries.size());
        const double us_lin = chrono::duration<double, micro>(tl1 - tl0).count() / (200.0 * queries.size());
        cout << "Bloom bits: " << bs.bloom_bits
             << " | Hashes k=" << bs.bloom_hashes
             << " | Rechazos Bloom: " << bs.bloom_rejections
             << " | B+Tree entradas: " << bs.bplus_entries
             << " (h=" << bs.bplus_height << ", hojas=" << bs.bplus_leaves << ")\n"
             << "Consulta promedio Bloom+B+Tree: " << fixed << setprecision(2) << us_bp
             << " us vs Escaneo lineal O(N): " << us_lin << " us (" << (us_lin / max(0.01, us_bp))
             << "x) | hits=" << total_bplus << "/" << total_lin << "\n";

        cout << "\n=== BENCHMARK 5: FASE 3 (A* BIDIRECCIONAL, TSP HELD-KARP / SA+2-OPT Y MOCHILA) ===\n";
        routing_core::BidirectionalAStarAccelerator b5_astar;
        routing_core::DijkstraCSRAccelerator b5_dijk;
        double sum_us_d = 0.0, sum_us_a = 0.0;
        size_t sum_exp_d = 0, sum_exp_a = 0;
        for (int k = 0; k < 10; ++k) {
            routing_core::ProjectedStop o{1, 500 + k * 900};
            routing_core::ProjectedStop t{2, 22000 + k * 2500};
            routing_core::PointToPointPath pd, pa;
            auto td0 = Reloj::now();
            b5_dijk.shortestPathOneToOne(region.core().grafo(), o, t, 3, false, pd);
            auto td1 = Reloj::now();
            auto ta0 = Reloj::now();
            b5_astar.shortestPathOneToOne(region.core().grafo(), o, t, 3, false, pa);
            auto ta1 = Reloj::now();
            sum_us_d += chrono::duration<double, micro>(td1 - td0).count();
            sum_us_a += chrono::duration<double, micro>(ta1 - ta0).count();
            sum_exp_d += pd.nodes_expanded;
            sum_exp_a += pa.nodes_expanded;
        }
        const double red_pct = sum_exp_d > 0 ? (100.0 * (1.0 - static_cast<double>(sum_exp_a) / sum_exp_d)) : 0.0;
        cout << "5A A* Bidir vs Dijkstra CSR (10 pares Puno): A*=" << fixed << setprecision(1) << (sum_us_a / 10.0)
             << " us (" << (sum_exp_a / 10) << " nodos) vs Dijkstra=" << (sum_us_d / 10.0) << " us ("
             << (sum_exp_d / 10) << " nodos) | Reduccion nodos: " << setprecision(1) << red_pct << "%\n";

        // 5B: TSP Held-Karp (N=12, 15) y SA+2-opt (N=20, 30) sobre paradas reales de Puno
        for (int n_tsp : {12, 15, 20, 30}) {
            vector<routing_core::ProjectedStop> stops;
            for (int k = 0; k < n_tsp; ++k) stops.push_back({k + 1, 1000 + k * 850});
            vector<vector<double>> dm(n_tsp + 1, vector<double>(n_tsp + 1, routing_core::INF_COST));
            routing_core::ProjectedStop org_t{0, 200};
            vector<double> c_vec;
            vector<routing_core::NodeId> ex_vec;
            vector<routing_core::EdgeId> ee_vec;
            routing_core::SearchContext sc;
            dm[0][0] = 0.0;
            b5_dijk.dijkstraOneToMany(region.core().grafo(), org_t, stops, 3, false, sc, c_vec, ex_vec, ee_vec);
            for (int j = 0; j < n_tsp; ++j) dm[0][j + 1] = isfinite(c_vec[j]) ? c_vec[j] : 15000.0;
            for (int i = 0; i < n_tsp; ++i) {
                dm[i + 1][i + 1] = 0.0;
                b5_dijk.dijkstraOneToMany(region.core().grafo(), stops[i], stops, 3, false, sc, c_vec, ex_vec, ee_vec);
                for (int j = 0; j < n_tsp; ++j) {
                    if (i != j) dm[i + 1][j + 1] = isfinite(c_vec[j]) ? c_vec[j] : 15000.0;
                }
            }
            const auto gr = routing_core::TspSolver::solveGreedy(dm);
            const auto op = routing_core::TspSolver::solve(dm);
            const double mejora = gr.total_cost > 0.0 ? ((gr.total_cost - op.total_cost) / gr.total_cost * 100.0) : 0.0;
            cout << "5B TSP N=" << setw(2) << n_tsp
                 << " (" << (n_tsp <= 15 ? "Held-Karp" : "SA+2-opt ") << "): "
                 << setprecision(2) << (op.compute_time_us / 1000.0) << " ms | km=" << (op.total_cost / 1000.0)
                 << " vs Voraz=" << (gr.total_cost / 1000.0) << " (" << setprecision(2) << mejora << "% ahorro)\n";
        }

        // 5C: Mochila 0/1 DP vs Fraccional (N=50, W=500 kg)
        vector<routing_core::CargoItem> cargo50;
        for (int i = 0; i < 50; ++i) {
            cargo50.push_back({i + 1, 5.0 + static_cast<double>(rng() % 35), 20.0 + static_cast<double>(rng() % 200)});
        }
        const auto k01 = routing_core::KnapsackSolver::solve01(cargo50, 500.0);
        const auto kfr = routing_core::KnapsackSolver::solveFractional(cargo50, 500.0);
        cout << "5C Mochila N=50 W=500kg | 0/1 DP: " << setprecision(1) << k01.compute_time_us << " us (val="
             << k01.total_value << ", peso=" << k01.total_weight_kg << " kg, n=" << k01.selected.size()
             << ") | Fraccional: " << kfr.compute_time_us << " us (val=" << kfr.total_value << ")\n";

        cout << "\n=== BENCHMARK 6: FASE 4 (CCH, MST, BELLMAN-FORD ENERGETICO, ASFALTADO Y ESCALA PERU) ===\n";
        routing_core::CchAccelerator cch;
        cch.ensureTopology(region.core().grafo());
        cch.ensureCustomized(region.core().grafo(), 3, false);
        const auto cch_s0 = cch.stats();

        double sum_us_cch = 0.0, sum_us_a4 = 0.0, sum_us_d4 = 0.0;
        size_t sum_exp_cch = 0, sum_exp_a4 = 0, sum_exp_d4 = 0;
        for (int k = 0; k < 20; ++k) {
            routing_core::ProjectedStop o{1, 500 + k * 900};
            routing_core::ProjectedStop t{2, 22000 + k * 1400};
            routing_core::PointToPointPath pd, pa, pc;
            auto td0 = Reloj::now();
            b5_dijk.shortestPathOneToOne(region.core().grafo(), o, t, 3, false, pd);
            auto td1 = Reloj::now();
            auto ta0 = Reloj::now();
            b5_astar.shortestPathOneToOne(region.core().grafo(), o, t, 3, false, pa);
            auto ta1 = Reloj::now();
            auto tc0 = Reloj::now();
            cch.shortestPathOneToOne(region.core().grafo(), o, t, 3, false, pc);
            auto tc1 = Reloj::now();
            sum_us_d4 += chrono::duration<double, micro>(td1 - td0).count();
            sum_us_a4 += chrono::duration<double, micro>(ta1 - ta0).count();
            sum_us_cch += chrono::duration<double, micro>(tc1 - tc0).count();
            sum_exp_d4 += pd.nodes_expanded;
            sum_exp_a4 += pa.nodes_expanded;
            sum_exp_cch += pc.nodes_expanded;
        }
        region.bloquearJironCompleto("Jr. Lima", true);
        cch.ensureCustomized(region.core().grafo(), 3, false);
        const double recustom_ms = cch.stats().customization_ms;
        region.bloquearJironCompleto("Jr. Lima", false);

        cout << "6A CCH Build: topo=" << setprecision(2) << cch_s0.topology_build_ms
             << " ms | custom=" << cch_s0.customization_ms << " ms | recustom_bloqueo=" << recustom_ms
             << " ms | cch_edges=" << cch_s0.cch_edges << " | elim_h=" << cch_s0.elim_tree_height << "\n";
        cout << "6A Consultas (20 pares Puno): CCH=" << setprecision(1) << (sum_us_cch / 20.0)
             << " us (" << (sum_exp_cch / 20) << " nodos) | A*=" << (sum_us_a4 / 20.0)
             << " us (" << (sum_exp_a4 / 20) << " nodos) | Dijkstra=" << (sum_us_d4 / 20.0)
             << " us (" << (sum_exp_d4 / 20) << " nodos) | Speedup CCH/Dijkstra="
             << setprecision(1) << (sum_us_d4 / max(1.0, sum_us_cch)) << "x\n";

        // 6B: MST Kruskal vs Prim sobre sector urbano de Puno
        const auto mst_k = region.core().calcularMstSector({-15.86, -70.05, -15.82, -70.00, 6000, false, 180.0});
        const auto mst_p = region.core().calcularMstSector({-15.86, -70.05, -15.82, -70.00, 6000, true, 180.0});
        const double mst_ahorro = mst_k.original_length_m > 0.0
                                      ? ((mst_k.original_length_m - mst_k.total_length_m) / mst_k.original_length_m * 100.0)
                                      : 0.0;
        cout << "6B MST Sector Puno: orig=" << setprecision(2) << (mst_k.original_length_m / 1000.0)
             << " km -> MST=" << (mst_k.total_length_m / 1000.0) << " km (ahorro=" << mst_ahorro
             << "%, aristas=" << mst_k.edges_selected << ", comp=" << mst_k.components << ") | Kruskal="
             << setprecision(1) << mst_k.compute_time_us << " us | Prim=" << mst_p.compute_time_us << " us\n";

        // 6C: Bellman-Ford Energetico en descenso Alto Puno -> Lago
        const auto sn_top = region.core().mapMatch(-15.8140, -70.0420, -1.0, 500.0, 0);
        const auto sn_low = region.core().mapMatch(-15.8400, -70.0190, -1.0, 500.0, 0);
        if (sn_top.found && sn_low.found) {
            routing_core::ProjectedStop st_o{1, 0, sn_top.edge_id, sn_top.fraction_t, sn_top.proj_lat, sn_top.proj_lon};
            routing_core::ProjectedStop st_d{2, 0, sn_low.edge_id, sn_low.fraction_t, sn_low.proj_lat, sn_low.proj_lon};
            const auto er = region.core().calcularRutaEnergeticaBellmanFord(st_o, st_d, 0, {});
            cout << "6C Bellman-Ford Energetico (Alto Puno->Lago): neto=" << setprecision(1) << er.total_energy_wh
                 << " Wh | regen=" << er.regen_recovered_wh << " Wh | aristas_neg=" << er.negative_edges_traversed
                 << " | tiempo=" << setprecision(2) << (er.compute_time_us / 1000.0) << " ms (V_sub="
                 << er.subgraph_nodes << ")\n";
        }

        // 6D: Knapsack Asfaltado Municipal
        const auto pav = region.core().optimizarPresupuestoAsfaltado(-15.86, -70.05, -15.82, -70.00, 1500000.0, 60);
        cout << "6D Knapsack Asfaltado (S/ 1.5M): proy=" << pav.selected.size() << "/" << pav.total_candidates
             << " | usado=S/ " << setprecision(0) << pav.used_budget_soles << " | impacto=" << setprecision(1)
             << pav.total_impact << " (cota LP=" << pav.fractional_upper_bound << ") | tiempo="
             << pav.compute_time_us << " us\n";
    }

    // 6E: Escalabilidad Nacional (Escala Peru: 300k por defecto o 3,000,000 nodos con --scale-peru)
    {
        const uint32_t rows = run_scale_peru ? 1500u : 500u;
        const uint32_t cols = run_scale_peru ? 2000u : 600u;
        const uint32_t total_n = rows * cols;
        const uint32_t total_e = (rows * (cols - 1)) + ((rows - 1) * cols);

        auto tg0 = Reloj::now();
        routing_core::BaseGraphData bg;
        bg.lat_e6.resize(total_n);
        bg.lon_e6.resize(total_n);
        bg.elev_m.assign(total_n, 2500);
        for (uint32_t r = 0; r < rows; ++r) {
            for (uint32_t c = 0; c < cols; ++c) {
                const uint32_t idx = r * cols + c;
                bg.lat_e6[idx] = static_cast<int32_t>((-18.0 + (18.0 * r) / rows) * 1e6);
                bg.lon_e6[idx] = static_cast<int32_t>((-81.0 + (12.0 * c) / cols) * 1e6);
            }
        }
        bg.edge_u.reserve(total_e);
        bg.edge_v.reserve(total_e);
        bg.edge_m.reserve(total_e);
        bg.edge_t.reserve(total_e);
        bg.edge_clase.assign(total_e, 4);
        bg.edge_via.assign(total_e, 0);
        bg.edge_name.assign(total_e, 0);
        bg.geom_head.assign(total_e + 1, 0);
        bg.pool_names.push_back("Red_Nacional_Peru");
        for (uint32_t r = 0; r < rows; ++r) {
            for (uint32_t c = 0; c < cols; ++c) {
                const uint32_t u = r * cols + c;
                if (c + 1 < cols) {
                    bg.edge_u.push_back(u);
                    bg.edge_v.push_back(u + 1);
                    bg.edge_m.push_back(500.0f);
                    bg.edge_t.push_back(30.0f);
                }
                if (r + 1 < rows) {
                    bg.edge_u.push_back(u);
                    bg.edge_v.push_back(u + cols);
                    bg.edge_m.push_back(500.0f);
                    bg.edge_t.push_back(30.0f);
                }
            }
        }

        routing_core::GrafoVialCSR peru_g;
        peru_g.cargarBase(std::move(bg));
        auto tg1 = Reloj::now();
        const double build_ms = chrono::duration<double, milli>(tg1 - tg0).count();

        const size_t csr_bytes = peru_g.edgesOut().size() * sizeof(routing_core::EdgeCSR) +
                                 peru_g.headOut().size() * sizeof(uint32_t) +
                                 peru_g.headIn().size() * sizeof(uint32_t) +
                                 static_cast<size_t>(total_n) * (4 + 4 + 2);
        const double csr_mb = static_cast<double>(csr_bytes) / (1024.0 * 1024.0);

        routing_core::BidirectionalAStarAccelerator astar_p;
        routing_core::PointToPointPath p_peru;
        auto tq0 = Reloj::now();
        astar_p.shortestPathOneToOne(
            peru_g,
            routing_core::ProjectedStop{1, 1},
            routing_core::ProjectedStop{2, static_cast<int32_t>(total_n)},
            0,
            false,
            p_peru);
        auto tq1 = Reloj::now();
        const double q_ms = chrono::duration<double, milli>(tq1 - tq0).count();

        cout << "6E Escala Nacional (" << total_n << " nodos, " << peru_g.edgesOut().size()
             << " aristas dir EdgeCSR): build=" << setprecision(1) << build_ms
             << " ms | RAM CSR=" << csr_mb << " MB (" << setprecision(1) << (static_cast<double>(csr_bytes) / total_n)
             << " B/nodo) | A* Bidir punta-a-punta=" << q_ms << " ms (found=" << (p_peru.found ? "OK" : "ERR")
             << ", exp=" << p_peru.nodes_expanded << " nodos)\n";
    }
    return 0;
}
