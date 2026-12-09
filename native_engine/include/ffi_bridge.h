#ifndef FFI_BRIDGE_H
#define FFI_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#if defined(_WIN32) || defined(_WIN64)
    #define FFI_EXPORT __declspec(dllexport)
#else
    #define FFI_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * CONTRATO C ABI v1 (compatibilidad garantizada)
 * ========================================================================= */
FFI_EXPORT void* motor_crear();
FFI_EXPORT void  motor_destruir(void* ptr);
FFI_EXPORT bool  motor_cargar_archivo(void* ptr, const char* ruta_archivo);
FFI_EXPORT bool  motor_cargar_geojson(void* ptr, const char* ruta_archivo);
FFI_EXPORT void  motor_agregar_esquina(void* ptr, int id, const char* nombre);
FFI_EXPORT void  motor_agregar_calle(void* ptr, int origen, int destino, double metros, const char* nombre_jiron);
FFI_EXPORT void  motor_bloquear_calle(void* ptr, int a, int b, bool estado);
FFI_EXPORT void  motor_bloquear_esquina(void* ptr, int id, bool estado);
FFI_EXPORT void  motor_bloquear_jiron(void* ptr, const char* nombre_jiron, bool estado);
FFI_EXPORT int   motor_calcular_recorrido(void* ptr, int inicio, const int* entregas, int num_entregas,
                                          int* out_camino, int* out_num_camino,
                                          int* out_inalcanzables, int* out_num_inalcanzables,
                                          double* out_distancia);

FFI_EXPORT bool  motor_cargar_binario(void* ptr, const char* ruta_archivo);
FFI_EXPORT void  motor_agregar_calle_flags(void* ptr, int origen, int destino, double metros,
                                           const char* nombre_jiron, int flags_via);
FFI_EXPORT void  motor_eliminar_calle(void* ptr, int a, int b);
FFI_EXPORT void  motor_fijar_modo(void* ptr, int mascara);
FFI_EXPORT int   motor_calcular_recorrido_modo(void* ptr, int inicio, const int* entregas, int num_entregas,
                                               int* out_camino, int cap_camino, int* out_num_camino,
                                               int* out_inalcanzables, int* out_num_inalcanzables,
                                               double* out_distancia);

/* =========================================================================
 * CONTRATO C ABI v2 (R-Tree Map-Matching, Paradas Proyectadas, Catastro Dry-Run, Telemetria real)
 * ========================================================================= */
typedef struct {
    int32_t  found;
    uint32_t edge_id;
    int32_t  u_ext;
    int32_t  v_ext;
    double   fraction_t;
    double   proj_lat;
    double   proj_lon;
    double   dist_m;
    uint32_t flags;
    int32_t  is_blocked;
} MotorSnapResult;

typedef struct {
    int32_t  stop_id;
    int32_t  node_ext;    /* >0: esquina exacta; <=0: proyectado sobre edge_id + fraction_t */
    uint32_t edge_id;
    double   fraction_t;
    double   lat;
    double   lon;
} MotorStopPoint;

typedef struct {
    double   total_distance_m;
    double   total_time_s;
    double   compute_time_us;
    uint32_t nodes_expanded;
    int32_t  num_camino;
    int32_t  num_poly;
    int32_t  num_orden;
    int32_t  num_inalcanzables;
    uint32_t solver_code;
} MotorRouteStats;

typedef struct {
    int32_t  ok;
    int32_t  was_utm19s;
    uint32_t nodes_added;
    uint32_t edges_added;
    uint32_t intersections_created;
    uint32_t dangles_snapped;
    uint32_t isolated_components;
    double   total_meters;
    char     detected_crs[48];
    char     error_message[192];
} MotorCadastreReport;

typedef struct {
    uint32_t total_nodes;
    uint32_t base_nodes;
    uint32_t base_edges;
    uint32_t total_edges;
    uint64_t delta_version;
} MotorGraphStats;

typedef struct {
    uint8_t  kind;     /* 1=Jiron, 2=POI, 3=CadastreCode */
    int32_t  id;       /* Jiron: NameId, POI: node_ext, Cadastre: EdgeId */
    double   lat;
    double   lon;
    uint32_t aux;
    char     nombre[128];
    char     subtitulo[96];
} MotorSearchHit;

typedef struct {
    uint64_t bloom_bits;
    uint32_t bloom_hashes;
    uint64_t bloom_rejections;
    uint32_t bplus_entries;
    uint32_t bplus_leaves;
    uint32_t bplus_height;
} MotorSearchStats;

FFI_EXPORT bool motor_map_match(void* ptr, double lat, double lon, double heading_deg,
                                double max_meters, int32_t mode_mask, MotorSnapResult* out_snap);

FFI_EXPORT int32_t motor_calcular_ruta_proyectada(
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
    MotorRouteStats* out_stats);

FFI_EXPORT bool motor_analizar_geojson_catastro(void* ptr, const char* ruta_o_json,
                                                bool es_inline_json,
                                                MotorCadastreReport* out_report);

FFI_EXPORT bool motor_incorporar_geojson_catastro(void* ptr, const char* ruta_o_json,
                                                  bool es_inline_json,
                                                  const char* layer_name,
                                                  MotorCadastreReport* out_report);

FFI_EXPORT void motor_quitar_capa_catastro(void* ptr, const char* layer_name);

FFI_EXPORT int32_t motor_agregar_calle_manual(void* ptr, int32_t u_ext, int32_t v_ext,
                                              double lat_u, double lon_u,
                                              double lat_v, double lon_v,
                                              double metros, const char* nombre_jiron,
                                              int32_t flags_via, const char* layer_name,
                                              int32_t* out_u_ext, int32_t* out_v_ext);

FFI_EXPORT bool motor_obtener_info_arista(void* ptr, uint32_t edge_id,
                                          int32_t* out_u_ext, int32_t* out_v_ext,
                                          double* out_metros, uint32_t* out_flags,
                                          char* out_jiron, int32_t cap_jiron);

FFI_EXPORT bool motor_obtener_estadisticas_grafo(void* ptr, MotorGraphStats* out_stats);

FFI_EXPORT int32_t motor_buscar_prefijo(void* ptr, const char* query, int32_t kind_mask, int32_t limit,
                                        MotorSearchHit* out_hits, int32_t cap_hits, double* out_us);

FFI_EXPORT bool motor_existe_codigo_catastral_bloom(void* ptr, const char* cod_cat);

FFI_EXPORT bool motor_obtener_estadisticas_busqueda(void* ptr, MotorSearchStats* out_stats);

FFI_EXPORT bool motor_centro_jiron(void* ptr, const char* nombre_jiron, double* out_lat, double* out_lon);

FFI_EXPORT bool motor_obtener_coord_nodo(void* ptr, int32_t node_ext, double* out_lat, double* out_lon,
                                         char* out_nombre, int32_t cap_nombre);

/* tipo_capa: 1=bloqueos, 2=catastro, 3=mascara_catastro, 4=malla_bbox, 5=nodos_bbox */
FFI_EXPORT int32_t motor_exportar_geojson_capa(void* ptr, int32_t tipo_capa,
                                               double min_lat, double min_lon,
                                               double max_lat, double max_lon,
                                               int32_t max_items,
                                               char* out_json, int32_t cap_json);

/* =========================================================================
 * CONTRATO C ABI v2 - FASE 3 (A* Bidireccional, TSP Held-Karp/SA, Mochila)
 * ========================================================================= */
typedef struct {
    int32_t item_id;
    double  weight_kg;
    double  value;
} MotorCargoItem;

typedef struct {
    int32_t item_id;
    double  fraction;       /* 1.0 en Mochila 0/1; (0.0, 1.0] en Mochila Fraccional */
    double  used_weight_kg;
    double  gained_value;
} MotorCargoSelection;

typedef struct {
    int32_t  num_selected;
    double   total_weight_kg;
    double   total_value;
    double   compute_time_us;
    uint32_t algorithm_code; /* 1=0/1 DP, 2=Fraccional */
} MotorKnapsackStats;

/* mode: 0=Auto Fase 3 (A* Bidir + Held-Karp/SA), 1=Legacy (Dijkstra + Voraz), 2=A* + Voraz, 3=CCH Fase 4 */
FFI_EXPORT void motor_fijar_algoritmo_ruteo(void* ptr, int32_t mode);

FFI_EXPORT int32_t motor_optimizar_carga_mochila(
    void* ptr,
    const MotorCargoItem* items,
    int32_t num_items,
    double capacity_kg,
    bool fractional,
    MotorCargoSelection* out_selected,
    int32_t cap_selected,
    MotorKnapsackStats* out_stats);

/* =========================================================================
 * CONTRATO C ABI v2 - FASE 4 (CCH, MST Kruskal/Prim, Bellman-Ford Energetico, Asfaltado Knapsack)
 * ========================================================================= */
typedef struct {
    int32_t  ready;
    uint32_t num_nodes;
    uint32_t cch_edges;
    uint32_t elim_tree_height;
    double   topology_build_ms;
    double   customization_ms;
    uint64_t customized_delta_version;
} MotorCchStats;

typedef struct {
    int32_t  ok;
    uint32_t algorithm_code; /* 1=Kruskal, 2=Prim */
    uint32_t nodes_covered;
    uint32_t edges_selected;
    uint32_t candidate_edges;
    uint32_t components;
    double   total_length_m;
    double   original_length_m;
    double   estimated_cost_soles;
    double   compute_time_us;
    int32_t  geojson_len;
} MotorMstStats;

typedef struct {
    int32_t  found;
    int32_t  negative_cycle_detected;
    double   total_energy_wh;
    double   regen_recovered_wh;
    double   total_distance_m;
    double   elevation_gain_m;
    double   elevation_loss_m;
    uint32_t negative_edges_traversed;
    uint32_t relaxations;
    uint32_t iterations;
    uint32_t subgraph_nodes;
    double   compute_time_us;
    int32_t  num_camino;
    int32_t  num_poly;
} MotorEnergyRouteStats;

typedef struct {
    int32_t  project_id;
    double   length_m;
    double   cost_soles;
    double   impact_score;
    double   fraction;
    uint32_t edge_count;
    char     jiron_name[96];
} MotorPavingSelection;

typedef struct {
    int32_t  ok;
    double   budget_soles;
    double   used_budget_soles;
    double   total_impact;
    double   fractional_upper_bound;
    double   total_length_m;
    uint32_t total_candidates;
    int32_t  num_selected;
    double   compute_time_us;
    int32_t  geojson_len;
} MotorPavingStats;

FFI_EXPORT bool motor_preparar_cch(void* ptr, int32_t mode_mask, bool optimize_time, MotorCchStats* out_stats);
FFI_EXPORT bool motor_obtener_estadisticas_cch(void* ptr, MotorCchStats* out_stats);

FFI_EXPORT int32_t motor_calcular_mst_sector(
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
    MotorMstStats* out_stats);

FFI_EXPORT int32_t motor_calcular_ruta_energetica(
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
    MotorEnergyRouteStats* out_stats);

FFI_EXPORT int32_t motor_optimizar_asfaltado_sector(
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
    MotorPavingStats* out_stats);

/* =========================================================================
 * CONTRATO C ABI v3 - FASE B (Alternativas, Maniobras TBT, ETAs por modo)
 * ========================================================================= */
typedef struct {
    uint8_t type;           /* 0=Depart..10=Arrive */
    double  lat;
    double  lon;
    double  distance_m;
    double  duration_s;
    float   bearing_before;
    float   bearing_after;
    char    street_name[96];
} MotorManeuverStep;

FFI_EXPORT int32_t motor_calcular_ruta_alternativa(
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
    double* out_compute_us);

FFI_EXPORT int32_t motor_extraer_maniobras_ultima_ruta(
    void* ptr,
    int32_t route_index,
    MotorManeuverStep* out_steps,
    int32_t cap_steps);

FFI_EXPORT int32_t motor_calcular_etas_modos(
    void* ptr,
    const MotorStopPoint* origin,
    const MotorStopPoint* deliveries,
    int32_t num_deliveries,
    double* out_etas_s_4,
    double* out_dists_m_4);

#ifdef __cplusplus
}
#endif

#endif
