#include "enrutador.hpp"
#include "geojson_parser.hpp"
#include "routing_core/cadastre_pipeline.hpp"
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

            // 5C. Dijkstra Min-Heap en Puno: distancia pura, tiempo ajustado por pendiente (>0) y desvio ante bloqueo
            {
                routing_core::DijkstraCSRAccelerator dijkstra;
                routing_core::ProjectedStop a{1, 100};
                routing_core::ProjectedStop b{2, 25000};
                routing_core::PointToPointPath pd, pt;
                const bool fd = dijkstra.shortestPathOneToOne(m_reg.core().grafo(), a, b, 3, false, pd);
                const bool ft = dijkstra.shortestPathOneToOne(m_reg.core().grafo(), a, b, 3, true, pt);
                CHECK(fd && ft && pd.total_distance_m > 0.0 && pt.total_time_s > 0.0 &&
                          pd.solver_code == routing_core::SOLVER_DIJKSTRA_CSR,
                      "Dijkstra Min-Heap calcula ruta optima en Puno (distancia y tiempo con pendiente positiva)");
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

    // 7. Digrafo CSR oneway + bloqueos + Dijkstra Min-Heap con ajuste positivo de pendiente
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
                  r_rev.unreachable.size() == 1 && r_ok.stats.solver_code == routing_core::SOLVER_DIJKSTRA_CSR,
              "Dijkstra Min-Heap respeta sentido unico (oneway)");

        mini.bloquearJironCompleto("J2", true);
        auto r_blk = mini.core().calcularRutaProyectada(p1, {p3}, 3, false);
        CHECK(r_blk.unreachable.size() == 1, "Dijkstra Min-Heap respeta bloqueo de jiron O(k)");
        mini.bloquearJironCompleto("J2", false);

        // Verificar ajuste de pendiente estrictamente positivo en subida y bajada
        const float c_flat = routing_core::costo_arista_dijkstra(100.0f, 10.0f, 0, true);
        const float c_up = routing_core::costo_arista_dijkstra(100.0f, 10.0f, 120, true);    // +12 m subida
        const float c_down = routing_core::costo_arista_dijkstra(100.0f, 10.0f, -120, true); // -12 m bajada
        CHECK(c_up > c_flat && c_down > 0.0f && c_down < c_flat,
              "costo_arista_dijkstra penaliza subidas y conserva pesos estrictamente positivos en bajadas");
    }

    // 7B. Modo Repartidor: Simulated Annealing + 2-opt (Unidad II) vs TSP Voraz (Unidad I)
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

        // Matriz asimetrica donde Voraz falla y SA + 2-opt encuentra la ruta optima
        const std::vector<std::vector<double>> d_trap = {
            {0, 10, 12, 50},
            {10, 0, 100, 100},
            {12, 15, 0, 15},
            {50, 15, 100, 0},
        };
        const auto g_trap = routing_core::TspSolver::solveGreedy(d_trap);
        const auto sa_trap = routing_core::TspSolver::solve(d_trap);
        CHECK(sa_trap.algorithm_code == routing_core::SOLVER_DIJKSTRA_SA_2OPT &&
                  sa_trap.total_cost < g_trap.total_cost - 1.0,
              "Simulated Annealing + 2-opt supera a TSP Voraz en red asimetrica");

        const auto d15 = build_asym_matrix(15);
        const auto gr15 = routing_core::TspSolver::solveGreedy(d15);
        const auto sa15 = routing_core::TspSolver::solve(d15);
        CHECK(sa15.algorithm_code == routing_core::SOLVER_DIJKSTRA_SA_2OPT && sa15.order.size() == 15 &&
                  sa15.total_cost <= gr15.total_cost + 1e-6 && sa15.compute_time_us < 100000.0,
              "TSP SA+2-opt (N=15) iguala/supera a Voraz en < 100 ms");

        const auto d20 = build_asym_matrix(20);
        const auto gr20 = routing_core::TspSolver::solveGreedy(d20);
        const auto sa20 = routing_core::TspSolver::solve(d20);
        CHECK(sa20.algorithm_code == routing_core::SOLVER_DIJKSTRA_SA_2OPT && sa20.order.size() == 20 &&
                  sa20.total_cost <= gr20.total_cost + 1e-6 && sa20.compute_time_us < 100000.0,
              "TSP SA+2-opt (N=20) iguala/supera a Voraz en < 100 ms");

        // Integracion en RoutingEngine sobre puno_region_v2.prv2: modo 0 (SA 2-opt) vs modo 1 (Voraz)
        const std::string f_reg2 = localizar("flutter_app/assets/data/puno_region_v2.prv2");
        EnrutadorUrbano p_reg;
        if (p_reg.cargarDesdeBinario(f_reg2)) {
            std::vector<routing_core::ProjectedStop> stops4 = {
                {2, 2500}, {3, 8500}, {4, 15500}, {5, 22000}};
            p_reg.core().fijarModoAlgoritmo(routing_core::ROUTING_MODE_DEFAULT);
            const auto r_sa = p_reg.core().calcularRutaProyectada({1, 1200}, stops4, 3, false);
            p_reg.core().fijarModoAlgoritmo(routing_core::ROUTING_MODE_DIJKSTRA_VORAZ);
            const auto r_gr = p_reg.core().calcularRutaProyectada({1, 1200}, stops4, 3, false);
            CHECK(r_sa.stats.solver_code == routing_core::SOLVER_DIJKSTRA_SA_2OPT &&
                      r_gr.stats.solver_code == routing_core::SOLVER_DIJKSTRA_VORAZ &&
                      r_sa.unreachable.empty() && r_sa.stats.total_distance_m <= r_gr.stats.total_distance_m + 1e-2,
                  "RoutingEngine despacha SOLVER_DIJKSTRA_SA_2OPT vs SOLVER_DIJKSTRA_VORAZ en Puno");
            p_reg.core().fijarModoAlgoritmo(routing_core::ROUTING_MODE_DEFAULT);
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

    // 8. Fase 2: SCC vehicular principal en Azangaro + ranking regional + respaldo Damerau-Levenshtein (PD)
    {
        const std::string f_reg2 = localizar("flutter_app/assets/data/puno_region_v2.prv2");
        EnrutadorUrbano p_f2;
        if (p_f2.cargarDesdeBinario(f_reg2)) {
            const auto& g = p_f2.core().grafo();
            CHECK(g.hasMainVehicularScc() && g.mainVehicularSccSize() > g.baseNodeCount() / 2,
                  "Fase 2: Kosaraju calcula SCC vehicular principal mayoritario en Region Puno");

            // Puntos de Azangaro que antes caian en arista aislada edge=44070
            const routing_core::ProjectedStop orig{7065, 7065};
            for (const auto& pt : std::vector<std::pair<double, double>>{{-14.90960, -70.19490}, {-14.90990, -70.19460}}) {
                const auto snap = p_f2.core().mapMatch(pt.first, pt.second, -1.0, 200.0, 3);
                routing_core::ProjectedStop dest;
                dest.stop_id = 200000;
                dest.node_ext = 0;
                dest.edge_id = snap.edge_id;
                dest.fraction_t = snap.fraction_t;
                dest.lat = snap.proj_lat;
                dest.lon = snap.proj_lon;
                const auto r = p_f2.core().calcularRutaProyectada(orig, {dest}, 3, true);
                CHECK(snap.found && r.unreachable.empty() && r.stats.total_distance_m > 0.0,
                      "Fase 2: mapMatch en Azangaro engancha a SCC principal y ruta es alcanzable");
            }

            // Ranking regional: ciudades Azangaro y Juliaca al inicio
            const auto h_az = p_f2.core().buscarPrefijo("azang", routing_core::SEARCH_ALL_MASK, 8);
            const auto h_ju = p_f2.core().buscarPrefijo("juliaca", routing_core::SEARCH_ALL_MASK, 8);
            const bool az_top = !h_az.empty() &&
                                routing_core::normalizar_texto(h_az.front().nombre) == "azangaro" &&
                                h_az.front().kind == routing_core::SEARCH_POI;
            const bool ju_top = !h_ju.empty() &&
                                routing_core::normalizar_texto(h_ju.front().nombre) == "juliaca" &&
                                h_ju.front().kind == routing_core::SEARCH_POI;
            CHECK(az_top && ju_top,
                  "Fase 2: Busqueda regional prioriza ciudades Azangaro y Juliaca en primera posicion");

            // Respaldo difuso Damerau-Levenshtein (PD) para errores de 1-2 letras
            const auto f_az = p_f2.core().buscarPrefijo("azngaro", routing_core::SEARCH_ALL_MASK, 8);
            const auto f_ju = p_f2.core().buscarPrefijo("julica", routing_core::SEARCH_ALL_MASK, 8);
            const auto f_ay = p_f2.core().buscarPrefijo("ayavri", routing_core::SEARCH_ALL_MASK, 8);
            const auto f_miss = p_f2.core().buscarPrefijo("zzz_inexistente", routing_core::SEARCH_ALL_MASK, 8);
            const bool ok_f_az = !f_az.empty() &&
                                 routing_core::normalizar_texto(f_az.front().nombre) == "azangaro" &&
                                 f_az.front().subtitulo.find("Coincidencia aproximada (PD)") != std::string::npos;
            const bool ok_f_ju = !f_ju.empty() &&
                                 routing_core::normalizar_texto(f_ju.front().nombre) == "juliaca" &&
                                 f_ju.front().subtitulo.find("Coincidencia aproximada (PD)") != std::string::npos;
            const bool ok_f_ay = !f_ay.empty() &&
                                 routing_core::normalizar_texto(f_ay.front().nombre) == "ayaviri" &&
                                 f_ay.front().subtitulo.find("Coincidencia aproximada (PD)") != std::string::npos;
            CHECK(ok_f_az && ok_f_ju && ok_f_ay && f_miss.empty(),
                  "Fase 2: Respaldo Damerau-Levenshtein PD corrige azngaro/julica/ayavri y rechaza zzz_inexistente");

            // Busqueda contextual de jirones por proximidad ("Jiron Vilcapaza" en Azangaro vs Juliaca)
            const auto v_az = p_f2.core().buscarPrefijo("Jiron Vilcapaza", routing_core::SEARCH_MASK_JIRON, 10,
                                                        true, -14.9096, -70.1956);
            const auto v_ju = p_f2.core().buscarPrefijo("Jiron Vilcapaza", routing_core::SEARCH_MASK_JIRON, 10,
                                                        true, -15.4932, -70.1356);
            const bool ok_v_az = !v_az.empty() &&
                                 routing_core::normalizar_texto(v_az.front().nombre).find("azangaro") != std::string::npos;
            const bool ok_v_ju = !v_ju.empty() &&
                                 routing_core::normalizar_texto(v_ju.front().nombre).find("juliaca") != std::string::npos;
            CHECK(ok_v_az && ok_v_ju,
                  "Fase H: Busqueda contextual prioriza Jr. Vilcapaza de Azangaro vs Juliaca segun puntoReferencia");
        }
    }

    // 9. Clustering espacial de jiron con mismo NameId en multiples ciudades (Azangaro vs Juliaca)
    {
        EnrutadorUrbano m_cl;
        auto& g = m_cl.core().grafo();
        const auto a1 = g.agregarNodo(1, true, -14.9095, -70.1955, 3860, "", 0);
        const auto a2 = g.agregarNodo(2, true, -14.9105, -70.1955, 3860, "", 0);
        const auto j1 = g.agregarNodo(3, true, -15.4930, -70.1355, 3824, "", 0);
        const auto j2 = g.agregarNodo(4, true, -15.4940, -70.1355, 3824, "", 0);
        const auto nid = g.pool().intern("Jirón Vilcapaza");
        g.agregarArista(a1, a2, 110.0f, 10.0f, nid, 0, 0, 0);
        g.agregarArista(j1, j2, 110.0f, 10.0f, nid, 0, 0, 0);

        const auto h_az = m_cl.core().buscarPrefijo("Jiron Vilcapaza", routing_core::SEARCH_MASK_JIRON, 8,
                                                    true, -14.9096, -70.1956);
        const auto h_ju = m_cl.core().buscarPrefijo("Jiron Vilcapaza", routing_core::SEARCH_MASK_JIRON, 8,
                                                    true, -15.4932, -70.1356);
        double lat_az = 0.0, lon_az = 0.0, lat_ju = 0.0, lon_ju = 0.0;
        std::uint32_t cnt_az = 0, cnt_ju = 0;
        const bool ok_c_az = m_cl.core().centroJiron("Jirón Vilcapaza", lat_az, lon_az, cnt_az, true, -14.9096, -70.1956);
        const bool ok_c_ju = m_cl.core().centroJiron("Jirón Vilcapaza", lat_ju, lon_ju, cnt_ju, true, -15.4932, -70.1356);
        CHECK(h_az.size() == 2 && h_ju.size() == 2 &&
                  routing_core::equirect_m(h_az.front().lat, h_az.front().lon, -14.9100, -70.1955) < 500.0 &&
                  routing_core::equirect_m(h_ju.front().lat, h_ju.front().lon, -15.4935, -70.1355) < 500.0 &&
                  ok_c_az && ok_c_ju &&
                  routing_core::equirect_m(lat_az, lon_az, -14.9100, -70.1955) < 500.0 &&
                  routing_core::equirect_m(lat_ju, lon_ju, -15.4935, -70.1355) < 500.0,
              "Fase H: Clustering espacial separa mismo jiron en multiples ciudades y centra en el cluster mas cercano");
    }

    // 10. Exportacion GeoJSON de jiron (multi-ciudad, avenida larga >4km) y arista individual (C++ y C ABI)
    {
        EnrutadorUrbano m_hl;
        auto& g = m_hl.core().grafo();
        const auto az1 = g.agregarNodo(10, true, -14.9090, -70.1955, 3860, "", 0);
        const auto az2 = g.agregarNodo(11, true, -14.9100, -70.1955, 3860, "", 0);
        const auto az3 = g.agregarNodo(12, true, -14.9110, -70.1955, 3860, "", 0);
        const auto ju1 = g.agregarNodo(20, true, -15.4930, -70.1355, 3824, "", 0);
        const auto ju2 = g.agregarNodo(21, true, -15.4940, -70.1355, 3824, "", 0);
        const auto nid_vilc = g.pool().intern("Jirón Vilcapaza");
        const auto eid_az1 = g.agregarArista(az1, az2, 110.0f, 10.0f, nid_vilc, 0, 0, 0);
        g.agregarArista(az2, az3, 115.0f, 10.0f, nid_vilc, 0, 0, 0);
        g.agregarArista(ju1, ju2, 120.0f, 11.0f, nid_vilc, 0, 0, 0);

        const auto aristas_vilc = g.aristasDeJiron(nid_vilc);
        const std::string gj_az = m_hl.core().exportarJironGeoJson("Jiron Vilcapaza", true, -14.9095, -70.1955);
        const std::string gj_ju = m_hl.core().exportarJironGeoJson("Jiron Vilcapaza", true, -15.4932, -70.1355);
        const std::string gj_edge = m_hl.core().exportarAristaGeoJson(eid_az1);
        CHECK(aristas_vilc.size() == 3 &&
                  gj_az.find("\"segments\":2") != std::string::npos &&
                  gj_az.find("\"bbox\":[") != std::string::npos &&
                  gj_az.find("-14.9") != std::string::npos &&
                  gj_az.find("-15.4") == std::string::npos &&
                  gj_ju.find("\"segments\":1") != std::string::npos &&
                  gj_ju.find("-15.4") != std::string::npos &&
                  gj_ju.find("-14.9") == std::string::npos &&
                  gj_edge.find("\"segments\":1") != std::string::npos &&
                  gj_edge.find("\"LineString\"") != std::string::npos,
              "Resaltado: exportarJironGeoJson separa Azangaro vs Juliaca y exportarAristaGeoJson emite LineString");

        // Avenida larga > 4 km (6 cuadras consecutivas de ~800 m): single-linkage la mantiene completa
        const auto nid_av = g.pool().intern("Av. Costanera Larga");
        routing_core::NodeId prev = g.agregarNodo(100, true, -15.8000, -70.0100, 3820, "", 0);
        for (int k = 1; k <= 6; ++k) {
            const auto nxt = g.agregarNodo(100 + k, true, -15.8000 - (k * 0.0072), -70.0100, 3820, "", 0);
            g.agregarArista(prev, nxt, 800.0f, 60.0f, nid_av, 0, 0, 0);
            prev = nxt;
        }
        const std::string gj_av = m_hl.core().exportarJironGeoJson("Av. Costanera Larga", true, -15.8020, -70.0100);
        CHECK(gj_av.find("\"segments\":6") != std::string::npos,
              "Resaltado: single-linkage mantiene completa avenida larga >4km (6 cuadras)");
    }

    // 11. Unificacion de ETA por modo con pendiente SRTM + invariante ETA(alternativa) >= ETA(principal)
    {
        // 11A. Formula tiempo_arista_modo_s: orden entre modos y asimetria subida/bajada
        const double t_auto = routing_core::tiempo_arista_modo_s(1000.0f, 112.5f, 5u, 0, routing_core::TransportMode::AUTO);
        const double t_moto = routing_core::tiempo_arista_modo_s(1000.0f, 112.5f, 5u, 0, routing_core::TransportMode::MOTO);
        const double t_bici = routing_core::tiempo_arista_modo_s(1000.0f, 112.5f, 5u, 0, routing_core::TransportMode::BICICLETA);
        const double t_pie  = routing_core::tiempo_arista_modo_s(1000.0f, 112.5f, 5u, 0, routing_core::TransportMode::CAMINANDO);
        CHECK(t_pie > t_bici && t_bici > t_moto && t_moto >= t_auto && t_auto > 0.0,
              "ETA unificado: en plano CAMINANDO > BICICLETA > MOTO >= AUTO");

        bool slope_ok = true;
        double ratio_up[4] = {};
        constexpr routing_core::TransportMode all_m[4] = {
            routing_core::TransportMode::AUTO,
            routing_core::TransportMode::MOTO,
            routing_core::TransportMode::BICICLETA,
            routing_core::TransportMode::CAMINANDO,
        };
        for (int i = 0; i < 4; ++i) {
            const double tf = routing_core::tiempo_arista_modo_s(100.0f, 11.25f, 5u, 0, all_m[i]);
            const double tu = routing_core::tiempo_arista_modo_s(100.0f, 11.25f, 5u, 100, all_m[i]);   // +10%
            const double td = routing_core::tiempo_arista_modo_s(100.0f, 11.25f, 5u, -100, all_m[i]);  // -10%
            if (!(tu > tf && tf > td && td > 0.0)) slope_ok = false;
            ratio_up[i] = tu / tf;
        }
        CHECK(slope_ok && ratio_up[2] > ratio_up[0] && ratio_up[3] > ratio_up[0],
              "ETA unificado: subidas penalizan y bajadas conservan peso >0 (mayor sensibilidad en Bici/Pie)");

        // 11B. Grafo sintetico plano (450m) vs cerro empinado (400m con +60m subida)
        EnrutadorUrbano m_hill;
        auto& g = m_hill.core().grafo();
        const auto nA = g.agregarNodo(1, true, -15.8400, -70.0250, 3827, "A", 0);
        const auto nB = g.agregarNodo(2, true, -15.8400, -70.0210, 3827, "B", 0);
        const auto nHill = g.agregarNodo(3, true, -15.8390, -70.0230, 3887, "Cerro", 0);
        const auto nFlat = g.agregarNodo(4, true, -15.8410, -70.0230, 3827, "Plano", 0);
        const auto id_hill = g.pool().intern("Jr. Subida Cerro");
        const auto id_flat = g.pool().intern("Av. Plana");
        const std::uint16_t f5 = static_cast<std::uint16_t>(5u << routing_core::EDGE_CLASE_SHIFT);
        g.agregarArista(nA, nHill, 200.0f, 22.5f, id_hill, f5, f5, 0);
        g.agregarArista(nHill, nB, 200.0f, 22.5f, id_hill, f5, f5, 0);
        g.agregarArista(nA, nFlat, 225.0f, 25.3f, id_flat, f5, f5, 0);
        g.agregarArista(nFlat, nB, 225.0f, 25.3f, id_flat, f5, f5, 0);

        const routing_core::ProjectedStop pA{1, 1}, pB{2, 2};
        const auto alt_bici = m_hill.core().calcularRutasConAlternativa(
            pA, pB, 2, true, routing_core::TransportMode::BICICLETA);
        const auto alt_pie = m_hill.core().calcularRutasConAlternativa(
            pA, pB, 0, true, routing_core::TransportMode::CAMINANDO);
        CHECK(alt_bici.has_alternative && alt_pie.has_alternative &&
                  alt_bici.primary.stats.total_distance_m > 440.0 &&
                  alt_bici.alternative.stats.total_time_s > alt_bici.primary.stats.total_time_s &&
                  alt_pie.primary.stats.total_distance_m > 440.0 &&
                  alt_pie.alternative.stats.total_time_s > alt_pie.primary.stats.total_time_s &&
                  alt_pie.alternative.stats.total_time_s > alt_bici.alternative.stats.total_time_s,
              "ETA unificado: Bici y Pie prefieren ruta plana sobre cerro y garantizan ETA(alt) > ETA(pri)");

        // 11C. Prueba real en puno_region_v2.prv2 (Bellavista/Av. Floral -> Arco Deustua y Parque Pino -> Costanera)
        const std::string f_reg3 = localizar("flutter_app/assets/data/puno_region_v2.prv2");
        EnrutadorUrbano m_puno;
        if (m_puno.cargarDesdeBinario(f_reg3)) {
            const std::vector<std::pair<std::pair<double, double>, std::pair<double, double>>> pares = {
                {{-15.8330, -70.0215}, {-15.8365, -70.0315}},  // Bellavista / Av. Floral -> Arco Deustua
                {{-15.8402, -70.0219}, {-15.8475, -70.0125}},  // Parque Pino -> Av. Costanera
            };
            bool all_modes_consistent = true;
            bool saw_alt_ordering = false;
            for (const auto& par : pares) {
                const auto sO = m_puno.core().mapMatch(par.first.first, par.first.second, -1.0, 250.0, 3);
                const auto sD = m_puno.core().mapMatch(par.second.first, par.second.second, -1.0, 250.0, 3);
                if (!sO.found || !sD.found) continue;
                routing_core::ProjectedStop o{1, 0, sO.edge_id, sO.fraction_t, sO.proj_lat, sO.proj_lon};
                routing_core::ProjectedStop d{2, 0, sD.edge_id, sD.fraction_t, sD.proj_lat, sD.proj_lon};

                double etas[4] = {}, dists[4] = {};
                m_puno.core().calcularEtasModos(o, {d}, etas, dists);
                double alt_times[4] = {0, 0, 0, 0};

                for (int mi = 0; mi < 4; ++mi) {
                    const auto m = all_m[mi];
                    const std::uint8_t mask = routing_core::mode_mask_for_transport(m);
                    const auto ar = m_puno.core().calcularRutasConAlternativa(o, d, mask, true, m);
                    if (ar.primary.unreachable.empty() && ar.primary.stats.total_distance_m > 0.0) {
                        if (std::abs(ar.primary.stats.total_time_s - etas[mi]) > 1e-2) {
                            all_modes_consistent = false;
                        }
                        if (ar.has_alternative) {
                            alt_times[mi] = ar.alternative.stats.total_time_s;
                            if (ar.alternative.stats.total_time_s + 1e-6 < ar.primary.stats.total_time_s) {
                                all_modes_consistent = false;
                            }
                            double sum_man = 0.0;
                            for (const auto& mv : m_puno.core().ultimasManiobras(1)) sum_man += mv.duration_s;
                            if (std::abs(sum_man - ar.alternative.stats.total_time_s) > 1.0) {
                                all_modes_consistent = false;
                            }
                        }
                    }
                }
                if (alt_times[0] > 0.0 && alt_times[2] > 0.0 && alt_times[3] > 0.0 &&
                    alt_times[3] > alt_times[2] && alt_times[2] > alt_times[0]) {
                    saw_alt_ordering = true;
                }
            }
            CHECK(all_modes_consistent && saw_alt_ordering,
                  "ETA unificado en Puno real: primary==etas[modo], alt>=primary, maniobras==alt y alt_pie > alt_bici > alt_auto");
        }
    }

    std::cout << "Resumen unit_tests: " << (fallos == 0 ? "ALL PASS" : "FAILURES") << " (fallos=" << fallos << ")\n";
    return fallos == 0 ? 0 : 1;
}
