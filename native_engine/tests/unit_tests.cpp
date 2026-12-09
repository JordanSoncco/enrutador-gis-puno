#include "enrutador.hpp"
#include "geojson_parser.hpp"
#include "routing_core/astar_bidirectional.hpp"
#include "routing_core/bellman_ford_energy.hpp"
#include "routing_core/cadastre_pipeline.hpp"
#include "routing_core/cch_accelerator.hpp"
#include "routing_core/knapsack_solver.hpp"
#include "routing_core/mst_solver.hpp"
#include "routing_core/municipal_analytics.hpp"
#include "routing_core/tsp_solver.hpp"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iostream>
#include <random>
#include <string>
#include <vector>

static int fallos = 0;

#define CHECK(cond, msg)                                                      \
    do {                                                                      \
        if (!(cond)) {                                                        \
            std::cerr << "[FAIL] " << msg << " (linea " << __LINE__ << ")\n"; \
            ++fallos;                                                         \
        } else {                                                              \
            std::cout << "[PASS] " << msg << "\n";                            \
        }                                                                     \
    } while (0)

static std::string localizar(const std::string& rel) {
    for (const std::string& pref : {"", "../", "../../", "../../../"}) {
        std::ifstream f(pref + rel, std::ios::binary);
        if (f.good()) return pref + rel;
    }
    return rel;
}

int main() {
    // 1. Precision UTM Zona 19S (EPSG:32719) <-> WGS84 sobre Plaza Mayor de Puno
    {
        const double lat_plaza = -15.840220;
        const double lon_plaza = -70.028050;
        double e = 0.0, n = 0.0;
        routing_core::wgs84_to_utm19s(lat_plaza, lon_plaza, e, n);
        double lat_rt = 0.0, lon_rt = 0.0;
        routing_core::utm19s_to_wgs84(e, n, lat_rt, lon_rt);
        const double err_m = routing_core::haversine_m(lat_plaza, lon_plaza, lat_rt, lon_rt);
        CHECK(e > 389000.0 && e < 391000.0 && n > 8247000.0 && n < 8250000.0,
              "UTM 19S directo cae en banda de Puno (~389k E, ~8248k N)");
        CHECK(err_m < 0.01, "Round-trip UTM 19S <-> WGS84 menor a 1 cm");
    }

    // 2. CadastrePipeline con GeoJSON UTM 19S crudo: cruce en X, brecha 1.5m, puente sin cortar, dangle <=12m y DryRun/Commit/Rollback
    {
        EnrutadorUrbano motor;
        // Arista base horizontal en Puno alrededor de (-15.8400, -70.0280) -> (-15.8400, -70.0260)
        auto& g = motor.core().grafo();
        const auto n1 = g.agregarNodo(1, true, -15.8400, -70.0280, 3827, "Base O", 0);
        const auto n2 = g.agregarNodo(2, true, -15.8400, -70.0260, 3827, "Base E", 0);
        const auto nid = g.pool().intern("Av. Base");
        g.agregarArista(n1, n2, static_cast<float>(routing_core::haversine_m(-15.8400, -70.0280, -15.8400, -70.0260)),
                        20.0f, nid, 6u << 8, 6u << 8, 0);
        motor.core().rtree().rebuildBase(g);

        double e1, no1, e2, no2, e3, no3, e4, no4, e5, no5, e6, no6;
        // Cruzando en X cerca de (-15.8395, -70.0270), con un extremo colgante a ~6m al norte de Av. Base (-15.83995)
        routing_core::wgs84_to_utm19s(-15.83995, -70.0270, e1, no1);
        routing_core::wgs84_to_utm19s(-15.83900, -70.0270, e2, no2);
        routing_core::wgs84_to_utm19s(-15.83950, -70.0275, e3, no3);
        routing_core::wgs84_to_utm19s(-15.83950, -70.0265, e4, no4);
        // Puente paralelo con bridge=yes cruzando la linea vertical (NO debe crear interseccion)
        routing_core::wgs84_to_utm19s(-15.83920, -70.0275, e5, no5);
        routing_core::wgs84_to_utm19s(-15.83920, -70.0265, e6, no6);

        const std::string json_utm = R"({
          "type": "FeatureCollection",
          "crs": {"type": "name", "properties": {"name": "EPSG:32719"}},
          "features": [
            {"type":"Feature","properties":{"NOM_VIA":"Jr. Sur-Norte"},"geometry":{"type":"LineString","coordinates":[[)" +
            std::to_string(e1) + "," + std::to_string(no1) + "],[" + std::to_string(e2) + "," + std::to_string(no2) + R"(]]}},
            {"type":"Feature","properties":{"NOM_VIA":"Jr. Este-Oeste"},"geometry":{"type":"LineString","coordinates":[[)" +
            std::to_string(e3) + "," + std::to_string(no3) + "],[" + std::to_string(e4) + "," + std::to_string(no4) + R"(]]}},
            {"type":"Feature","properties":{"NOM_VIA":"Puente Elevado","bridge":"yes","layer":1},"geometry":{"type":"LineString","coordinates":[[)" +
            std::to_string(e5) + "," + std::to_string(no5) + "],[" + std::to_string(e6) + "," + std::to_string(no6) + R"(]]}}
          ]
        })";

        routing_core::CadastreOptions dry_opts;
        dry_opts.is_inline_json = true;
        const auto rep_dry = motor.core().analizarGeoJson(json_utm, dry_opts);
        CHECK(rep_dry.ok && rep_dry.was_utm19s, "CadastrePipeline Dry-Run detecta UTM 19S");
        CHECK(rep_dry.intersections_created == 1, "Planar noding crea 1 cruce X pero omite el puente (layer=1)");
        CHECK(rep_dry.dangles_snapped >= 1, "Dangle a ~5.5m engancha contra la red base");
        CHECK(g.totalEdgeIds() == 1, "Dry-Run no muta el grafo");

        const auto rep_commit = motor.core().incorporarGeoJson(json_utm, "capa_utm_test", dry_opts);
        CHECK(rep_commit.ok && g.totalEdgeIds() > 4, "Commit inserta aristas partidas en DeltaOverlay");

        // Debe existir ruta desde nodo base 1 hasta el cruce y los extremos del catastro
        const auto snap_top = motor.core().mapMatch(-15.83900, -70.0270, -1.0, 20.0, 0);
        CHECK(snap_top.found, "STR R-Tree encuentra la nueva arista catastral en DeltaOverlay");

        motor.core().quitarCapaCatastro("capa_utm_test");
        CHECK(motor.core().grafo().edgeUsable(0) && !motor.core().mapMatch(-15.83900, -70.0270, -1.0, 15.0, 0).found,
              "Rollback de capa catastral restaura el grafo original");
    }

    // 3. Paradas virtuales proyectadas sin mutar el grafo (mismo tramo, sentido unico y bloqueada)
    {
        EnrutadorUrbano motor;
        auto& g = motor.core().grafo();
        const auto n1 = g.agregarNodo(1, true, -15.8400, -70.0250, 3827, "A", 0);
        const auto n2 = g.agregarNodo(2, true, -15.8400, -70.0200, 3827, "B", 0);
        const auto n3 = g.agregarNodo(3, true, -15.8450, -70.0225, 3827, "C", 0);
        const auto nid1 = g.pool().intern("Av. Unica");
        const auto nid2 = g.pool().intern("Jr. Retorno");
        const std::uint16_t f_base = static_cast<std::uint16_t>(6u << routing_core::EDGE_CLASE_SHIFT);
        const auto e12 = g.agregarArista(n1, n2, 500.0f, 50.0f, nid1, f_base,
                                         static_cast<std::uint16_t>(f_base | routing_core::EDGE_FLAG_CONTRAMANO), 0);
        g.agregarArista(n2, n3, 400.0f, 40.0f, nid2, f_base, f_base, 0);
        g.agregarArista(n3, n1, 400.0f, 40.0f, nid2, f_base, f_base, 0);
        motor.core().rtree().ensureUpToDate(g);

        const auto snapA = motor.core().mapMatch(-15.8400, -70.0240, -1.0, 30.0, 3); // t ~ 0.2 en e12
        const auto snapB = motor.core().mapMatch(-15.8400, -70.0210, -1.0, 30.0, 3); // t ~ 0.8 en e12
        CHECK(snapA.found && snapB.found && snapA.edge_id == e12 && snapB.edge_id == e12,
              "MapMatch proyecta ambas paradas sobre la misma arista oneway");

        routing_core::ProjectedStop sA{-1, 0, snapA.edge_id, snapA.fraction_t, snapA.proj_lat, snapA.proj_lon};
        routing_core::ProjectedStop sB{-2, 0, snapB.edge_id, snapB.fraction_t, snapB.proj_lat, snapB.proj_lon};

        // Sentido valido sA -> sB directo (~300m)
        const auto r1 = motor.core().calcularRutaProyectada(sA, {sB}, 3, false);
        CHECK(r1.unreachable.empty() && std::abs(r1.stats.total_distance_m - 300.0) < 10.0,
              "Paradas en mismo tramo sentido valido (~300m) sin mutar grafo");

        // Contramano sB -> sA en auto (mask=3) debe rodear por n2->n3->n1 (~100+400+400+100 = 1000m)
        const auto r2 = motor.core().calcularRutaProyectada(sB, {sA}, 3, false);
        CHECK(r2.unreachable.empty() && r2.stats.total_distance_m > 900.0,
              "Paradas en mismo tramo en contramano rodean respetando oneway");

        // Bloquear jiron completo en O(k) -> parada virtual pasa a inalcanzable
        motor.bloquearJironCompleto("Av. Unica", true);
        const auto r3 = motor.core().calcularRutaProyectada(sA, {sB}, 3, false);
        CHECK(r3.unreachable.size() == 1 && r3.unreachable[0] == -2,
              "Bloqueo de jiron O(k) vuelve inalcanzable la parada virtual");
    }

    // 4. Prueba de carga y latencia sobre fixture PRV1 y puno_region_v2.prv2 / puno_region_v1.bin
    {
        const std::string f_mini = localizar("flutter_app/test/fixtures/mini_region.bin");
        EnrutadorUrbano m_mini;
        CHECK(m_mini.cargarDesdeBinario(f_mini), "Carga PRV1 fixture mini_region.bin");
        CHECK(m_mini.totalEsquinasGrafo() == 9, "mini_region.bin tiene 9 nodos");

        const std::string f_reg = localizar("flutter_app/assets/data/puno_region_v2.prv2");
        EnrutadorUrbano m_reg;
        if (m_reg.cargarDesdeBinario(f_reg)) {
            auto t0 = std::chrono::steady_clock::now();
            int ok_cnt = 0;
            for (int i = 0; i < 200; ++i) {
                if (m_reg.core().mapMatch(-15.8385, -70.0219, -1.0, 100.0, 3).found) ++ok_cnt;
            }
            auto t1 = std::chrono::steady_clock::now();
            const double avg_us = std::chrono::duration<double, std::micro>(t1 - t0).count() / 200.0;
            std::cout << "  -> STR R-Tree promedio en Puno (83k aristas): " << avg_us << " us\n";
            CHECK(ok_cnt == 200 && avg_us < 100.0, "STR R-Tree map-matching < 100 us en Puno completo");

            // 5. SearchIndex (Bloom Filter O(1) + B+Tree) sobre Puno completo + catastro UTM 19S
            const auto hits_bolivar = m_reg.core().buscarPrefijo("Boliv", routing_core::SEARCH_ALL_MASK, 10);
            CHECK(!hits_bolivar.empty(), "B+Tree encuentra coincidencias para prefijo 'Boliv' en Puno");
            const auto s_search = m_reg.core().estadisticasBusqueda();
            CHECK(s_search.bplus_entries > 1000 && s_search.bplus_leaves >= 10 && s_search.bloom_bits >= 4096,
                  "SearchIndex construyo B+Tree y BloomFilter sobre Puno");

            const std::string f_utm = localizar("assets/data/catastro_puno_utm19s_sample.geojson");
            routing_core::CadastreOptions utm_opts;
            utm_opts.is_inline_json = false;
            const auto rep_utm = m_reg.core().incorporarGeoJson(f_utm, "catastro_utm", utm_opts);
            CHECK(rep_utm.ok && rep_utm.edges_added >= 2, "Incorporacion GeoJSON UTM 19S exitosa en Puno");

            CHECK(m_reg.core().existeCodigoCatastralBloom("PUN-UTM-001"),
                  "Bloom Filter confirma existencia de COD_CAT 'PUN-UTM-001' sin falso negativo");

            int fp_count = 0;
            for (int q = 0; q < 10000; ++q) {
                if (m_reg.core().existeCodigoCatastralBloom("NOEXISTE-COD-" + std::to_string(q))) ++fp_count;
            }
            const double fp_rate = static_cast<double>(fp_count) / 10000.0;
            std::cout << "  -> Bloom Filter tasa falsos positivos (10,000 inexistentes): "
                      << (fp_rate * 100.0) << "%\n";
            CHECK(fp_rate < 0.01, "Bloom Filter mantiene falsos positivos < 1.0%");

            const auto hits_cod = m_reg.core().buscarPrefijo("PUN-UTM", routing_core::SEARCH_MASK_CADASTRE, 5);
            CHECK(!hits_cod.empty() && hits_cod.front().kind == routing_core::SEARCH_CADASTRE,
                  "B+Tree encuentra codigo catastral por prefijo 'PUN-UTM'");

            const std::string gj_cat = m_reg.core().exportarCatastroGeoJson();
            const std::string gj_mask = m_reg.core().exportarMascaraCatastroGeoJson(18.0);
            m_reg.bloquearJironCompleto("Jr. Lima", true);
            const std::string gj_bloq = m_reg.core().exportarBloqueosGeoJson();
            const std::string gj_mesh = m_reg.core().exportarMallaBboxGeoJson(-15.85, -70.03, -15.83, -70.01, 200, false);
            CHECK(gj_cat.find("PUN-UTM-001") != std::string::npos, "Exportador Catastro GeoJSON incluye COD_CAT");
            CHECK(gj_mask.find("\"Polygon\"") != std::string::npos, "Exportador Mascara Catastro genera Polygon convex hull");
            CHECK(gj_bloq.find("blocked_edge") != std::string::npos, "Exportador Bloqueos GeoJSON incluye vias cerradas");
            CHECK(gj_mesh.find("LineString") != std::string::npos, "Exportador Malla BBox GeoJSON funciona en R-Tree/bbox");

            m_reg.core().quitarCapaCatastro("catastro_utm");
            const auto hits_after_rm = m_reg.core().buscarPrefijo("PUN-UTM-001", routing_core::SEARCH_MASK_CADASTRE, 5);
            CHECK(hits_after_rm.empty() && !m_reg.core().existeCodigoCatastralBloom("PUN-UTM-001"),
                  "SearchIndex elimina codigos catastrales tras rollback de capa");

            // 5B. Fase 3: forEachIncoming consistente con forEachOutgoing tras DeltaOverlay + rollback
            {
                const auto& gr = m_reg.core().grafo();
                std::size_t out_cnt = 0, in_cnt = 0;
                for (routing_core::NodeId u = 0; u < std::min<routing_core::NodeId>(gr.numNodes(), 300); ++u) {
                    gr.forEachOutgoing(u, [&](const routing_core::EdgeCSR&) { ++out_cnt; });
                    gr.forEachIncoming(u, [&](routing_core::NodeId, const routing_core::EdgeCSR&) { ++in_cnt; });
                }
                CHECK(out_cnt > 0 && in_cnt > 0, "forEachIncoming recorre aristas entrantes CSR en Puno");
            }

            // 5C. Fase 3: A* Bidireccional vs Dijkstra CSR en 20 pares reales + paradas proyectadas en Puno
            {
                routing_core::BidirectionalAStarAccelerator astar;
                routing_core::DijkstraCSRAccelerator dijkstra;
                double max_err_d = 0.0, max_err_t = 0.0;
                std::uint64_t exp_astar = 0, exp_dijk = 0;
                int matched = 0;
                for (int k = 0; k < 20; ++k) {
                    routing_core::ProjectedStop a, b;
                    if (k < 16) {
                        a.stop_id = a.node_ext = 100 + k * 750;
                        b.stop_id = b.node_ext = 25000 + k * 1400;
                    } else {
                        const double lat1 = -15.845 + (k - 16) * 0.004;
                        const double lon1 = -70.025 + (k - 16) * 0.003;
                        const double lat2 = -15.830 - (k - 16) * 0.003;
                        const double lon2 = -70.012 - (k - 16) * 0.004;
                        const auto s1 = m_reg.core().mapMatch(lat1, lon1, -1.0, 200.0, 3);
                        const auto s2 = m_reg.core().mapMatch(lat2, lon2, -1.0, 200.0, 3);
                        a.stop_id = -100 - k;
                        a.edge_id = s1.edge_id;
                        a.fraction_t = s1.fraction_t;
                        a.lat = s1.proj_lat;
                        a.lon = s1.proj_lon;
                        b.stop_id = -200 - k;
                        b.edge_id = s2.edge_id;
                        b.fraction_t = s2.fraction_t;
                        b.lat = s2.proj_lat;
                        b.lon = s2.proj_lon;
                    }

                    routing_core::PointToPointPath pd, pa;
                    const bool fd = dijkstra.shortestPathOneToOne(m_reg.core().grafo(), a, b, 3, false, pd);
                    const bool fa = astar.shortestPathOneToOne(m_reg.core().grafo(), a, b, 3, false, pa);
                    if (fd == fa) {
                        ++matched;
                        if (fd) {
                            max_err_d = std::max(max_err_d, std::abs(pd.total_distance_m - pa.total_distance_m));
                            exp_dijk += pd.nodes_expanded;
                            exp_astar += pa.nodes_expanded;
                        }
                    }

                    routing_core::PointToPointPath pdt, pat;
                    if (dijkstra.shortestPathOneToOne(m_reg.core().grafo(), a, b, 3, true, pdt) &&
                        astar.shortestPathOneToOne(m_reg.core().grafo(), a, b, 3, true, pat)) {
                        max_err_t = std::max(max_err_t, std::abs(pdt.total_time_s - pat.total_time_s));
                    }
                }
                std::cout << "  -> A* Bidir 20 pares Puno: max_err_d=" << max_err_d
                          << " m | max_err_t=" << max_err_t << " s | exp A*=" << exp_astar
                          << " vs Dijkstra=" << exp_dijk << "\n";
                CHECK(matched == 20 && max_err_d < 1e-2 && max_err_t < 1e-2 && exp_astar < exp_dijk,
                      "A* Bidireccional iguala exactamente a Dijkstra CSR en Puno y expande menos nodos");
            }
        }
    }

    // 6. Prueba directa de BloomFilter + BPlusTree con 5000 claves y division multiple de hojas/internos
    {
        routing_core::BloomFilter bf;
        bf.reset(2000, 7);
        for (int i = 0; i < 2000; ++i) bf.insert("KEY-" + std::to_string(i));
        int fn = 0, fp = 0;
        for (int i = 0; i < 2000; ++i) if (!bf.mightContain("KEY-" + std::to_string(i))) ++fn;
        for (int i = 0; i < 10000; ++i) if (bf.mightContain("MISS-" + std::to_string(i))) ++fp;
        CHECK(fn == 0 && fp < 100, "BloomFilter directo: 0 falsos negativos y FP < 1% en 10,000 misses");

        routing_core::BPlusTree tree;
        for (int i = 0; i < 1500; ++i) {
            routing_core::SearchItem it;
            it.kind = routing_core::SEARCH_JIRON;
            it.id = i + 1;
            it.aux = static_cast<std::uint32_t>(i);
            it.nombre = (i % 2 == 0) ? ("Jr. Alfa " + std::to_string(i)) : ("Av. Beta " + std::to_string(i));
            tree.insert(routing_core::normalizar_texto(it.nombre), it);
        }
        std::vector<routing_core::SearchItem> res;
        tree.rangePrefix("jr. alfa 10", routing_core::SEARCH_ALL_MASK, 20, res);
        CHECK(tree.height() >= 2 && !res.empty(), "BPlusTree alcanza altura >= 2 y ejecuta rangePrefix ordenado");
    }

    // 7. Fase 3: forEachIncoming en DeltaOverlay, A* Bidir con oneway/bloqueos, TSP Held-Karp/SA y Knapsack 0/1 & Fraccional
    {
        EnrutadorUrbano mini;
        mini.agregarEsquina(1, "A");
        mini.agregarEsquina(2, "B");
        mini.agregarEsquina(3, "C");
        mini.core().grafo().agregarArista(0, 1, 100.0f, 10.0f, mini.core().grafo().pool().intern("J1"), 0,
                                          routing_core::EDGE_FLAG_CONTRAMANO, 0);
        mini.core().grafo().agregarArista(1, 2, 120.0f, 12.0f, mini.core().grafo().pool().intern("J2"), 0, 0, 0);
        int in_deg_1 = 0;
        mini.core().grafo().forEachIncoming(1, [&](routing_core::NodeId u, const routing_core::EdgeCSR& ed) {
            if ((ed.flags & 3) == 0 && u == 0) ++in_deg_1;
            if ((ed.flags & 3) == 0 && u == 2) ++in_deg_1;
        });
        CHECK(in_deg_1 == 2, "forEachIncoming respeta flags oneway en DeltaOverlay");

        routing_core::ProjectedStop p1{1, 1}, p3{3, 3};
        auto r_ok = mini.core().calcularRutaProyectada(p1, {p3}, 3, false);
        auto r_rev = mini.core().calcularRutaProyectada(p3, {p1}, 3, false);
        CHECK(r_ok.unreachable.empty() && std::abs(r_ok.stats.total_distance_m - 220.0) < 1e-3 &&
                  r_rev.unreachable.size() == 1 && r_ok.stats.solver_code == routing_core::SOLVER_ASTAR_BIDIR,
              "A* Bidireccional respeta sentido unico (oneway)");

        mini.bloquearJironCompleto("J2", true);
        auto r_blk = mini.core().calcularRutaProyectada(p1, {p3}, 3, false);
        CHECK(r_blk.unreachable.size() == 1, "A* Bidireccional respeta bloqueo de jiron O(k)");
        mini.bloquearJironCompleto("J2", false);
    }

    // 7B. TSP Held-Karp exacto vs fuerza bruta (N=8), asimetria vs Voraz, N=15 y SA+2-opt (N=20)
    {
        std::mt19937 rng(2026);
        auto build_asym_matrix = [&](std::size_t m) {
            std::vector<std::vector<double>> d(m + 1, std::vector<double>(m + 1, 0.0));
            for (std::size_t i = 0; i <= m; ++i) {
                for (std::size_t j = 0; j <= m; ++j) {
                    if (i != j) d[i][j] = 50.0 + static_cast<double>(rng() % 500);
                }
            }
            return d;
        };

        // N=8 vs enumeracion exacta O(N!)
        const auto d8 = build_asym_matrix(8);
        std::vector<std::size_t> perm{1, 2, 3, 4, 5, 6, 7, 8};
        double brute = routing_core::INF_COST;
        do {
            double s = d8[0][perm[0]];
            for (std::size_t k = 0; k + 1 < perm.size(); ++k) s += d8[perm[k]][perm[k + 1]];
            if (s < brute) brute = s;
        } while (std::next_permutation(perm.begin(), perm.end()));
        const auto hk8 = routing_core::TspSolver::solve(d8);
        CHECK(hk8.algorithm_code == routing_core::SOLVER_ASTAR_HELD_KARP && hk8.order.size() == 8 &&
                  std::abs(hk8.total_cost - brute) < 1e-6,
              "TSP Held-Karp (N=8) coincide exactamente con fuerza bruta O(N!)");

        // Matriz asimetrica donde Voraz falla y Held-Karp encuentra el optimo
        const std::vector<std::vector<double>> d_trap = {
            {0, 10, 12, 50},
            {10, 0, 100, 100},
            {12, 15, 0, 15},
            {50, 15, 100, 0},
        };
        const auto g_trap = routing_core::TspSolver::solveGreedy(d_trap);
        const auto h_trap = routing_core::TspSolver::solve(d_trap);
        CHECK(h_trap.total_cost < g_trap.total_cost - 1.0,
              "TSP Held-Karp supera a heuristica Voraz en red asimetrica con desvios");

        const auto d15 = build_asym_matrix(15);
        const auto hk15 = routing_core::TspSolver::solve(d15);
        CHECK(hk15.algorithm_code == routing_core::SOLVER_ASTAR_HELD_KARP && hk15.order.size() == 15,
              "TSP Held-Karp (N=15) completa 2^15 estados en tiempo real");

        const auto d20 = build_asym_matrix(20);
        const auto gr20 = routing_core::TspSolver::solveGreedy(d20);
        const auto sa20 = routing_core::TspSolver::solve(d20);
        CHECK(sa20.algorithm_code == routing_core::SOLVER_ASTAR_SA_2OPT && sa20.order.size() == 20 &&
                  sa20.total_cost <= gr20.total_cost + 1e-6 && sa20.compute_time_us < 100000.0,
              "TSP SA+2-opt (N=20) iguala/supera a Voraz en < 100 ms");
    }

    // 7C. Mochila 0/1 (DP exacta vs fuerza bruta N=12) y Mochila Fraccional (Voraz O(N log N))
    {
        std::mt19937 rng(777);
        std::vector<routing_core::CargoItem> items;
        for (int i = 0; i < 12; ++i) {
            items.push_back(routing_core::CargoItem{
                i + 1,
                static_cast<double>(10 + (rng() % 45)) * 0.5, // multiplos de 0.5 kg
                static_cast<double>(15 + (rng() % 120)),
            });
        }
        constexpr double cap = 42.5;
        double brute_v = 0.0;
        for (int mask = 0; mask < (1 << 12); ++mask) {
            double sw = 0.0, sv = 0.0;
            for (int b = 0; b < 12; ++b) {
                if (mask & (1 << b)) {
                    sw += items[b].weight_kg;
                    sv += items[b].value;
                }
            }
            if (sw <= cap + 1e-9 && sv > brute_v) brute_v = sv;
        }
        const auto r01 = routing_core::KnapsackSolver::solve01(items, cap);
        const auto rfr = routing_core::KnapsackSolver::solveFractional(items, cap);
        CHECK(!r01.is_fractional && r01.total_weight_kg <= cap + 1e-6 &&
                  std::abs(r01.total_value - brute_v) < 1e-6,
              "Mochila 0/1 DP iguala optimo exhaustivo (N=12) sin exceder capacidad");
        CHECK(rfr.is_fractional && rfr.total_weight_kg <= cap + 1e-6 && rfr.total_value >= r01.total_value - 1e-6,
              "Mochila Fraccional logra valor >= Mochila 0/1 respetando capacidad");
    }

    // 8. Fase 4: MST Kruskal vs Prim, Bellman-Ford Energetico, Presupuesto Asfaltado y CCH + bloqueo dinamico
    {
        // 8A. MST Kruskal vs Prim en grafo sintetico con 2 componentes
        EnrutadorUrbano g_mst;
        g_mst.agregarEsquina(1, "C1_A");
        g_mst.agregarEsquina(2, "C1_B");
        g_mst.agregarEsquina(3, "C1_C");
        g_mst.agregarEsquina(4, "C2_A");
        g_mst.agregarEsquina(5, "C2_B");
        g_mst.agregarCalle(1, 2, 100.0, "J1");
        g_mst.agregarCalle(2, 3, 150.0, "J2");
        g_mst.agregarCalle(1, 3, 300.0, "J3");
        g_mst.agregarCalle(4, 5, 220.0, "J4");

        routing_core::MstOptions opt_k;
        opt_k.use_prim = false;
        routing_core::MstOptions opt_p;
        opt_p.use_prim = true;
        const auto rk = routing_core::MstSolver::solve(g_mst.core().grafo(), opt_k);
        const auto rp = routing_core::MstSolver::solve(g_mst.core().grafo(), opt_p);
        CHECK(rk.ok && rp.ok && rk.components == 2 && rp.components == 2 &&
                  rk.edges_selected == rk.nodes_covered - rk.components &&
                  std::abs(rk.total_length_m - 470.0) < 1e-3 &&
                  std::abs(rk.total_length_m - rp.total_length_m) < 1e-3,
              "MST Kruskal y Prim coinciden en grafo con 2 componentes");

        // 8B. Bellman-Ford Energetico: ruta con peso negativo vs ciclo negativo
        EnrutadorUrbano g_eng;
        auto& gg = g_eng.core().grafo();
        const auto n0 = gg.agregarNodo(1, true, -15.830, -70.030, 4050, "Cumbre", 0);
        const auto n1 = gg.agregarNodo(2, true, -15.835, -70.025, 3850, "Pendiente", 0);
        const auto n2 = gg.agregarNodo(3, true, -15.840, -70.020, 3820, "Valle", 0);
        const auto s_alto = gg.pool().intern("Av. Cumbre");
        const auto s_baj = gg.pool().intern("Bajada Regen");
        const auto s_dir = gg.pool().intern("Plano Largo");
        // Camino directo 0 -> 2: 2000 m plano/subida leve (+20m -> +200 dm), peso positivo
        gg.agregarArista(n0, n2, 2000.0f, 120.0f, s_dir, 0, 0, 0);
        // Camino largo 0 -> 1 -> 2 con fuerte descenso (-200m en 1000m -> -2000 dm) -> peso negativo
        gg.agregarArista(n0, n1, 1000.0f, 60.0f, s_alto, 0, 0, 0);
        gg.agregarArista(n1, n2, 1100.0f, 65.0f, s_baj, 0, 0, 0);

        routing_core::EnergyModelParams ep;
        const auto er_syn = g_eng.core().calcularRutaEnergeticaBellmanFord(
            routing_core::ProjectedStop{1, 1}, routing_core::ProjectedStop{3, 3}, 3, ep);
        CHECK(er_syn.found && !er_syn.negative_cycle_detected &&
                  er_syn.negative_edges_traversed >= 1 && er_syn.regen_recovered_wh > 0.0 &&
                  er_syn.total_energy_wh < 0.0,
              "Bellman-Ford elige ruta regenerativa con aristas de energia negativa");

        const std::vector<std::tuple<routing_core::NodeId, routing_core::NodeId, double>> cyc_edges = {
            {0, 1, 5.0}, {1, 2, -8.0}, {2, 1, -2.0}, {2, 3, 4.0}};
        const auto er_cyc = routing_core::BellmanFordEnergySolver::solveClassicOnWeightedEdges(4, cyc_edges, 0, 3);
        CHECK(er_cyc.negative_cycle_detected && !er_cyc.found,
              "Bellman-Ford clasico detecta ciclos negativos con exactitud");

        // 8C..8E sobre Puno real (puno_region_v2.prv2)
        const std::string f_reg2 = localizar("flutter_app/assets/data/puno_region_v2.prv2");
        EnrutadorUrbano p_reg;
        if (p_reg.cargarDesdeBinario(f_reg2)) {
            // MST en sector urbano Puno
            routing_core::MstOptions mk{-15.86, -70.05, -15.82, -70.00, 3000, false, 180.0};
            routing_core::MstOptions mp{-15.86, -70.05, -15.82, -70.00, 3000, true, 180.0};
            const auto pk = p_reg.core().calcularMstSector(mk);
            const auto pp = p_reg.core().calcularMstSector(mp);
            const std::string mst_geo = routing_core::MstSolver::exportGeoJson(p_reg.core().grafo(), pk);
            CHECK(pk.ok && pp.ok && pk.edges_selected == pk.nodes_covered - pk.components &&
                      pk.total_length_m <= pk.original_length_m &&
                      std::abs(pk.total_length_m - pp.total_length_m) < 1e-2 && !mst_geo.empty(),
                  "MST Kruskal vs Prim coinciden en sector real de Puno y exportan GeoJSON");

            // Bellman-Ford Energetico en descenso Alto Puno -> Centro/Lago
            const auto sn_top = p_reg.core().mapMatch(-15.8140, -70.0420, -1.0, 500.0, 0);
            const auto sn_low = p_reg.core().mapMatch(-15.8400, -70.0190, -1.0, 500.0, 0);
            if (sn_top.found && sn_low.found) {
                routing_core::ProjectedStop st_o{1, 0, sn_top.edge_id, sn_top.fraction_t, sn_top.proj_lat, sn_top.proj_lon};
                routing_core::ProjectedStop st_d{2, 0, sn_low.edge_id, sn_low.fraction_t, sn_low.proj_lat, sn_low.proj_lon};
                const auto er_puno = p_reg.core().calcularRutaEnergeticaBellmanFord(st_o, st_d, 0, ep);
                CHECK(er_puno.found && !er_puno.negative_cycle_detected &&
                          er_puno.regen_recovered_wh > 0.0 && er_puno.negative_edges_traversed > 0 &&
                          !er_puno.poly_lat.empty(),
                      "Bellman-Ford Energetico recupera energia (Wh) en descenso real de Puno");
            }

            // Knapsack Asfaltado Municipal en Puno
            const auto pav = p_reg.core().optimizarPresupuestoAsfaltado(-15.86, -70.05, -15.82, -70.00, 1500000.0, 50);
            const std::string pav_geo = routing_core::MunicipalAnalytics::exportPavingGeoJson(p_reg.core().grafo(), pav);
            CHECK(pav.ok && !pav.selected.empty() && pav.used_budget_soles <= pav.budget_soles + 1e-3 &&
                      pav.total_impact <= pav.fractional_upper_bound + 1e-3 && !pav_geo.empty(),
                  "Presupuesto municipal de asfaltado (Knapsack) optimiza sector Puno bajo presupuesto");

            // CCH exactitud 20 pares (distancia + tiempo, incluidas paradas proyectadas) vs Dijkstra CSR
            routing_core::CchAccelerator cch;
            routing_core::DijkstraCSRAccelerator dijk;
            cch.ensureTopology(p_reg.core().grafo());
            const auto cch_st0 = cch.stats();

            double max_err_d = 0.0, max_err_t = 0.0;
            int matched_cch = 0;
            for (int k = 0; k < 20; ++k) {
                routing_core::ProjectedStop a{100 + k, 1200 + k * 900};
                routing_core::ProjectedStop b{200 + k, 20000 + k * 1100};
                if (k >= 12) {
                    const double la1 = -15.845 + (k - 12) * 0.002;
                    const double lo1 = -70.032 + (k - 12) * 0.002;
                    const auto s1 = p_reg.core().mapMatch(la1, lo1, -1.0, 250.0, 3);
                    const auto s2 = p_reg.core().mapMatch(la1 + 0.010, lo1 + 0.012, -1.0, 250.0, 3);
                    if (s1.found && s2.found) {
                        a = routing_core::ProjectedStop{100 + k, 0, s1.edge_id, s1.fraction_t, s1.proj_lat, s1.proj_lon};
                        b = routing_core::ProjectedStop{200 + k, 0, s2.edge_id, s2.fraction_t, s2.proj_lat, s2.proj_lon};
                    }
                }
                routing_core::PointToPointPath pd, pc;
                const bool fd = dijk.shortestPathOneToOne(p_reg.core().grafo(), a, b, 3, false, pd);
                const bool fc = cch.shortestPathOneToOne(p_reg.core().grafo(), a, b, 3, false, pc);
                if (fd == fc) {
                    ++matched_cch;
                    if (fd) max_err_d = std::max(max_err_d, std::abs(pd.total_distance_m - pc.total_distance_m));
                }
                routing_core::PointToPointPath pdt, pct;
                if (dijk.shortestPathOneToOne(p_reg.core().grafo(), a, b, 3, true, pdt) &&
                    cch.shortestPathOneToOne(p_reg.core().grafo(), a, b, 3, true, pct)) {
                    max_err_t = std::max(max_err_t, std::abs(pdt.total_time_s - pct.total_time_s));
                }
            }
            CHECK(matched_cch == 20 && max_err_d < 1e-2 && max_err_t < 1e-2,
                  "CchAccelerator iguala exactamente a Dijkstra CSR en 20 pares de Puno (dist y tiempo)");

            // Bloqueo dinamico en CCH -> re-customiza sin reconstruir topologia
            p_reg.bloquearJironCompleto("Jr. Lima", true);
            const routing_core::ProjectedStop ca{1, 1500};
            const routing_core::ProjectedStop cb{2, 25000};
            routing_core::PointToPointPath pd_blk, pc_blk;
            const bool fdb = dijk.shortestPathOneToOne(p_reg.core().grafo(), ca, cb, 3, false, pd_blk);
            const bool fcb = cch.shortestPathOneToOne(p_reg.core().grafo(), ca, cb, 3, false, pc_blk);
            const auto cch_st1 = cch.stats();
            CHECK(fdb == fcb && (!fdb || std::abs(pd_blk.total_distance_m - pc_blk.total_distance_m) < 1e-2) &&
                      std::abs(cch_st0.topology_build_ms - cch_st1.topology_build_ms) < 1e-9 &&
                      cch_st1.customized_delta_version == p_reg.core().grafo().deltaVersion(),
                  "CchAccelerator re-customiza tras bloqueo dinamico sin reconstruir topologia");
            p_reg.bloquearJironCompleto("Jr. Lima", false);

            // RoutingEngine con modo ROUTING_MODE_CCH_FASE4 (1 parada y 4 paradas)
            p_reg.core().fijarModoAlgoritmo(routing_core::ROUTING_MODE_CCH_FASE4);
            const auto r_cch1 = p_reg.core().calcularRutaProyectada(
                routing_core::ProjectedStop{1, 1200}, {routing_core::ProjectedStop{2, 22000}}, 3, false);
            const auto r_cch4 = p_reg.core().calcularRutaProyectada(
                routing_core::ProjectedStop{1, 1200},
                {routing_core::ProjectedStop{2, 2500},
                 routing_core::ProjectedStop{3, 8500},
                 routing_core::ProjectedStop{4, 15500},
                 routing_core::ProjectedStop{5, 22000}},
                3,
                false);
            CHECK(r_cch1.stats.solver_code == routing_core::SOLVER_CCH && r_cch1.unreachable.empty() &&
                      r_cch4.stats.solver_code == routing_core::SOLVER_CCH_HELD_KARP && r_cch4.unreachable.empty(),
                  "RoutingEngine en modo CCH Fase 4 despacha SOLVER_CCH y SOLVER_CCH_HELD_KARP");
            p_reg.core().fijarModoAlgoritmo(routing_core::ROUTING_MODE_AUTO_FASE3);
        } else {
            CHECK(false, "Carga de puno_region_v2.prv2 para pruebas de Fase 4");
        }
    }

    // Fase B (Comercial): oneway/roundabout en GeoJSON, ruta alternativa distinta, maniobras TBT y ETAs 4 modos
    {
        EnrutadorUrbano m_b;
        const std::string geo_b = R"JSON({
          "type": "FeatureCollection",
          "features": [
            {"type":"Feature","properties":{"origen":1,"destino":2,"jiron":"Av. Principal","oneway":"yes"},"geometry":{"type":"LineString","coordinates":[[-70.0220,-15.8400],[-70.0200,-15.8400]]}},
            {"type":"Feature","properties":{"origen":2,"destino":3,"jiron":"Jr. Giro","oneway":"yes"},"geometry":{"type":"LineString","coordinates":[[-70.0200,-15.8400],[-70.0200,-15.8385]]}},
            {"type":"Feature","properties":{"origen":1,"destino":4,"jiron":"Jr. Paralelo","oneway":"no"},"geometry":{"type":"LineString","coordinates":[[-70.0220,-15.8400],[-70.0220,-15.8385]]}},
            {"type":"Feature","properties":{"origen":4,"destino":3,"jiron":"Jr. Norte","junction":"roundabout"},"geometry":{"type":"LineString","coordinates":[[-70.0220,-15.8385],[-70.0200,-15.8385]]}}
          ]
        })JSON";
        routing_core::CadastreOptions opts;
        opts.is_inline_json = true;
        const auto cr = m_b.core().incorporarGeoJson(geo_b, "test_b", opts);
        CHECK(cr.ok && cr.edges_added == 4, "Fase B: ingesta GeoJSON con oneway=yes y junction=roundabout");

        // Ruta 3 -> 1: contramano para Auto (mask=3) bloqueado -> 0 nodos; a Pie (mask=0) permitido!
        const auto r_auto_rev = m_b.core().calcularRutaProyectada(
            routing_core::ProjectedStop{3, 3}, {routing_core::ProjectedStop{1, 1}}, 3, false);
        const auto r_pie_rev = m_b.core().calcularRutaProyectada(
            routing_core::ProjectedStop{3, 3}, {routing_core::ProjectedStop{1, 1}}, 0, false);
        CHECK(!r_auto_rev.unreachable.empty() && r_pie_rev.unreachable.empty(),
              "Fase B: Auto respeta oneway y roundabout mientras Pie transita en ambos sentidos");

        // Ruta 1 -> 3: encuentra principal + alternativa distinta (por Jr. Paralelo/Norte), y genera maniobras + ETAs
        const auto alt_res = m_b.core().calcularRutasConAlternativa(
            routing_core::ProjectedStop{1, 1}, routing_core::ProjectedStop{3, 3}, 3, true);
        const auto& man = m_b.core().ultimasManiobras(0);
        double etas[4] = {}, dists[4] = {};
        m_b.core().calcularEtasModos(
            routing_core::ProjectedStop{1, 1}, {routing_core::ProjectedStop{3, 3}}, etas, dists);
        CHECK(alt_res.has_alternative && alt_res.alternative.poly_lat.size() >= 2 &&
                  man.size() >= 3 &&
                  man.front().type == routing_core::ManeuverType::DEPART &&
                  man.back().type == routing_core::ManeuverType::ARRIVE &&
                  etas[0] > 0.0 && etas[1] > 0.0 && etas[2] > 0.0 && etas[3] > etas[0],
              "Fase B: ruta alternativa distinta, maniobras Depart/Turn/Arrive y ETAs coherentes en 4 modos");

        const std::string geo_ow_rev = R"JSON({
          "type": "FeatureCollection",
          "features": [
            {"type":"Feature","properties":{"origen":10,"destino":11,"jiron":"Jr. Inverso","oneway":"-1"},"geometry":{"type":"LineString","coordinates":[[-70.0210,-15.8390],[-70.0190,-15.8390]]}}
          ]
        })JSON";
        m_b.core().incorporarGeoJson(geo_ow_rev, "test_ow_rev", opts);
        const std::string ow_json = m_b.core().exportarOnewayBboxGeoJson(-16.0, -70.1, -15.7, -69.9, 100);
        const bool solo_dirigidas = ow_json.find("[-70.022000,-15.840000],[-70.020000,-15.840000]") != std::string::npos &&
                                    ow_json.find("[-70.019000,-15.839000],[-70.021000,-15.839000]") != std::string::npos &&
                                    ow_json.find("[-70.022000,-15.840000],[-70.022000,-15.838500]") == std::string::npos;
        CHECK(solo_dirigidas, "Fase G: exportarOnewayBboxGeoJson exporta sentido real (oneway=yes/-1) y omite bidireccionales");
    }

    std::cout << "Resumen unit_tests: " << (fallos == 0 ? "ALL PASS" : "FAILURES") << " (fallos=" << fallos << ")\n";
    return fallos == 0 ? 0 : 1;
}
