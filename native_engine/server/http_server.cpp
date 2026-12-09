// Servidor HTTP C++20 opcional (Fase 4) sin dependencias externas (WinSock2 / POSIX + simdjson).
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

#include "routing_core/accelerator.hpp"
#include "routing_core/bellman_ford_energy.hpp"
#include "routing_core/cch_accelerator.hpp"
#include "routing_core/knapsack_solver.hpp"
#include "routing_core/mst_solver.hpp"
#include "simdjson.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace {

#ifdef _WIN32
using SocketHandle = SOCKET;
inline constexpr SocketHandle INVALID_SOCK = INVALID_SOCKET;
inline void close_socket(SocketHandle s) { closesocket(s); }
#else
using SocketHandle = int;
inline constexpr SocketHandle INVALID_SOCK = -1;
inline void close_socket(SocketHandle s) { close(s); }
#endif

std::string json_escape(std::string_view sv) {
    std::string out = "\"";
    for (unsigned char c : sv) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) out.push_back(' ');
                else out.push_back(static_cast<char>(c));
                break;
        }
    }
    out.push_back('"');
    return out;
}

std::string url_decode(std::string_view s) {
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        if (s[i] == '+') {
            out.push_back(' ');
        } else if (s[i] == '%' && i + 2 < s.size() &&
                   std::isxdigit(static_cast<unsigned char>(s[i + 1])) &&
                   std::isxdigit(static_cast<unsigned char>(s[i + 2]))) {
            const char hex[3] = {s[i + 1], s[i + 2], '\0'};
            out.push_back(static_cast<char>(std::strtol(hex, nullptr, 16)));
            i += 2;
        } else {
            out.push_back(s[i]);
        }
    }
    return out;
}

std::unordered_map<std::string, std::string> parse_query(std::string_view q) {
    std::unordered_map<std::string, std::string> out;
    std::size_t pos = 0;
    while (pos < q.size()) {
        std::size_t amp = q.find('&', pos);
        if (amp == std::string_view::npos) amp = q.size();
        const std::string_view pair = q.substr(pos, amp - pos);
        const std::size_t eq = pair.find('=');
        if (eq != std::string_view::npos) {
            out[url_decode(pair.substr(0, eq))] = url_decode(pair.substr(eq + 1));
        } else if (!pair.empty()) {
            out[url_decode(pair)] = "";
        }
        pos = amp + 1;
    }
    return out;
}

double param_double(const std::unordered_map<std::string, std::string>& qp, const std::string& k, double def) {
    auto it = qp.find(k);
    if (it == qp.end() || it->second.empty()) return def;
    try {
        return std::stod(it->second);
    } catch (...) {
        return def;
    }
}

int param_int(const std::unordered_map<std::string, std::string>& qp, const std::string& k, int def) {
    auto it = qp.find(k);
    if (it == qp.end() || it->second.empty()) return def;
    try {
        return std::stoi(it->second);
    } catch (...) {
        return def;
    }
}

std::string build_http_response(int status, const std::string& status_text, const std::string& body) {
    std::ostringstream os;
    os << "HTTP/1.1 " << status << ' ' << status_text << "\r\n"
       << "Content-Type: application/json; charset=utf-8\r\n"
       << "Access-Control-Allow-Origin: *\r\n"
       << "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
       << "Access-Control-Allow-Headers: Content-Type\r\n"
       << "Connection: close\r\n"
       << "Content-Length: " << body.size() << "\r\n\r\n"
       << body;
    return os.str();
}

routing_core::ProjectedStop snap_stop(routing_core::RoutingEngine& engine,
                                      int32_t stop_id,
                                      double lat,
                                      double lon,
                                      std::uint8_t mode_mask) {
    const auto snap = engine.mapMatch(lat, lon, -1.0, 250.0, mode_mask);
    routing_core::ProjectedStop st;
    st.stop_id = stop_id;
    if (snap.found) {
        st.node_ext = 0;
        st.edge_id = snap.edge_id;
        st.fraction_t = snap.fraction_t;
        st.lat = snap.proj_lat;
        st.lon = snap.proj_lon;
    }
    return st;
}

void handle_request(routing_core::RoutingEngine& engine,
                    const std::string& method,
                    const std::string& target,
                    const std::string& body,
                    std::string& out_resp) {
    if (method == "OPTIONS") {
        out_resp =
            "HTTP/1.1 204 No Content\r\n"
            "Access-Control-Allow-Origin: *\r\n"
            "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
            "Access-Control-Allow-Headers: Content-Type\r\n"
            "Connection: close\r\n"
            "Content-Length: 0\r\n\r\n";
        return;
    }

    const std::size_t qpos = target.find('?');
    const std::string path = (qpos == std::string::npos) ? target : target.substr(0, qpos);
    const std::string qstr = (qpos == std::string::npos) ? "" : target.substr(qpos + 1);
    const auto qp = parse_query(qstr);

    if (method == "GET" && path == "/health") {
        const auto& g = engine.grafo();
        std::ostringstream os;
        os << "{\"ok\":true,\"nodes\":" << g.numNodes()
           << ",\"base_edges\":" << g.baseEdgeCount()
           << ",\"total_edges\":" << g.totalEdgeIds()
           << ",\"delta_version\":" << g.deltaVersion() << "}";
        out_resp = build_http_response(200, "OK", os.str());
        return;
    }

    if (method == "GET" && path == "/api/v1/search") {
        std::string q;
        if (auto it = qp.find("q"); it != qp.end()) q = it->second;
        const int lim = std::clamp(param_int(qp, "limit", 10), 1, 50);
        const auto hits = engine.buscarPrefijo(q, 0x07, static_cast<std::size_t>(lim));
        std::ostringstream os;
        os << std::fixed << std::setprecision(6)
           << "{\"ok\":true,\"count\":" << hits.size() << ",\"hits\":[";
        for (std::size_t i = 0; i < hits.size(); ++i) {
            if (i > 0) os << ',';
            os << "{\"kind\":" << static_cast<int>(hits[i].kind)
               << ",\"id\":" << hits[i].id
               << ",\"nombre\":" << json_escape(hits[i].nombre)
               << ",\"subtitulo\":" << json_escape(hits[i].subtitulo)
               << ",\"lat\":" << hits[i].lat << ",\"lon\":" << hits[i].lon << "}";
        }
        os << "]}";
        out_resp = build_http_response(200, "OK", os.str());
        return;
    }

    if (method == "GET" && path == "/api/v1/route") {
        const double olat = param_double(qp, "orig_lat", 0.0);
        const double olon = param_double(qp, "orig_lon", 0.0);
        const double dlat = param_double(qp, "dest_lat", 0.0);
        const double dlon = param_double(qp, "dest_lon", 0.0);
        const int mode = std::clamp(param_int(qp, "mode", 0), 0, 3);
        const int algo = std::clamp(param_int(qp, "algo", routing_core::ROUTING_MODE_CCH_FASE4), 0, 3);
        const auto orig = snap_stop(engine, 1, olat, olon, static_cast<std::uint8_t>(mode));
        const auto dest = snap_stop(engine, 2, dlat, dlon, static_cast<std::uint8_t>(mode));
        if (orig.edge_id == routing_core::INVALID_EDGE || dest.edge_id == routing_core::INVALID_EDGE) {
            out_resp = build_http_response(400, "Bad Request", "{\"ok\":false,\"error\":\"No map-match found\"}");
            return;
        }
        engine.fijarModoAlgoritmo(static_cast<std::uint8_t>(algo));
        const auto rr = engine.calcularRutaProyectada(orig, {dest}, static_cast<std::uint8_t>(mode), false);
        std::ostringstream os;
        os << std::fixed << std::setprecision(6)
           << "{\"ok\":" << (rr.unreachable.empty() ? "true" : "false")
           << ",\"distance_m\":" << rr.stats.total_distance_m
           << ",\"time_s\":" << rr.stats.total_time_s
           << ",\"compute_time_us\":" << rr.stats.compute_time_us
           << ",\"nodes_expanded\":" << rr.stats.nodes_expanded
           << ",\"solver_code\":" << static_cast<int>(rr.stats.solver_code)
           << ",\"poly\":[";
        for (std::size_t i = 0; i < rr.poly_lat.size(); ++i) {
            if (i > 0) os << ',';
            os << '[' << rr.poly_lat[i] << ',' << rr.poly_lon[i] << ']';
        }
        os << "]}";
        out_resp = build_http_response(200, "OK", os.str());
        return;
    }

    if (method == "GET" && path == "/api/v1/energy-route") {
        const double olat = param_double(qp, "orig_lat", 0.0);
        const double olon = param_double(qp, "orig_lon", 0.0);
        const double dlat = param_double(qp, "dest_lat", 0.0);
        const double dlon = param_double(qp, "dest_lon", 0.0);
        routing_core::EnergyModelParams ep;
        ep.mass_kg = param_double(qp, "mass_kg", 1600.0);
        ep.regen_efficiency = param_double(qp, "regen", 0.65);
        const auto orig = snap_stop(engine, 1, olat, olon, 0);
        const auto dest = snap_stop(engine, 2, dlat, dlon, 0);
        if (orig.edge_id == routing_core::INVALID_EDGE || dest.edge_id == routing_core::INVALID_EDGE) {
            out_resp = build_http_response(400, "Bad Request", "{\"ok\":false,\"error\":\"No map-match found\"}");
            return;
        }
        const auto er = engine.calcularRutaEnergeticaBellmanFord(orig, dest, 0, ep);
        std::ostringstream os;
        os << std::fixed << std::setprecision(6)
           << "{\"ok\":" << (er.found ? "true" : "false")
           << ",\"found\":" << (er.found ? "true" : "false")
           << ",\"negative_cycle_detected\":" << (er.negative_cycle_detected ? "true" : "false")
           << ",\"total_energy_wh\":" << er.total_energy_wh
           << ",\"regen_recovered_wh\":" << er.regen_recovered_wh
           << ",\"total_distance_m\":" << er.total_distance_m
           << ",\"elevation_gain_m\":" << er.elevation_gain_m
           << ",\"elevation_loss_m\":" << er.elevation_loss_m
           << ",\"negative_edges_traversed\":" << er.negative_edges_traversed
           << ",\"compute_time_us\":" << er.compute_time_us
           << ",\"poly\":[";
        for (std::size_t i = 0; i < er.poly_lat.size(); ++i) {
            if (i > 0) os << ',';
            os << '[' << er.poly_lat[i] << ',' << er.poly_lon[i] << ']';
        }
        os << "]}";
        out_resp = build_http_response(200, "OK", os.str());
        return;
    }

    if (method == "GET" && path == "/api/v1/mst") {
        routing_core::MstOptions opts;
        opts.min_lat = param_double(qp, "min_lat", -15.86);
        opts.min_lon = param_double(qp, "min_lon", -70.05);
        opts.max_lat = param_double(qp, "max_lat", -15.82);
        opts.max_lon = param_double(qp, "max_lon", -70.00);
        if (auto it = qp.find("algo"); it != qp.end() && it->second == "prim") opts.use_prim = true;
        const auto mst = engine.calcularMstSector(opts);
        const std::string geo = routing_core::MstSolver::exportGeoJson(engine.grafo(), mst);
        std::ostringstream os;
        os << std::fixed << std::setprecision(3)
           << "{\"ok\":" << (mst.ok ? "true" : "false")
           << ",\"algorithm_code\":" << static_cast<int>(mst.algorithm_code)
           << ",\"nodes_covered\":" << mst.nodes_covered
           << ",\"edges_selected\":" << mst.edges_selected
           << ",\"components\":" << mst.components
           << ",\"total_length_m\":" << mst.total_length_m
           << ",\"original_length_m\":" << mst.original_length_m
           << ",\"estimated_cost_soles\":" << mst.estimated_cost_soles
           << ",\"compute_time_us\":" << mst.compute_time_us
           << ",\"geojson\":" << geo << "}";
        out_resp = build_http_response(200, "OK", os.str());
        return;
    }

    if (method == "POST" && path == "/api/v1/knapsack") {
        try {
            simdjson::ondemand::parser parser;
            simdjson::padded_string padded(body);
            auto doc = parser.iterate(padded);
            double capacity_kg = 100.0;
            bool fractional = false;
            if (auto v = doc["capacity_kg"]; !v.error()) capacity_kg = v.get_double().value();
            if (auto v = doc["fractional"]; !v.error()) fractional = v.get_bool().value();

            std::vector<routing_core::CargoItem> items;
            if (auto arr = doc["items"].get_array(); !arr.error()) {
                for (auto el : arr) {
                    auto obj = el.get_object();
                    routing_core::CargoItem ci;
                    if (auto id = obj["id"]; !id.error()) ci.item_id = static_cast<std::int32_t>(id.get_int64().value());
                    if (auto w = obj["weight_kg"]; !w.error()) ci.weight_kg = w.get_double().value();
                    if (auto val = obj["value"]; !val.error()) ci.value = val.get_double().value();
                    items.push_back(ci);
                }
            }
            const auto kr = fractional
                                ? routing_core::KnapsackSolver::solveFractional(items, capacity_kg)
                                : routing_core::KnapsackSolver::solve01(items, capacity_kg);
            std::ostringstream os;
            os << std::fixed << std::setprecision(3)
               << "{\"ok\":true,\"num_selected\":" << kr.selected.size()
               << ",\"total_weight_kg\":" << kr.total_weight_kg
               << ",\"total_value\":" << kr.total_value
               << ",\"compute_time_us\":" << kr.compute_time_us
               << ",\"selected\":[";
            for (std::size_t i = 0; i < kr.selected.size(); ++i) {
                if (i > 0) os << ',';
                os << "{\"item_id\":" << kr.selected[i].item_id
                   << ",\"fraction\":" << kr.selected[i].fraction
                   << ",\"used_weight_kg\":" << kr.selected[i].used_weight_kg
                   << ",\"gained_value\":" << kr.selected[i].gained_value << "}";
            }
            os << "]}";
            out_resp = build_http_response(200, "OK", os.str());
        } catch (...) {
            out_resp = build_http_response(400, "Bad Request", "{\"ok\":false,\"error\":\"Invalid JSON payload\"}");
        }
        return;
    }

    out_resp = build_http_response(404, "Not Found", "{\"ok\":false,\"error\":\"Endpoint not found\"}");
}

}  // namespace

int main(int argc, char* argv[]) {
    std::string graph_path = "flutter_app/assets/data/puno_region_v2.prv2";
    std::string host = "127.0.0.1";
    int port = 8080;

    for (int i = 1; i + 1 < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--graph") graph_path = argv[++i];
        else if (arg == "--host") host = argv[++i];
        else if (arg == "--port") port = std::atoi(argv[++i]);
    }

    routing_core::RoutingEngine engine;
    if (!engine.cargarBinario(graph_path)) {
        std::cerr << "[enrutador_server] Error al cargar grafo: " << graph_path << "\n";
        return 1;
    }
    engine.prepararCch(0, false);

#ifdef _WIN32
    WSADATA wsa_data{};
    if (WSAStartup(MAKEWORD(2, 2), &wsa_data) != 0) {
        std::cerr << "[enrutador_server] WSAStartup fallo.\n";
        return 1;
    }
#endif

    SocketHandle srv = socket(AF_INET, SOCK_STREAM, 0);
    if (srv == INVALID_SOCK) {
        std::cerr << "[enrutador_server] Error creando socket.\n";
        return 1;
    }

    int opt = 1;
    setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, reinterpret_cast<const char*>(&opt), sizeof(opt));

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(static_cast<std::uint16_t>(port));
    inet_pton(AF_INET, host.c_str(), &addr.sin_addr);

    if (bind(srv, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) != 0 || listen(srv, 16) != 0) {
        std::cerr << "[enrutador_server] Error en bind/listen " << host << ":" << port << "\n";
        close_socket(srv);
        return 1;
    }

    std::cout << "[enrutador_server] Escuchando en http://" << host << ":" << port
              << " (" << engine.grafo().numNodes() << " nodos)\n" << std::flush;

    while (true) {
        SocketHandle cli = accept(srv, nullptr, nullptr);
        if (cli == INVALID_SOCK) continue;

        std::string raw;
        char buf[4096];
        std::size_t hdr_end = std::string::npos;
        while (hdr_end == std::string::npos) {
            const int n = recv(cli, buf, sizeof(buf), 0);
            if (n <= 0) break;
            raw.append(buf, static_cast<std::size_t>(n));
            hdr_end = raw.find("\r\n\r\n");
            if (raw.size() > 1024 * 1024) break;
        }
        if (hdr_end != std::string::npos) {
            const std::string headers = raw.substr(0, hdr_end);
            std::string body = raw.substr(hdr_end + 4);

            std::size_t content_length = 0;
            std::istringstream hs(headers);
            std::string req_line;
            std::getline(hs, req_line);
            if (!req_line.empty() && req_line.back() == '\r') req_line.pop_back();
            std::string line;
            while (std::getline(hs, line)) {
                std::string low = line;
                std::transform(low.begin(), low.end(), low.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
                if (low.rfind("content-length:", 0) == 0) {
                    content_length = static_cast<std::size_t>(std::strtoull(low.c_str() + 15, nullptr, 10));
                }
            }
            while (body.size() < content_length) {
                const int n = recv(cli, buf, sizeof(buf), 0);
                if (n <= 0) break;
                body.append(buf, static_cast<std::size_t>(n));
            }
            if (body.size() > content_length && content_length > 0) body.resize(content_length);

            std::istringstream rl(req_line);
            std::string method, target;
            rl >> method >> target;

            std::string resp;
            handle_request(engine, method, target, body, resp);
            std::size_t sent = 0;
            while (sent < resp.size()) {
                const int n = send(cli, resp.data() + sent, static_cast<int>(resp.size() - sent), 0);
                if (n <= 0) break;
                sent += static_cast<std::size_t>(n);
            }
        }
        close_socket(cli);
    }

    close_socket(srv);
#ifdef _WIN32
    WSACleanup();
#endif
    return 0;
}
