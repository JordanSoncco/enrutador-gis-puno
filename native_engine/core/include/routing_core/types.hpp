#pragma once
// routing_core: tipos base, constantes y utilidades geoespaciales (C++20, sin dependencias).
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <string>
#include <vector>

namespace routing_core {

using NodeId = std::uint32_t;
using EdgeId = std::uint32_t;
using NameId = std::uint32_t;

inline constexpr NodeId INVALID_NODE = std::numeric_limits<NodeId>::max();
inline constexpr EdgeId INVALID_EDGE = std::numeric_limits<EdgeId>::max();
inline constexpr NameId INVALID_NAME = std::numeric_limits<NameId>::max();
inline constexpr float INF_DIST = std::numeric_limits<float>::infinity();
inline constexpr double INF_COST = std::numeric_limits<double>::infinity();
inline constexpr std::int32_t COORD_DESCONOCIDA = std::numeric_limits<std::int32_t>::min();
inline constexpr std::int32_t ID_EXTERNO_AUTO_BASE = 1'000'000'000;

// Flags de arista dirigida (bits 0..1 forman la mascara de modo de transporte).
inline constexpr std::uint16_t EDGE_FLAG_CONTRAMANO = 1u << 0;
inline constexpr std::uint16_t EDGE_FLAG_SOLO_PEATONAL = 1u << 1;
inline constexpr std::uint16_t EDGE_FLAG_CATASTRO = 1u << 2;
inline constexpr std::uint16_t EDGE_FLAG_MANUAL = 1u << 3;
inline constexpr std::uint16_t EDGE_FLAG_PUENTE = 1u << 4;
inline constexpr std::uint16_t EDGE_FLAG_TUNEL = 1u << 5;
inline constexpr unsigned EDGE_CLASE_SHIFT = 8;      // bits 8..11: clase vial 0..8
inline constexpr std::uint16_t EDGE_MASCARA_MODO = 0x3;

// Flags de via en el binario PRV (por arista no dirigida).
inline constexpr std::uint8_t VIA_SENTIDO_UNICO = 1;
inline constexpr std::uint8_t VIA_PEATONAL = 2;

// Arista dirigida del CSR: 24 bytes exactos.
struct EdgeCSR {
    NodeId target;           // indice interno denso del nodo destino
    EdgeId base_edge_id;     // id de arista no dirigida (bloqueos, geometria)
    float distance_m;
    float travel_time_s;
    NameId name_id;          // indice en StringPool
    std::int16_t delta_z_dm; // (elev[target] - elev[source]) * 10
    std::uint16_t flags;
};
static_assert(sizeof(EdgeCSR) == 24, "EdgeCSR debe medir 24 bytes");

// Parada proyectada: esquina exacta o punto sobre una arista (sin mutar el grafo).
struct ProjectedStop {
    std::int32_t stop_id = 0;        // id del llamador (se devuelve en orden/inalcanzables)
    std::int32_t node_ext = 0;       // >0: esquina exacta (id externo)
    EdgeId edge_id = INVALID_EDGE;   // si node_ext <= 0
    double fraction_t = 0.0;         // 0 = extremo u, 1 = extremo v de la arista
    double lat = 0.0;
    double lon = 0.0;
};

struct SnapResult {
    bool found = false;
    EdgeId edge_id = INVALID_EDGE;
    std::int32_t u_ext = -1;
    std::int32_t v_ext = -1;
    double fraction_t = 0.0;
    double proj_lat = 0.0;
    double proj_lon = 0.0;
    double dist_m = 0.0;
    std::uint16_t flags = 0;
    bool is_blocked = false;
};

// Codigos de algoritmo en RouteTelemetry::solver_code
inline constexpr std::uint8_t SOLVER_DIJKSTRA_CSR = 1;
inline constexpr std::uint8_t SOLVER_DIJKSTRA_SA_2OPT = 2;
inline constexpr std::uint8_t SOLVER_DIJKSTRA_VORAZ = 3;

// Modos configurables via FFI (motor_fijar_algoritmo_ruteo)
inline constexpr std::uint8_t ROUTING_MODE_DEFAULT = 0;        // Dijkstra Min-Heap + SA 2-opt
inline constexpr std::uint8_t ROUTING_MODE_DIJKSTRA_VORAZ = 1; // Baseline Unidad I: Dijkstra + TSP Voraz

struct RouteTelemetry {
    double total_distance_m = 0.0;
    double total_time_s = 0.0;
    double compute_time_us = 0.0;
    std::uint32_t nodes_expanded = 0;
    std::uint8_t solver_code = SOLVER_DIJKSTRA_CSR;
};

struct RouteResult {
    std::vector<std::int32_t> external_nodes;
    std::vector<double> poly_lat;
    std::vector<double> poly_lon;
    std::vector<std::int32_t> delivery_order;
    std::vector<std::int32_t> unreachable;
    RouteTelemetry stats;
};

// Tipos de maniobra giro-a-giro (Turn-by-Turn)
namespace ManeuverType {
inline constexpr std::uint8_t DEPART = 0;
inline constexpr std::uint8_t STRAIGHT = 1;
inline constexpr std::uint8_t SLIGHT_RIGHT = 2;
inline constexpr std::uint8_t RIGHT = 3;
inline constexpr std::uint8_t SHARP_RIGHT = 4;
inline constexpr std::uint8_t SLIGHT_LEFT = 5;
inline constexpr std::uint8_t LEFT = 6;
inline constexpr std::uint8_t SHARP_LEFT = 7;
inline constexpr std::uint8_t UTURN = 8;
inline constexpr std::uint8_t ROUNDABOUT = 9;
inline constexpr std::uint8_t ARRIVE = 10;
}  // namespace ManeuverType

struct TurnManeuver {
    std::uint8_t type = ManeuverType::STRAIGHT;
    double lat = 0.0;
    double lon = 0.0;
    double distance_m = 0.0;
    double duration_s = 0.0;
    float bearing_before = 0.0f;
    float bearing_after = 0.0f;
    std::string street_name;
};

struct AlternativeRouteResult {
    RouteResult primary;
    bool has_alternative = false;
    RouteResult alternative;
};

struct CadastreReport {
    bool ok = false;
    bool was_utm19s = false;
    std::uint32_t nodes_added = 0;
    std::uint32_t edges_added = 0;
    std::uint32_t intersections_created = 0;
    std::uint32_t dangles_snapped = 0;
    std::uint32_t isolated_components = 0;
    double total_meters = 0.0;
    std::string detected_crs;
    std::string error_message;
};

// ---------------------------------------------------------------------------
// Utilidades geoespaciales
// ---------------------------------------------------------------------------
inline constexpr double RADIO_TIERRA_M = 6371000.0;
inline constexpr double PI = 3.14159265358979323846;
inline constexpr double M_POR_GRADO_LAT = 111320.0;

inline double deg2rad(double d) { return d * (PI / 180.0); }

inline double haversine_m(double lat1, double lon1, double lat2, double lon2) {
    const double dLat = deg2rad(lat2 - lat1);
    const double dLon = deg2rad(lon2 - lon1);
    const double a = std::sin(dLat / 2) * std::sin(dLat / 2) +
                     std::cos(deg2rad(lat1)) * std::cos(deg2rad(lat2)) * std::sin(dLon / 2) * std::sin(dLon / 2);
    return 2.0 * RADIO_TIERRA_M * std::asin(std::min(1.0, std::sqrt(a)));
}

// Aproximacion equirectangular (rapida) para distancias cortas.
inline double equirect_m(double lat1, double lon1, double lat2, double lon2) {
    const double kx = M_POR_GRADO_LAT * std::cos(deg2rad((lat1 + lat2) * 0.5));
    const double dx = (lon2 - lon1) * kx;
    const double dy = (lat2 - lat1) * M_POR_GRADO_LAT;
    return std::sqrt(dx * dx + dy * dy);
}

// Proyeccion plana local (metros) alrededor de un punto de referencia.
struct ProyectorLocal {
    double lat0 = 0.0, lon0 = 0.0, kx = M_POR_GRADO_LAT, ky = M_POR_GRADO_LAT;
    ProyectorLocal() = default;
    ProyectorLocal(double lat, double lon)
        : lat0(lat), lon0(lon), kx(M_POR_GRADO_LAT * std::cos(deg2rad(lat))), ky(M_POR_GRADO_LAT) {}
    void a_xy(double lat, double lon, double& x, double& y) const {
        x = (lon - lon0) * kx;
        y = (lat - lat0) * ky;
    }
    void a_latlon(double x, double y, double& lat, double& lon) const {
        lat = lat0 + y / ky;
        lon = lon0 + x / kx;
    }
};

// Proyecta P sobre el segmento AB (plano). t en [0,1]; devuelve distancia.
inline double proyectar_en_segmento(double px, double py, double ax, double ay, double bx, double by, double& t) {
    const double dx = bx - ax, dy = by - ay;
    const double l2 = dx * dx + dy * dy;
    if (l2 <= 1e-12) {
        t = 0.0;
        return std::hypot(px - ax, py - ay);
    }
    t = ((px - ax) * dx + (py - ay) * dy) / l2;
    t = std::clamp(t, 0.0, 1.0);
    return std::hypot(px - (ax + t * dx), py - (ay + t * dy));
}

// ---- UTM zona 19S (EPSG:32719) <-> WGS84 (EPSG:4326), series de Kruger en double ----
namespace utm {
inline constexpr double A = 6378137.0;
inline constexpr double F = 1.0 / 298.257223563;
inline constexpr double K0 = 0.9996;
inline constexpr double E0 = 500000.0;
inline constexpr double N0_SUR = 10000000.0;
inline constexpr double LON0_19 = -69.0;

inline double n_() { return F / (2.0 - F); }
inline double a_rect() {
    const double n = n_();
    return A / (1.0 + n) * (1.0 + n * n / 4.0 + n * n * n * n / 64.0);
}
}  // namespace utm

// Transformacion inversa: (este, norte) UTM 19S -> (lat, lon) WGS84 en grados.
inline void utm19s_to_wgs84(double easting, double northing, double& out_lat, double& out_lon) {
    const double n = utm::n_();
    const double n2 = n * n, n3 = n2 * n, n4 = n3 * n;
    const double Ar = utm::a_rect();
    const double b1 = n / 2 - 2 * n2 / 3 + 37 * n3 / 96 - n4 / 360;
    const double b2 = n2 / 48 + n3 / 15 - 437 * n4 / 1440;
    const double b3 = 17 * n3 / 480 - 37 * n4 / 840;
    const double b4 = 4397 * n4 / 161280;
    const double d1 = 2 * n - 2 * n2 / 3 - 2 * n3 + 116 * n4 / 45;
    const double d2 = 7 * n2 / 3 - 8 * n3 / 5 - 227 * n4 / 45;
    const double d3 = 56 * n3 / 15 - 136 * n4 / 35;
    const double d4 = 4279 * n4 / 630;

    const double xi = (northing - utm::N0_SUR) / (utm::K0 * Ar);
    const double eta = (easting - utm::E0) / (utm::K0 * Ar);
    const double bj[4] = {b1, b2, b3, b4};
    double xip = xi, etap = eta;
    for (int j = 1; j <= 4; ++j) {
        xip -= bj[j - 1] * std::sin(2.0 * j * xi) * std::cosh(2.0 * j * eta);
        etap -= bj[j - 1] * std::cos(2.0 * j * xi) * std::sinh(2.0 * j * eta);
    }
    const double chi = std::asin(std::sin(xip) / std::cosh(etap));
    const double phi = chi + d1 * std::sin(2 * chi) + d2 * std::sin(4 * chi) + d3 * std::sin(6 * chi) + d4 * std::sin(8 * chi);
    const double dlon = std::atan2(std::sinh(etap), std::cos(xip));
    out_lat = phi * 180.0 / PI;
    out_lon = utm::LON0_19 + dlon * 180.0 / PI;
}

// Transformacion directa: (lat, lon) WGS84 -> (este, norte) UTM 19S.
inline void wgs84_to_utm19s(double lat, double lon, double& easting, double& northing) {
    const double n = utm::n_();
    const double n2 = n * n, n3 = n2 * n, n4 = n3 * n;
    const double Ar = utm::a_rect();
    const double a1 = n / 2 - 2 * n2 / 3 + 5 * n3 / 16 + 41 * n4 / 180;
    const double a2 = 13 * n2 / 48 - 3 * n3 / 5 + 557 * n4 / 1440;
    const double a3 = 61 * n3 / 240 - 103 * n4 / 140;
    const double a4 = 49561 * n4 / 161280;
    const double aj[4] = {a1, a2, a3, a4};

    const double phi = deg2rad(lat);
    const double dl = deg2rad(lon - utm::LON0_19);
    const double c = 2.0 * std::sqrt(n) / (1.0 + n);
    const double t = std::sinh(std::atanh(std::sin(phi)) - c * std::atanh(c * std::sin(phi)));
    const double xip = std::atan2(t, std::cos(dl));
    const double etap = std::asinh(std::sin(dl) / std::hypot(t, std::cos(dl)));
    double xi = xip, eta = etap;
    for (int j = 1; j <= 4; ++j) {
        xi += aj[j - 1] * std::sin(2.0 * j * xip) * std::cosh(2.0 * j * etap);
        eta += aj[j - 1] * std::cos(2.0 * j * xip) * std::sinh(2.0 * j * etap);
    }
    easting = utm::E0 + utm::K0 * Ar * eta;
    northing = utm::N0_SUR + utm::K0 * Ar * xi;
}

// Heuristica: ¿estas coordenadas (x,y) parecen UTM 19S del sur del Peru (no grados)?
inline bool looks_like_utm19s(double x, double y) {
    return (std::abs(x) > 180.0 || std::abs(y) > 90.0) && x > 100000.0 && x < 900000.0 && y > 6000000.0 &&
           y < 10000000.0;
}

inline double velocidad_clase_ms(unsigned clase) {
    static const double kmh[9] = {75, 75, 60, 50, 40, 32, 32, 22, 5};
    return kmh[clase > 8 ? 6 : clase] / 3.6;
}

enum class TransportMode : std::uint8_t {
    AUTO = 0,       // mask=3, tope 75 km/h
    MOTO = 1,       // mask=3, tope 65 km/h
    BICICLETA = 2,  // mask=2, tope 18 km/h
    CAMINANDO = 3,  // mask=0, 4.5 km/h
};

inline TransportMode transport_mode_from_int(int mode_idx) {
    switch (mode_idx) {
        case 1: return TransportMode::MOTO;
        case 2: return TransportMode::BICICLETA;
        case 3: return TransportMode::CAMINANDO;
        case 0:
        default: return TransportMode::AUTO;
    }
}

inline TransportMode transport_mode_from_mask(std::uint8_t mode_mask,
                                              TransportMode preferred_veh = TransportMode::AUTO) {
    const std::uint8_t m = mode_mask & EDGE_MASCARA_MODO;
    if (m == 0) return TransportMode::CAMINANDO;
    if (m == EDGE_FLAG_SOLO_PEATONAL) return TransportMode::BICICLETA;
    return (preferred_veh == TransportMode::MOTO) ? TransportMode::MOTO : TransportMode::AUTO;
}

inline std::uint8_t mode_mask_for_transport(TransportMode mode) {
    switch (mode) {
        case TransportMode::AUTO:
        case TransportMode::MOTO:
            return static_cast<std::uint8_t>(EDGE_FLAG_CONTRAMANO | EDGE_FLAG_SOLO_PEATONAL);
        case TransportMode::BICICLETA:
            return static_cast<std::uint8_t>(EDGE_FLAG_SOLO_PEATONAL);
        case TransportMode::CAMINANDO:
            return 0;
    }
    return static_cast<std::uint8_t>(EDGE_FLAG_CONTRAMANO | EDGE_FLAG_SOLO_PEATONAL);
}

inline double tiempo_base_modo_s(float distance_m, float edge_auto_time_s, unsigned clase, TransportMode mode) {
    const double d = std::max(0.01, static_cast<double>(distance_m));
    switch (mode) {
        case TransportMode::CAMINANDO:
            return d / (4.5 / 3.6);
        case TransportMode::BICICLETA: {
            const double v_ms = std::min(18.0 / 3.6, velocidad_clase_ms(clase));
            return d / std::max(1.0, v_ms);
        }
        case TransportMode::MOTO: {
            const double v_ms = std::min(65.0 / 3.6, velocidad_clase_ms(clase));
            const double t_cap = d / std::max(1.0, v_ms);
            return (edge_auto_time_s > 0.0f) ? std::max(t_cap, static_cast<double>(edge_auto_time_s)) : t_cap;
        }
        case TransportMode::AUTO:
        default: {
            if (edge_auto_time_s > 0.0f) return static_cast<double>(edge_auto_time_s);
            return d / std::max(1.0, velocidad_clase_ms(clase));
        }
    }
}

inline double factor_pendiente_modo(float distance_m, std::int16_t delta_z_dm, TransportMode mode) {
    if (delta_z_dm == 0 || distance_m < 5.0f) return 1.0;
    const double dz_m = static_cast<double>(delta_z_dm) * 0.1;
    const double slope = std::clamp(dz_m / static_cast<double>(distance_m), -0.18, 0.18);
    switch (mode) {
        case TransportMode::CAMINANDO:
            return (slope >= 0.0) ? (1.0 + 3.5 * slope) : std::max(0.90, 1.0 + 0.45 * slope);
        case TransportMode::BICICLETA:
            return (slope >= 0.0) ? (1.0 + 4.5 * slope) : std::max(0.80, 1.0 + 0.90 * slope);
        case TransportMode::MOTO:
        case TransportMode::AUTO:
        default:
            return (slope >= 0.0) ? (1.0 + 2.5 * slope) : std::max(0.88, 1.0 + 0.40 * slope);
    }
}

inline double tiempo_arista_modo_s(float distance_m,
                                   float edge_auto_time_s,
                                   unsigned clase,
                                   std::int16_t delta_z_dm,
                                   TransportMode mode) {
    const double base_t = std::max(0.01, tiempo_base_modo_s(distance_m, edge_auto_time_s, clase, mode));
    return base_t * factor_pendiente_modo(distance_m, delta_z_dm, mode);
}

inline float costo_arista_dijkstra_modo(float distance_m,
                                        float edge_auto_time_s,
                                        unsigned clase,
                                        std::int16_t delta_z_dm,
                                        TransportMode mode,
                                        bool optimize_time) {
    if (!optimize_time) return std::max(0.01f, distance_m);
    return static_cast<float>(
        std::max(0.01, tiempo_arista_modo_s(distance_m, edge_auto_time_s, clase, delta_z_dm, mode)));
}

// Peso estrictamente positivo para Dijkstra Min-Heap: distancia pura o tiempo ajustado por pendiente (delta_z_dm).
inline float costo_arista_dijkstra(float distance_m, float travel_time_s, std::int16_t delta_z_dm, bool optimize_time) {
    return costo_arista_dijkstra_modo(distance_m, travel_time_s, 6u, delta_z_dm, TransportMode::AUTO, optimize_time);
}

}  // namespace routing_core
