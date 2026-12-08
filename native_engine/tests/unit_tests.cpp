#include "enrutador.hpp"
#include "geojson_parser.hpp"
#include "routing_core/cadastre_pipeline.hpp"

#include <cassert>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iostream>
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

    std::cout << "Resumen unit_tests: " << (fallos == 0 ? "ALL PASS" : "FAILURES") << " (fallos=" << fallos << ")\n";
    return fallos == 0 ? 0 : 1;
}
