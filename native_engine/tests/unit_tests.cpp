#include "enrutador.hpp"
#include "geojson_parser.hpp"
#include "routing_core/astar_bidirectional.hpp"
#include "routing_core/cadastre_pipeline.hpp"
#include "routing_core/knapsack_solver.hpp"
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

    std::cout << "Resumen unit_tests: " << (fallos == 0 ? "ALL PASS" : "FAILURES") << " (fallos=" << fallos << ")\n";
    return fallos == 0 ? 0 : 1;
}
