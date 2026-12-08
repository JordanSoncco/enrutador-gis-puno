#pragma once
// Lector binario PRV2 (con elevacion DEM y CSR preconstruido) y retrocompatible con PRV1.
#include <string>

#include "routing_core/graph_csr.hpp"

namespace routing_core {

bool cargarBinarioPRV(const std::string& ruta, GrafoVialCSR& grafo);

}  // namespace routing_core
