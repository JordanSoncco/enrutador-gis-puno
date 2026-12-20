#include "enrutador.hpp"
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

        const vector<string> fuzzy_queries = {"azngaro", "julica", "ayavri"};
        auto tf0 = Reloj::now();
        size_t total_fuzzy = 0;
        for (int rep = 0; rep < 20; ++rep) {
            for (const auto& fq : fuzzy_queries) {
                total_fuzzy += region.core().buscarPrefijo(fq, routing_core::SEARCH_ALL_MASK, 8).size();
            }
        }
        auto tf1 = Reloj::now();
        const double us_fuzzy = chrono::duration<double, micro>(tf1 - tf0).count() / (20.0 * fuzzy_queries.size());
        cout << "Respaldo Damerau-Levenshtein (PD): " << fixed << setprecision(2) << us_fuzzy
             << " us/query | hits=" << total_fuzzy << " | SCC vehicular principal: "
             << region.core().grafo().mainVehicularSccSize() << "/"
             << region.core().grafo().baseNodeCount() << " nodos\n";

        cout << "\n=== BENCHMARK 5: MODO REPARTIDOR (SIMULATED ANNEALING + 2-OPT vs TSP VORAZ EN PUNO) ===\n";
        routing_core::DijkstraCSRAccelerator b5_dijk;
        for (int n_tsp : {10, 15, 20, 30}) {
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
            cout << "TSP N=" << setw(2) << n_tsp
                 << " (SA+2-opt): " << setprecision(2) << (op.compute_time_us / 1000.0)
                 << " ms | km=" << (op.total_cost / 1000.0)
                 << " vs Voraz=" << (gr.total_cost / 1000.0) << " (" << setprecision(2) << mejora << "% ahorro)\n";
        }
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

        routing_core::DijkstraCSRAccelerator dijk_p;
        routing_core::PointToPointPath p_peru;
        auto tq0 = Reloj::now();
        dijk_p.shortestPathOneToOne(
            peru_g,
            routing_core::ProjectedStop{1, 1},
            routing_core::ProjectedStop{2, static_cast<int32_t>(total_n)},
            0,
            false,
            p_peru);
        auto tq1 = Reloj::now();
        const double q_ms = chrono::duration<double, milli>(tq1 - tq0).count();

        cout << "Escala Nacional (" << total_n << " nodos, " << peru_g.edgesOut().size()
             << " aristas dir EdgeCSR): build=" << setprecision(1) << build_ms
             << " ms | RAM CSR=" << csr_mb << " MB (" << setprecision(1) << (static_cast<double>(csr_bytes) / total_n)
             << " B/nodo) | Dijkstra Min-Heap punta-a-punta=" << q_ms << " ms (found=" << (p_peru.found ? "OK" : "ERR")
             << ", exp=" << p_peru.nodes_expanded << " nodos)\n";
    }
    return 0;
}
