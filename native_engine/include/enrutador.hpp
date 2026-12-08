#ifndef ENRUTADOR_HPP
#define ENRUTADOR_HPP

// Fachada compatible EnrutadorUrbano -> delega al nucleo cache-friendly C++20 (routing_core).
// Sin `using namespace std;` en cabecera.

#include "routing_core/accelerator.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

inline constexpr double INFINITO = std::numeric_limits<double>::infinity();

// Representa una cuadra que conecta dos esquinas en la red vial (compatibilidad API)
struct Calle {
    int destino = 0;
    double distancia = 0.0;
    std::string nombreJiron;
    bool estaBloqueada = false;
    unsigned char flags = 0;
};

// Resultado de planificar un recorrido con varias entregas
struct Recorrido {
    std::vector<int> camino;
    std::vector<int> ordenEntregas;
    std::vector<int> inalcanzables;
    double distanciaTotal = 0.0;
};

class EnrutadorUrbano {
private:
    std::unique_ptr<routing_core::RoutingEngine> engine_;

    void fijarBloqueoCalle(int a, int b, bool estado) {
        auto& g = engine_->grafo();
        const routing_core::NodeId ua = g.nodoDeExterno(a);
        const routing_core::NodeId ub = g.nodoDeExterno(b);
        if (ua != routing_core::INVALID_NODE && ub != routing_core::INVALID_NODE) {
            g.bloquearAristasEntre(ua, ub, estado);
        }
    }

public:
    static constexpr unsigned char CALLE_CONTRAMANO = 1;
    static constexpr unsigned char CALLE_SOLO_PEATONAL = 2;
    static constexpr unsigned char VIA_SENTIDO_UNICO = 1;
    static constexpr unsigned char VIA_PEATONAL = 2;

    EnrutadorUrbano() : engine_(std::make_unique<routing_core::RoutingEngine>()) {}
    ~EnrutadorUrbano() = default;
    EnrutadorUrbano(EnrutadorUrbano&&) noexcept = default;
    EnrutadorUrbano& operator=(EnrutadorUrbano&&) noexcept = default;
    EnrutadorUrbano(const EnrutadorUrbano&) = delete;
    EnrutadorUrbano& operator=(const EnrutadorUrbano&) = delete;

    routing_core::RoutingEngine& core() { return *engine_; }
    const routing_core::RoutingEngine& core() const { return *engine_; }

    static double distanciaHaversine(double lat1, double lon1, double lat2, double lon2) {
        return routing_core::haversine_m(lat1, lon1, lat2, lon2);
    }

    void agregarEsquina(int id, const std::string& nombre) {
        engine_->grafo().agregarNodo(id, false, 0.0, 0.0, 3827, nombre, 0);
    }

    void agregarCalle(int origen, int destino, double distancia, const std::string& jiron = "Via_Local") {
        agregarCalleConFlags(origen, destino, distancia, jiron, 0);
    }

    void agregarCalleConFlags(int origen, int destino, double distancia,
                              const std::string& jiron, unsigned char flagsVia) {
        auto& g = engine_->grafo();
        const routing_core::NodeId u = g.agregarNodo(origen, false, 0.0, 0.0, 3827, {}, 0);
        const routing_core::NodeId v = g.agregarNodo(destino, false, 0.0, 0.0, 3827, {}, 0);
        const routing_core::NameId nid = g.pool().intern(jiron.empty() ? std::string("Via_Local") : jiron);
        const std::uint8_t clase = (flagsVia & VIA_PEATONAL) ? 8 : 6;
        const float t_s = static_cast<float>(distancia / routing_core::velocidad_clase_ms(clase));
        std::uint16_t fuv = static_cast<std::uint16_t>(clase << routing_core::EDGE_CLASE_SHIFT);
        if (flagsVia & VIA_PEATONAL) fuv |= routing_core::EDGE_FLAG_SOLO_PEATONAL;
        std::uint16_t fvu = fuv | ((flagsVia & VIA_SENTIDO_UNICO) ? routing_core::EDGE_FLAG_CONTRAMANO : 0);
        g.agregarArista(u, v, static_cast<float>(distancia), t_s, nid, fuv, fvu, 0);
    }

    void eliminarCalle(int a, int b) {
        auto& g = engine_->grafo();
        const routing_core::NodeId ua = g.nodoDeExterno(a);
        const routing_core::NodeId ub = g.nodoDeExterno(b);
        if (ua != routing_core::INVALID_NODE && ub != routing_core::INVALID_NODE) {
            g.eliminarAristasEntre(ua, ub);
        }
    }

    void bloquearCalle(int a, int b)    { fijarBloqueoCalle(a, b, true); }
    void desbloquearCalle(int a, int b) { fijarBloqueoCalle(a, b, false); }

    void bloquearEsquina(int id, bool estado = true) {
        auto& g = engine_->grafo();
        const routing_core::NodeId nid = g.nodoDeExterno(id);
        if (nid != routing_core::INVALID_NODE) g.bloquearNodo(nid, estado);
    }

    void bloquearJironCompleto(const std::string& jiron, bool estado = true) {
        auto& g = engine_->grafo();
        routing_core::NameId nid = g.pool().find(jiron);
        if (nid == routing_core::INVALID_NAME) nid = g.pool().find_normalized(jiron);
        if (nid != routing_core::INVALID_NAME) g.bloquearJiron(nid, estado);
    }

    std::string nombre(int id) const {
        const auto& g = engine_->grafo();
        const routing_core::NodeId nid = g.nodoDeExterno(id);
        if (nid == routing_core::INVALID_NODE) return std::to_string(id);
        const std::string s = g.nombreNodo(nid);
        return s.empty() ? std::to_string(id) : s;
    }

    bool cargarDesdeArchivo(const std::string& ruta) {
        return engine_->cargarTxt(ruta);
    }

    bool cargarDesdeBinario(const std::string& ruta) {
        return engine_->cargarBinario(ruta);
    }

    void fijarMascaraModo(unsigned char mascara) {
        engine_->fijarMascaraModo(mascara);
    }

    unsigned char mascaraModoActual() const {
        return engine_->mascaraModo();
    }

    std::size_t totalEsquinasGrafo() const {
        return engine_->grafo().activeNodeCount();
    }

    void calcularRutaMasCorta(int inicio,
                              std::unordered_map<int, double>& distancias,
                              std::unordered_map<int, int>& padres) const {
        engine_->calcularDijkstraLegacy(inicio, {}, 0, distancias, padres);
    }

    void calcularRutaMasCortaModo(int inicio,
                                  const std::vector<int>& objetivos,
                                  std::unordered_map<int, double>& distancias,
                                  std::unordered_map<int, int>& padres) const {
        engine_->calcularDijkstraLegacy(inicio, objetivos, engine_->mascaraModo(), distancias, padres);
    }

    std::vector<int> reconstruirCamino(int inicio, int destino,
                                       const std::unordered_map<int, int>& padres) const {
        std::vector<int> camino = {destino};
        int v = destino;
        while (v != inicio) {
            auto it = padres.find(v);
            if (it == padres.end()) return {};
            v = it->second;
            camino.push_back(v);
        }
        std::reverse(camino.begin(), camino.end());
        return camino;
    }

    Recorrido optimizarMultiplesEntregas(int inicio, const std::vector<int>& entregas) const {
        return optimizarConMascara(inicio, entregas, 0);
    }

    Recorrido optimizarMultiplesEntregasModo(int inicio, const std::vector<int>& entregas) const {
        return optimizarConMascara(inicio, entregas, engine_->mascaraModo());
    }

private:
    Recorrido optimizarConMascara(int inicio, const std::vector<int>& entregas, std::uint8_t mask) const {
        Recorrido r;
        if (entregas.empty()) {
            r.camino.push_back(inicio);
            return r;
        }
        routing_core::ProjectedStop org;
        org.stop_id = inicio;
        org.node_ext = inicio;

        std::vector<routing_core::ProjectedStop> targets;
        targets.reserve(entregas.size());
        for (int e : entregas) {
            routing_core::ProjectedStop s;
            s.stop_id = e;
            s.node_ext = e;
            targets.push_back(s);
        }

        routing_core::RouteResult rr = engine_->calcularRutaProyectada(org, targets, mask, false);
        r.camino = std::move(rr.external_nodes);
        if (r.camino.empty()) r.camino.push_back(inicio);
        r.ordenEntregas = std::move(rr.delivery_order);
        r.inalcanzables = std::move(rr.unreachable);
        r.distanciaTotal = rr.stats.total_distance_m;
        return r;
    }
};

#endif
