#ifndef GEOJSON_PARSER_HPP
#define GEOJSON_PARSER_HPP

#include "enrutador.hpp"
#include "routing_core/cadastre_pipeline.hpp"

#include <string>
#include <unordered_map>
#include <utility>

struct CoordenadaGPS {
    double lat = 0.0;
    double lon = 0.0;
};

class GeoJsonParser {
public:
    static bool cargar(EnrutadorUrbano& enrutador, const std::string& rutaArchivo,
                       std::unordered_map<int, CoordenadaGPS>* outCoordenadas = nullptr) {
        std::unordered_map<int, std::pair<double, double>> tmp;
        routing_core::CadastreOptions opts;
        opts.commit = true;
        opts.mark_as_catastro = false;
        opts.layer_id = 0;

        const routing_core::CadastreReport rep = routing_core::CadastrePipeline::procesar(
            enrutador.core().grafo(),
            enrutador.core().rtree(),
            rutaArchivo,
            opts,
            outCoordenadas ? &tmp : nullptr);

        if (outCoordenadas) {
            for (const auto& [id, p] : tmp) {
                (*outCoordenadas)[id] = CoordenadaGPS{p.first, p.second};
            }
        }
        return rep.ok;
    }
};

inline bool cargarDesdeGeoJSON(EnrutadorUrbano& enrutador, const std::string& rutaArchivo) {
    return GeoJsonParser::cargar(enrutador, rutaArchivo);
}

#endif
