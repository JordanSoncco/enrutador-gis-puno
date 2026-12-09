#include "ffi_bridge.h"
#include "enrutador.hpp"
#include "geojson_parser.hpp"
#include "routing_core/bellman_ford_energy.hpp"
#include "routing_core/cadastre_pipeline.hpp"
#include "routing_core/cch_accelerator.hpp"
#include "routing_core/knapsack_solver.hpp"
#include "routing_core/mst_solver.hpp"
#include "routing_core/municipal_analytics.hpp"

#include <algorithm>
#include <chrono>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace {

bool terminaCon(const std::string& texto, const std::string& sufijo) {
    if (texto.size() < sufijo.size()) return false;
    return texto.compare(texto.size() - sufijo.size(), sufijo.size(), sufijo) == 0;
}

void copiarCStrSeguro(char* dst, std::size_t cap, const std::string& src) {
    if (!dst || cap == 0) return;
    const std::size_t n = std::min(cap - 1, src.size());
    if (n > 0) std::memcpy(dst, src.data(), n);
    dst[n] = '\0';
}

void llenarCadastreReport(const routing_core::CadastreReport& r, MotorCadastreReport* out) {
    if (!out) return;
    std::memset(out, 0, sizeof(MotorCadastreReport));
    out->ok = r.ok ? 1 : 0;
    out->was_utm19s = r.was_utm19s ? 1 : 0;
    out->nodes_added = r.nodes_added;
    out->edges_added = r.edges_added;
    out->intersections_created = r.intersections_created;
    out->dangles_snapped = r.dangles_snapped;
    out->isolated_components = r.isolated_components;
    out->total_meters = r.total_meters;
    copiarCStrSeguro(out->detected_crs, sizeof(out->detected_crs), r.detected_crs);
    copiarCStrSeguro(out->error_message, sizeof(out->error_message), r.error_message);
}

routing_core::ProjectedStop aProjectedStop(const MotorStopPoint& s) {
    routing_core::ProjectedStop p;
    p.stop_id = s.stop_id;
    p.node_ext = s.node_ext;
    p.edge_id = s.edge_id;
    p.fraction_t = s.fraction_t;
    p.lat = s.lat;
    p.lon = s.lon;
    return p;
}

}  // namespace

extern "C" {

void* motor_crear() {
    try {
        auto motor = std::make_unique<EnrutadorUrbano>();
        return motor.release();
    } catch (...) {
        return nullptr;
    }
}

void motor_destruir(void* ptr) {
    try {
        std::unique_ptr<EnrutadorUrbano> owner(static_cast<EnrutadorUrbano*>(ptr));
    } catch (...) {
    }
}

bool motor_cargar_archivo(void* ptr, const char* ruta_archivo) {
    if (!ptr || !ruta_archivo) return false;
    try {
        auto* motor = static_cast<EnrutadorUrbano*>(ptr);
        const std::string ruta(ruta_archivo);
        if (terminaCon(ruta, ".geojson") || terminaCon(ruta, ".json")) {
            return GeoJsonParser::cargar(*motor, ruta);
        }
        if (terminaCon(ruta, ".prv2") || terminaCon(ruta, ".bin")) {
            return motor->cargarDesdeBinario(ruta);
        }
        return motor->cargarDesdeArchivo(ruta);
    } catch (...) {
        return false;
    }
}

bool motor_cargar_geojson(void* ptr, const char* ruta_archivo) {
    if (!ptr || !ruta_archivo) return false;
    try {
        auto* motor = static_cast<EnrutadorUrbano*>(ptr);
        return GeoJsonParser::cargar(*motor, std::string(ruta_archivo));
    } catch (...) {
        return false;
    }
}

void motor_agregar_esquina(void* ptr, int id, const char* nombre) {
    if (!ptr || !nombre) return;
    try {
        static_cast<EnrutadorUrbano*>(ptr)->agregarEsquina(id, std::string(nombre));
    } catch (...) {
    }
}

void motor_agregar_calle(void* ptr, int origen, int destino, double metros, const char* nombre_jiron) {
    if (!ptr) return;
    try {
        const std::string jiron = (nombre_jiron && nombre_jiron[0] != '\0')
                                      ? std::string(nombre_jiron)
                                      : std::string("Via_Local");
        static_cast<EnrutadorUrbano*>(ptr)->agregarCalle(origen, destino, metros, jiron);
    } catch (...) {
    }
}

void motor_bloquear_calle(void* ptr, int a, int b, bool estado) {
    if (!ptr) return;
    try {
        auto* motor = static_cast<EnrutadorUrbano*>(ptr);
        if (estado) motor->bloquearCalle(a, b);
        else motor->desbloquearCalle(a, b);
    } catch (...) {
    }
}

void motor_bloquear_esquina(void* ptr, int id, bool estado) {
    if (!ptr) return;
    try {
        static_cast<EnrutadorUrbano*>(ptr)->bloquearEsquina(id, estado);
    } catch (...) {
    }
}

void motor_bloquear_jiron(void* ptr, const char* nombre_jiron, bool estado) {
    if (!ptr || !nombre_jiron) return;
    try {
        static_cast<EnrutadorUrbano*>(ptr)->bloquearJironCompleto(std::string(nombre_jiron), estado);
    } catch (...) {
    }
}

int motor_calcular_recorrido(void* ptr, int inicio, const int* entregas, int num_entregas,
                             int* out_camino, int* out_num_camino,
                             int* out_inalcanzables, int* out_num_inalcanzables,
                             double* out_distancia) {
    if (!ptr || !entregas || num_entregas <= 0) {
        if (out_num_camino) *out_num_camino = 0;
        if (out_num_inalcanzables) *out_num_inalcanzables = 0;
        if (out_distancia) *out_distancia = 0.0;
        return 0;
    }
    try {
        auto* motor = static_cast<EnrutadorUrbano*>(ptr);
        const std::vector<int> vecEntregas(entregas, entregas + num_entregas);
        Recorrido r = motor->optimizarMultiplesEntregas(inicio, vecEntregas);

        if (out_camino) {
            for (std::size_t i = 0; i < r.camino.size(); ++i) out_camino[i] = r.camino[i];
        }
        if (out_num_camino) *out_num_camino = static_cast<int>(r.camino.size());
        if (out_inalcanzables) {
            for (std::size_t i = 0; i < r.inalcanzables.size(); ++i) out_inalcanzables[i] = r.inalcanzables[i];
        }
        if (out_num_inalcanzables) *out_num_inalcanzables = static_cast<int>(r.inalcanzables.size());
        if (out_distancia) *out_distancia = r.distanciaTotal;
        return static_cast<int>(r.camino.size());
    } catch (...) {
        if (out_num_camino) *out_num_camino = 0;
        if (out_num_inalcanzables) *out_num_inalcanzables = 0;
        if (out_distancia) *out_distancia = 0.0;
        return 0;
    }
}

bool motor_cargar_binario(void* ptr, const char* ruta_archivo) {
    if (!ptr || !ruta_archivo) return false;
    try {
        return static_cast<EnrutadorUrbano*>(ptr)->cargarDesdeBinario(std::string(ruta_archivo));
    } catch (...) {
        return false;
    }
}

void motor_agregar_calle_flags(void* ptr, int origen, int destino, double metros,
                               const char* nombre_jiron, int flags_via) {
    if (!ptr) return;
    try {
        static_cast<EnrutadorUrbano*>(ptr)->agregarCalleConFlags(
            origen, destino, metros, nombre_jiron ? std::string(nombre_jiron) : std::string(),
            static_cast<unsigned char>(flags_via));
    } catch (...) {
    }
}

void motor_eliminar_calle(void* ptr, int a, int b) {
    if (!ptr) return;
    try {
        static_cast<EnrutadorUrbano*>(ptr)->eliminarCalle(a, b);
    } catch (...) {
    }
}

void motor_fijar_modo(void* ptr, int mascara) {
    if (!ptr) return;
    try {
        static_cast<EnrutadorUrbano*>(ptr)->fijarMascaraModo(static_cast<unsigned char>(mascara));
    } catch (...) {
    }
}

int motor_calcular_recorrido_modo(void* ptr, int inicio, const int* entregas, int num_entregas,
                                  int* out_camino, int cap_camino, int* out_num_camino,
                                  int* out_inalcanzables, int* out_num_inalcanzables,
                                  double* out_distancia) {
    if (out_num_camino) *out_num_camino = 0;
    if (out_num_inalcanzables) *out_num_inalcanzables = 0;
    if (out_distancia) *out_distancia = 0.0;
    if (!ptr || !entregas || num_entregas <= 0) return 0;
    try {
        auto* motor = static_cast<EnrutadorUrbano*>(ptr);
        const std::vector<int> vecEntregas(entregas, entregas + num_entregas);
        Recorrido r = motor->optimizarMultiplesEntregasModo(inicio, vecEntregas);

        const int total = static_cast<int>(r.camino.size());
        if (out_camino && cap_camino > 0) {
            const int n = total < cap_camino ? total : cap_camino;
            for (int i = 0; i < n; ++i) out_camino[i] = r.camino[i];
        }
        if (out_num_camino) *out_num_camino = total;
        if (out_inalcanzables) {
            const int n = static_cast<int>(r.inalcanzables.size());
            for (int i = 0; i < n && i < num_entregas; ++i) out_inalcanzables[i] = r.inalcanzables[i];
        }
        if (out_num_inalcanzables) *out_num_inalcanzables = static_cast<int>(r.inalcanzables.size());
        if (out_distancia) *out_distancia = r.distanciaTotal;
        return total;
    } catch (...) {
        return 0;
    }
}

// =========================================================================
// C ABI v2
// =========================================================================

bool motor_map_match(void* ptr, double lat, double lon, double heading_deg,
                     double max_meters, int32_t mode_mask, MotorSnapResult* out_snap) {
    if (out_snap) std::memset(out_snap, 0, sizeof(MotorSnapResult));
    if (!ptr || !out_snap) return false;
    try {
        auto* motor = static_cast<EnrutadorUrbano*>(ptr);
        const routing_core::SnapResult sr = motor->core().mapMatch(
            lat, lon, heading_deg, max_meters, static_cast<std::uint8_t>(mode_mask));
        if (!sr.found) return false;
        out_snap->found = 1;
        out_snap->edge_id = sr.edge_id;
        out_snap->u_ext = sr.u_ext;
        out_snap->v_ext = sr.v_ext;
        out_snap->fraction_t = sr.fraction_t;
        out_snap->proj_lat = sr.proj_lat;
        out_snap->proj_lon = sr.proj_lon;
        out_snap->dist_m = sr.dist_m;
        out_snap->flags = sr.flags;
        out_snap->is_blocked = sr.is_blocked ? 1 : 0;
        return true;
    } catch (...) {
        return false;
    }
}

int32_t motor_calcular_ruta_proyectada(
    void* ptr,
    const MotorStopPoint* origin,
    const MotorStopPoint* deliveries,
    int32_t num_deliveries,
    int32_t mode_mask,
    bool optimize_time,
    int32_t* out_camino,
    int32_t cap_camino,
    double* out_poly_lat,
    double* out_poly_lon,
    int32_t cap_poly,
    int32_t* out_orden,
    int32_t cap_orden,
    int32_t* out_inalcanzables,
    int32_t cap_inalc,
    MotorRouteStats* out_stats) {
    if (out_stats) std::memset(out_stats, 0, sizeof(MotorRouteStats));
    if (!ptr || !origin || !deliveries || num_deliveries <= 0) return 0;
    try {
        auto* motor = static_cast<EnrutadorUrbano*>(ptr);
        std::vector<routing_core::ProjectedStop> targets;
        targets.reserve(static_cast<std::size_t>(num_deliveries));
        for (int32_t i = 0; i < num_deliveries; ++i) targets.push_back(aProjectedStop(deliveries[i]));

        const routing_core::RouteResult rr = motor->core().calcularRutaProyectada(
            aProjectedStop(*origin), targets, static_cast<std::uint8_t>(mode_mask), optimize_time);

        if (out_camino && cap_camino > 0) {
            const int32_t n = std::min<int32_t>(cap_camino, static_cast<int32_t>(rr.external_nodes.size()));
            for (int32_t i = 0; i < n; ++i) out_camino[i] = rr.external_nodes[i];
        }
        if (out_poly_lat && out_poly_lon && cap_poly > 0) {
            const int32_t n = std::min<int32_t>(cap_poly, static_cast<int32_t>(rr.poly_lat.size()));
            for (int32_t i = 0; i < n; ++i) {
                out_poly_lat[i] = rr.poly_lat[i];
                out_poly_lon[i] = rr.poly_lon[i];
            }
        }
        if (out_orden && cap_orden > 0) {
            const int32_t n = std::min<int32_t>(cap_orden, static_cast<int32_t>(rr.delivery_order.size()));
            for (int32_t i = 0; i < n; ++i) out_orden[i] = rr.delivery_order[i];
        }
        if (out_inalcanzables && cap_inalc > 0) {
            const int32_t n = std::min<int32_t>(cap_inalc, static_cast<int32_t>(rr.unreachable.size()));
            for (int32_t i = 0; i < n; ++i) out_inalcanzables[i] = rr.unreachable[i];
        }

        if (out_stats) {
            out_stats->total_distance_m = rr.stats.total_distance_m;
            out_stats->total_time_s = rr.stats.total_time_s;
            out_stats->compute_time_us = rr.stats.compute_time_us;
            out_stats->nodes_expanded = rr.stats.nodes_expanded;
            out_stats->num_camino = static_cast<int32_t>(rr.external_nodes.size());
            out_stats->num_poly = static_cast<int32_t>(rr.poly_lat.size());
            out_stats->num_orden = static_cast<int32_t>(rr.delivery_order.size());
            out_stats->num_inalcanzables = static_cast<int32_t>(rr.unreachable.size());
            out_stats->solver_code = rr.stats.solver_code;
        }
        return static_cast<int32_t>(rr.external_nodes.size());
    } catch (...) {
        return 0;
    }
}

bool motor_analizar_geojson_catastro(void* ptr, const char* ruta_o_json,
                                     bool es_inline_json,
                                     MotorCadastreReport* out_report) {
    if (!ptr || !ruta_o_json || !out_report) return false;
    try {
        routing_core::CadastreOptions opts;
        opts.is_inline_json = es_inline_json;
        opts.commit = false;
        const routing_core::CadastreReport r = static_cast<EnrutadorUrbano*>(ptr)->core().analizarGeoJson(
            std::string(ruta_o_json), opts);
        llenarCadastreReport(r, out_report);
        return r.ok;
    } catch (...) {
        return false;
    }
}

bool motor_incorporar_geojson_catastro(void* ptr, const char* ruta_o_json,
                                       bool es_inline_json,
                                       const char* layer_name,
                                       MotorCadastreReport* out_report) {
    if (!ptr || !ruta_o_json || !layer_name || !out_report) return false;
    try {
        routing_core::CadastreOptions opts;
        opts.is_inline_json = es_inline_json;
        opts.commit = true;
        const routing_core::CadastreReport r = static_cast<EnrutadorUrbano*>(ptr)->core().incorporarGeoJson(
            std::string(ruta_o_json), std::string(layer_name), opts);
        llenarCadastreReport(r, out_report);
        return r.ok;
    } catch (...) {
        return false;
    }
}

void motor_quitar_capa_catastro(void* ptr, const char* layer_name) {
    if (!ptr || !layer_name) return;
    try {
        static_cast<EnrutadorUrbano*>(ptr)->core().quitarCapaCatastro(std::string(layer_name));
    } catch (...) {
    }
}

int32_t motor_agregar_calle_manual(void* ptr, int32_t u_ext, int32_t v_ext,
                                   double lat_u, double lon_u,
                                   double lat_v, double lon_v,
                                   double metros, const char* nombre_jiron,
                                   int32_t flags_via, const char* layer_name,
                                   int32_t* out_u_ext, int32_t* out_v_ext) {
    if (!ptr) return -1;
    try {
        auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        auto& g = core.grafo();
        const std::string lname = (layer_name && layer_name[0]) ? std::string(layer_name) : std::string("manual");
        const std::uint32_t layer_id = (lname == "manual") ? 1u : 2u;

        const routing_core::NodeId nu = g.agregarNodo(u_ext, true, lat_u, lon_u, 3827, {}, layer_id);
        const routing_core::NodeId nv = g.agregarNodo(v_ext, true, lat_v, lon_v, 3827, {}, layer_id);
        const std::int32_t final_u = g.externoDeNodo(nu);
        const std::int32_t final_v = g.externoDeNodo(nv);
        if (out_u_ext) *out_u_ext = final_u;
        if (out_v_ext) *out_v_ext = final_v;

        const std::string jiron = (nombre_jiron && nombre_jiron[0]) ? std::string(nombre_jiron) : std::string("Via_Manual");
        const routing_core::NameId nid = g.pool().intern(jiron);
        const std::uint8_t clase = (flags_via & routing_core::VIA_PEATONAL) ? 8 : 6;
        const double dist = metros > 0.0 ? metros : routing_core::haversine_m(lat_u, lon_u, lat_v, lon_v);
        const float t_s = static_cast<float>(dist / routing_core::velocidad_clase_ms(clase));
        std::uint16_t fuv = static_cast<std::uint16_t>((clase << routing_core::EDGE_CLASE_SHIFT) |
                                                       routing_core::EDGE_FLAG_CATASTRO |
                                                       routing_core::EDGE_FLAG_MANUAL);
        if (flags_via & routing_core::VIA_PEATONAL) fuv |= routing_core::EDGE_FLAG_SOLO_PEATONAL;
        std::uint16_t fvu = fuv | ((flags_via & routing_core::VIA_SENTIDO_UNICO) ? routing_core::EDGE_FLAG_CONTRAMANO : 0);

        auto e6 = [](double v) { return static_cast<std::int32_t>(std::lround(v * 1e6)); };
        std::vector<std::int32_t> glat{e6(lat_u), e6(lat_v)};
        std::vector<std::int32_t> glon{e6(lon_u), e6(lon_v)};
        const routing_core::EdgeId eid = g.agregarArista(
            nu, nv, static_cast<float>(dist), t_s, nid, fuv, fvu, layer_id, std::move(glat), std::move(glon));
        core.rtree().ensureUpToDate(g);
        return static_cast<int32_t>(eid);
    } catch (...) {
        return -1;
    }
}

bool motor_obtener_info_arista(void* ptr, uint32_t edge_id,
                               int32_t* out_u_ext, int32_t* out_v_ext,
                               double* out_metros, uint32_t* out_flags,
                               char* out_jiron, int32_t cap_jiron) {
    if (!ptr) return false;
    try {
        const auto& g = static_cast<EnrutadorUrbano*>(ptr)->core().grafo();
        if (edge_id >= g.totalEdgeIds() || !g.edgeUsable(edge_id)) return false;
        const routing_core::EdgeInfo info = g.edgeInfo(edge_id);
        if (out_u_ext) *out_u_ext = g.externoDeNodo(info.u);
        if (out_v_ext) *out_v_ext = g.externoDeNodo(info.v);
        if (out_metros) *out_metros = info.distance_m;
        if (out_flags) *out_flags = info.flags_uv;
        if (out_jiron && cap_jiron > 0) {
            copiarCStrSeguro(out_jiron, static_cast<std::size_t>(cap_jiron),
                             std::string(g.pool().get(info.name)));
        }
        return true;
    } catch (...) {
        return false;
    }
}

bool motor_obtener_estadisticas_grafo(void* ptr, MotorGraphStats* out_stats) {
    if (!ptr || !out_stats) return false;
    try {
        const auto& g = static_cast<EnrutadorUrbano*>(ptr)->core().grafo();
        out_stats->total_nodes = static_cast<uint32_t>(g.activeNodeCount());
        out_stats->base_nodes = g.baseNodeCount();
        out_stats->base_edges = g.baseEdgeCount();
        out_stats->total_edges = g.totalEdgeIds();
        out_stats->delta_version = g.deltaVersion();
        return true;
    } catch (...) {
        return false;
    }
}

int32_t motor_buscar_prefijo(void* ptr, const char* query, int32_t kind_mask, int32_t limit,
                             MotorSearchHit* out_hits, int32_t cap_hits, double* out_us) {
    if (out_us) *out_us = 0.0;
    if (!ptr || limit <= 0) return 0;
    try {
        const auto t0 = std::chrono::steady_clock::now();
        auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        const std::string q = query ? std::string(query) : std::string();
        const std::uint8_t mask = kind_mask > 0 ? static_cast<std::uint8_t>(kind_mask) : routing_core::SEARCH_ALL_MASK;
        const auto hits = core.buscarPrefijo(q, mask, static_cast<std::size_t>(limit));
        const int32_t total = static_cast<int32_t>(hits.size());
        if (out_hits && cap_hits > 0) {
            const int32_t n = std::min(total, cap_hits);
            for (int32_t i = 0; i < n; ++i) {
                std::memset(&out_hits[i], 0, sizeof(MotorSearchHit));
                out_hits[i].kind = hits[i].kind;
                out_hits[i].id = hits[i].id;
                out_hits[i].lat = hits[i].lat;
                out_hits[i].lon = hits[i].lon;
                out_hits[i].aux = hits[i].aux;
                copiarCStrSeguro(out_hits[i].nombre, sizeof(out_hits[i].nombre), hits[i].nombre);
                copiarCStrSeguro(out_hits[i].subtitulo, sizeof(out_hits[i].subtitulo), hits[i].subtitulo);
            }
        }
        const auto t1 = std::chrono::steady_clock::now();
        if (out_us) *out_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
        return total;
    } catch (...) {
        return 0;
    }
}

bool motor_existe_codigo_catastral_bloom(void* ptr, const char* cod_cat) {
    if (!ptr || !cod_cat) return false;
    try {
        return static_cast<EnrutadorUrbano*>(ptr)->core().existeCodigoCatastralBloom(std::string(cod_cat));
    } catch (...) {
        return false;
    }
}

bool motor_obtener_estadisticas_busqueda(void* ptr, MotorSearchStats* out_stats) {
    if (!ptr || !out_stats) return false;
    try {
        const auto s = static_cast<EnrutadorUrbano*>(ptr)->core().estadisticasBusqueda();
        out_stats->bloom_bits = s.bloom_bits;
        out_stats->bloom_hashes = s.bloom_hashes;
        out_stats->bloom_rejections = s.bloom_rejections;
        out_stats->bplus_entries = s.bplus_entries;
        out_stats->bplus_leaves = s.bplus_leaves;
        out_stats->bplus_height = s.bplus_height;
        return true;
    } catch (...) {
        return false;
    }
}

bool motor_centro_jiron(void* ptr, const char* nombre_jiron, double* out_lat, double* out_lon) {
    if (!ptr || !nombre_jiron || !out_lat || !out_lon) return false;
    try {
        std::uint32_t cnt = 0;
        return static_cast<EnrutadorUrbano*>(ptr)->core().centroJiron(
            std::string(nombre_jiron), *out_lat, *out_lon, cnt);
    } catch (...) {
        return false;
    }
}

bool motor_obtener_coord_nodo(void* ptr, int32_t node_ext, double* out_lat, double* out_lon,
                              char* out_nombre, int32_t cap_nombre) {
    if (!ptr || !out_lat || !out_lon) return false;
    try {
        const auto& g = static_cast<EnrutadorUrbano*>(ptr)->core().grafo();
        const routing_core::NodeId nid = g.nodoDeExterno(node_ext);
        if (nid == routing_core::INVALID_NODE || !g.nodoVivo(nid)) return false;
        if (!g.coordNodo(nid, *out_lat, *out_lon)) return false;
        if (out_nombre && cap_nombre > 0) {
            std::string nom = g.nombreNodo(nid);
            if (nom.empty()) nom = "Esquina " + std::to_string(node_ext);
            copiarCStrSeguro(out_nombre, static_cast<std::size_t>(cap_nombre), nom);
        }
        return true;
    } catch (...) {
        return false;
    }
}

int32_t motor_exportar_geojson_capa(void* ptr, int32_t tipo_capa,
                                    double min_lat, double min_lon,
                                    double max_lat, double max_lon,
                                    int32_t max_items,
                                    char* out_json, int32_t cap_json) {
    if (!ptr) return 0;
    try {
        const auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        std::string json;
        switch (tipo_capa) {
            case 1: json = core.exportarBloqueosGeoJson(); break;
            case 2: json = core.exportarCatastroGeoJson(); break;
            case 3: json = core.exportarMascaraCatastroGeoJson(18.0); break;
            case 4: json = core.exportarMallaBboxGeoJson(min_lat, min_lon, max_lat, max_lon,
                                                         static_cast<std::uint32_t>(std::max(1, max_items)), false); break;
            case 5: json = core.exportarMallaBboxGeoJson(min_lat, min_lon, max_lat, max_lon,
                                                         static_cast<std::uint32_t>(std::max(1, max_items)), true); break;
            case 6: json = core.exportarOnewayBboxGeoJson(min_lat, min_lon, max_lat, max_lon,
                                                          static_cast<std::uint32_t>(std::max(1, max_items))); break;
            default: return 0;
        }
        const int32_t len = static_cast<int32_t>(json.size());
        if (out_json && cap_json > 0) {
            const int32_t copy_n = std::min(len, cap_json - 1);
            if (copy_n > 0) std::memcpy(out_json, json.data(), static_cast<std::size_t>(copy_n));
            out_json[copy_n] = '\0';
        }
        return len;
    } catch (...) {
        return 0;
    }
}

void motor_fijar_algoritmo_ruteo(void* ptr, int32_t mode) {
    if (!ptr) return;
    try {
        const std::uint8_t m = (mode >= 0 && mode <= 3)
                                   ? static_cast<std::uint8_t>(mode)
                                   : routing_core::ROUTING_MODE_AUTO_FASE3;
        static_cast<EnrutadorUrbano*>(ptr)->core().fijarModoAlgoritmo(m);
    } catch (...) {
    }
}

int32_t motor_optimizar_carga_mochila(
    void* ptr,
    const MotorCargoItem* items,
    int32_t num_items,
    double capacity_kg,
    bool fractional,
    MotorCargoSelection* out_selected,
    int32_t cap_selected,
    MotorKnapsackStats* out_stats) {
    (void)ptr;
    if (out_stats) std::memset(out_stats, 0, sizeof(MotorKnapsackStats));
    if (!items || num_items <= 0 || capacity_kg <= 0.0) return 0;
    try {
        std::vector<routing_core::CargoItem> carga;
        carga.reserve(static_cast<std::size_t>(num_items));
        for (int32_t i = 0; i < num_items; ++i) {
            carga.push_back(routing_core::CargoItem{items[i].item_id, items[i].weight_kg, items[i].value});
        }
        const routing_core::KnapsackResult r = fractional
                                                   ? routing_core::KnapsackSolver::solveFractional(carga, capacity_kg)
                                                   : routing_core::KnapsackSolver::solve01(carga, capacity_kg);
        const int32_t total = static_cast<int32_t>(r.selected.size());
        if (out_selected && cap_selected > 0) {
            const int32_t n = std::min(total, cap_selected);
            for (int32_t i = 0; i < n; ++i) {
                out_selected[i].item_id = r.selected[i].item_id;
                out_selected[i].fraction = r.selected[i].fraction;
                out_selected[i].used_weight_kg = r.selected[i].used_weight_kg;
                out_selected[i].gained_value = r.selected[i].gained_value;
            }
        }
        if (out_stats) {
            out_stats->num_selected = total;
            out_stats->total_weight_kg = r.total_weight_kg;
            out_stats->total_value = r.total_value;
            out_stats->compute_time_us = r.compute_time_us;
            out_stats->algorithm_code = fractional ? 2u : 1u;
        }
        return total;
    } catch (...) {
        return 0;
    }
}

bool motor_preparar_cch(void* ptr, int32_t mode_mask, bool optimize_time, MotorCchStats* out_stats) {
    if (out_stats) std::memset(out_stats, 0, sizeof(MotorCchStats));
    if (!ptr) return false;
    try {
        const auto s = static_cast<EnrutadorUrbano*>(ptr)->core().prepararCch(
            static_cast<std::uint8_t>(mode_mask), optimize_time);
        if (out_stats) {
            out_stats->ready = s.ready ? 1 : 0;
            out_stats->num_nodes = s.num_nodes;
            out_stats->cch_edges = s.cch_edges;
            out_stats->elim_tree_height = s.elim_tree_height;
            out_stats->topology_build_ms = s.topology_build_ms;
            out_stats->customization_ms = s.customization_ms;
            out_stats->customized_delta_version = s.customized_delta_version;
        }
        return s.ready;
    } catch (...) {
        return false;
    }
}

bool motor_obtener_estadisticas_cch(void* ptr, MotorCchStats* out_stats) {
    if (out_stats) std::memset(out_stats, 0, sizeof(MotorCchStats));
    if (!ptr || !out_stats) return false;
    try {
        const auto s = static_cast<EnrutadorUrbano*>(ptr)->core().estadisticasCch();
        out_stats->ready = s.ready ? 1 : 0;
        out_stats->num_nodes = s.num_nodes;
        out_stats->cch_edges = s.cch_edges;
        out_stats->elim_tree_height = s.elim_tree_height;
        out_stats->topology_build_ms = s.topology_build_ms;
        out_stats->customization_ms = s.customization_ms;
        out_stats->customized_delta_version = s.customized_delta_version;
        return true;
    } catch (...) {
        return false;
    }
}

int32_t motor_calcular_mst_sector(
    void* ptr,
    double min_lat,
    double min_lon,
    double max_lat,
    double max_lon,
    int32_t max_edges,
    bool use_prim,
    double cost_per_m,
    char* out_geojson,
    int32_t cap_geojson,
    MotorMstStats* out_stats) {
    if (out_stats) std::memset(out_stats, 0, sizeof(MotorMstStats));
    if (!ptr) return 0;
    try {
        auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        routing_core::MstOptions opts;
        opts.min_lat = min_lat;
        opts.min_lon = min_lon;
        opts.max_lat = max_lat;
        opts.max_lon = max_lon;
        opts.max_edges = static_cast<std::uint32_t>(std::max(1, max_edges));
        opts.use_prim = use_prim;
        opts.cost_per_meter_soles = cost_per_m > 0.0 ? cost_per_m : 180.0;

        const auto mst = core.calcularMstSector(opts);
        const std::string geo = routing_core::MstSolver::exportGeoJson(core.grafo(), mst);
        const int32_t glen = static_cast<int32_t>(geo.size());
        if (out_geojson && cap_geojson > 0) {
            const int32_t copy_n = std::min(glen, cap_geojson - 1);
            if (copy_n > 0) std::memcpy(out_geojson, geo.data(), static_cast<std::size_t>(copy_n));
            out_geojson[copy_n] = '\0';
        }
        if (out_stats) {
            out_stats->ok = mst.ok ? 1 : 0;
            out_stats->algorithm_code = mst.algorithm_code;
            out_stats->nodes_covered = mst.nodes_covered;
            out_stats->edges_selected = mst.edges_selected;
            out_stats->candidate_edges = mst.candidate_edges;
            out_stats->components = mst.components;
            out_stats->total_length_m = mst.total_length_m;
            out_stats->original_length_m = mst.original_length_m;
            out_stats->estimated_cost_soles = mst.estimated_cost_soles;
            out_stats->compute_time_us = mst.compute_time_us;
            out_stats->geojson_len = glen;
        }
        return glen;
    } catch (...) {
        return 0;
    }
}

int32_t motor_calcular_ruta_energetica(
    void* ptr,
    const MotorStopPoint* origin,
    const MotorStopPoint* target,
    int32_t mode_mask,
    double mass_kg,
    double regen_efficiency,
    bool use_spfa,
    int32_t* out_camino,
    int32_t cap_camino,
    double* out_poly_lat,
    double* out_poly_lon,
    int32_t cap_poly,
    MotorEnergyRouteStats* out_stats) {
    if (out_stats) std::memset(out_stats, 0, sizeof(MotorEnergyRouteStats));
    if (!ptr || !origin || !target) return 0;
    try {
        const auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        routing_core::EnergyModelParams params;
        params.mass_kg = mass_kg > 1.0 ? mass_kg : 1600.0;
        params.regen_efficiency = std::clamp(regen_efficiency, 0.0, 1.0);
        params.use_spfa = use_spfa;

        const auto er = core.calcularRutaEnergeticaBellmanFord(
            aProjectedStop(*origin), aProjectedStop(*target), static_cast<std::uint8_t>(mode_mask), params);

        if (out_camino && cap_camino > 0) {
            const int32_t n = std::min<int32_t>(cap_camino, static_cast<int32_t>(er.external_nodes.size()));
            for (int32_t i = 0; i < n; ++i) out_camino[i] = er.external_nodes[i];
        }
        if (out_poly_lat && out_poly_lon && cap_poly > 0) {
            const int32_t n = std::min<int32_t>(cap_poly, static_cast<int32_t>(er.poly_lat.size()));
            for (int32_t i = 0; i < n; ++i) {
                out_poly_lat[i] = er.poly_lat[i];
                out_poly_lon[i] = er.poly_lon[i];
            }
        }
        if (out_stats) {
            out_stats->found = er.found ? 1 : 0;
            out_stats->negative_cycle_detected = er.negative_cycle_detected ? 1 : 0;
            out_stats->total_energy_wh = er.total_energy_wh;
            out_stats->regen_recovered_wh = er.regen_recovered_wh;
            out_stats->total_distance_m = er.total_distance_m;
            out_stats->elevation_gain_m = er.elevation_gain_m;
            out_stats->elevation_loss_m = er.elevation_loss_m;
            out_stats->negative_edges_traversed = er.negative_edges_traversed;
            out_stats->relaxations = er.relaxations;
            out_stats->iterations = er.iterations;
            out_stats->subgraph_nodes = er.subgraph_nodes;
            out_stats->compute_time_us = er.compute_time_us;
            out_stats->num_camino = static_cast<int32_t>(er.external_nodes.size());
            out_stats->num_poly = static_cast<int32_t>(er.poly_lat.size());
        }
        return static_cast<int32_t>(er.poly_lat.size());
    } catch (...) {
        return 0;
    }
}

int32_t motor_optimizar_asfaltado_sector(
    void* ptr,
    double min_lat,
    double min_lon,
    double max_lat,
    double max_lon,
    double budget_soles,
    int32_t max_projects,
    MotorPavingSelection* out_selected,
    int32_t cap_selected,
    char* out_geojson,
    int32_t cap_geojson,
    MotorPavingStats* out_stats) {
    if (out_stats) std::memset(out_stats, 0, sizeof(MotorPavingStats));
    if (!ptr) return 0;
    try {
        const auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        const auto pb = core.optimizarPresupuestoAsfaltado(
            min_lat,
            min_lon,
            max_lat,
            max_lon,
            budget_soles,
            static_cast<std::uint32_t>(std::max(1, max_projects)));

        const int32_t total = static_cast<int32_t>(pb.selected.size());
        if (out_selected && cap_selected > 0) {
            const int32_t n = std::min(total, cap_selected);
            for (int32_t i = 0; i < n; ++i) {
                std::memset(&out_selected[i], 0, sizeof(MotorPavingSelection));
                out_selected[i].project_id = pb.selected[i].project_id;
                out_selected[i].length_m = pb.selected[i].length_m;
                out_selected[i].cost_soles = pb.selected[i].cost_soles;
                out_selected[i].impact_score = pb.selected[i].impact_score;
                out_selected[i].fraction = pb.selected[i].fraction;
                out_selected[i].edge_count = pb.selected[i].edge_count;
                copiarCStrSeguro(out_selected[i].jiron_name, sizeof(out_selected[i].jiron_name), pb.selected[i].jiron_name);
            }
        }
        const std::string geo = routing_core::MunicipalAnalytics::exportPavingGeoJson(core.grafo(), pb);
        const int32_t glen = static_cast<int32_t>(geo.size());
        if (out_geojson && cap_geojson > 0) {
            const int32_t copy_n = std::min(glen, cap_geojson - 1);
            if (copy_n > 0) std::memcpy(out_geojson, geo.data(), static_cast<std::size_t>(copy_n));
            out_geojson[copy_n] = '\0';
        }
        if (out_stats) {
            out_stats->ok = pb.ok ? 1 : 0;
            out_stats->budget_soles = pb.budget_soles;
            out_stats->used_budget_soles = pb.used_budget_soles;
            out_stats->total_impact = pb.total_impact;
            out_stats->fractional_upper_bound = pb.fractional_upper_bound;
            out_stats->total_length_m = pb.total_length_m;
            out_stats->total_candidates = pb.total_candidates;
            out_stats->num_selected = total;
            out_stats->compute_time_us = pb.compute_time_us;
            out_stats->geojson_len = glen;
        }
        return total;
    } catch (...) {
        return 0;
    }
}

// =========================================================================
// C ABI v3 (Alternativas, Maniobras TBT, ETAs por modo)
// =========================================================================

int32_t motor_calcular_ruta_alternativa(
    void* ptr,
    const MotorStopPoint* origin,
    const MotorStopPoint* target,
    int32_t mode_mask,
    bool optimize_time,
    double* out_alt_lat,
    double* out_alt_lon,
    int32_t cap_poly,
    int32_t* out_num_poly,
    double* out_dist_m,
    double* out_time_s,
    double* out_compute_us) {
    if (out_num_poly) *out_num_poly = 0;
    if (out_dist_m) *out_dist_m = 0.0;
    if (out_time_s) *out_time_s = 0.0;
    if (out_compute_us) *out_compute_us = 0.0;
    if (!ptr || !origin || !target) return 0;
    try {
        auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        const auto ar = core.calcularRutasConAlternativa(
            aProjectedStop(*origin), aProjectedStop(*target), static_cast<std::uint8_t>(mode_mask), optimize_time);
        if (!ar.has_alternative) return 0;
        const auto& alt = ar.alternative;
        const int32_t total = static_cast<int32_t>(alt.poly_lat.size());
        if (out_alt_lat && out_alt_lon && cap_poly > 0) {
            const int32_t n = std::min(total, cap_poly);
            for (int32_t i = 0; i < n; ++i) {
                out_alt_lat[i] = alt.poly_lat[i];
                out_alt_lon[i] = alt.poly_lon[i];
            }
        }
        if (out_num_poly) *out_num_poly = total;
        if (out_dist_m) *out_dist_m = alt.stats.total_distance_m;
        if (out_time_s) *out_time_s = alt.stats.total_time_s;
        if (out_compute_us) *out_compute_us = alt.stats.compute_time_us;
        return 1;
    } catch (...) {
        return 0;
    }
}

int32_t motor_extraer_maniobras_ultima_ruta(
    void* ptr,
    int32_t route_index,
    MotorManeuverStep* out_steps,
    int32_t cap_steps) {
    if (!ptr) return 0;
    try {
        const auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        const auto& steps = core.ultimasManiobras(route_index);
        const int32_t total = static_cast<int32_t>(steps.size());
        if (out_steps && cap_steps > 0) {
            const int32_t n = std::min(total, cap_steps);
            for (int32_t i = 0; i < n; ++i) {
                std::memset(&out_steps[i], 0, sizeof(MotorManeuverStep));
                out_steps[i].type = steps[i].type;
                out_steps[i].lat = steps[i].lat;
                out_steps[i].lon = steps[i].lon;
                out_steps[i].distance_m = steps[i].distance_m;
                out_steps[i].duration_s = steps[i].duration_s;
                out_steps[i].bearing_before = steps[i].bearing_before;
                out_steps[i].bearing_after = steps[i].bearing_after;
                copiarCStrSeguro(out_steps[i].street_name, sizeof(out_steps[i].street_name), steps[i].street_name);
            }
        }
        return total;
    } catch (...) {
        return 0;
    }
}

int32_t motor_calcular_etas_modos(
    void* ptr,
    const MotorStopPoint* origin,
    const MotorStopPoint* deliveries,
    int32_t num_deliveries,
    double* out_etas_s_4,
    double* out_dists_m_4) {
    if (!ptr || !origin || !deliveries || num_deliveries <= 0 || !out_etas_s_4 || !out_dists_m_4) return 0;
    try {
        auto& core = static_cast<EnrutadorUrbano*>(ptr)->core();
        std::vector<routing_core::ProjectedStop> targets;
        targets.reserve(static_cast<std::size_t>(num_deliveries));
        for (int32_t i = 0; i < num_deliveries; ++i) targets.push_back(aProjectedStop(deliveries[i]));
        core.calcularEtasModos(aProjectedStop(*origin), targets, out_etas_s_4, out_dists_m_4);
        return 1;
    } catch (...) {
        return 0;
    }
}

}  // extern "C"
