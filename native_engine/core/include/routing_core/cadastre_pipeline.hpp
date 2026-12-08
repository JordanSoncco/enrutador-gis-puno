#pragma once
// CadastrePipeline: simdjson + deteccion/reproyeccion UTM 19S + snapping + planar noding + Dry-Run.
#include <string>
#include <unordered_map>

#include "routing_core/graph_csr.hpp"
#include "routing_core/spatial_rtree.hpp"
#include "routing_core/types.hpp"

namespace routing_core {

struct CadastreOptions {
    bool is_inline_json = false;
    bool commit = true;
    bool mark_as_catastro = true;
    double snap_vertex_m = 2.0;
    double snap_dangle_m = 12.0;
    std::uint32_t layer_id = 1;
};

class CadastrePipeline {
public:
    static CadastreReport procesar(
        GrafoVialCSR& grafo,
        FlatRTree& rtree,
        const std::string& ruta_o_json,
        const CadastreOptions& opts = CadastreOptions{},
        std::unordered_map<int, std::pair<double, double>>* out_coords = nullptr);
};

}  // namespace routing_core
