#include "ffi_bridge.h"
#include "enrutador.hpp"
#include "geojson_parser.hpp"
#include <cstring>
#include <string>
#include <vector>

namespace {
bool terminaCon(const std::string& texto, const std::string& sufijo) {
    if (texto.size() < sufijo.size()) return false;
    return texto.compare(texto.size() - sufijo.size(), sufijo.size(), sufijo) == 0;
}
} // namespace

extern "C" {

void* motor_crear() {
    try {
        return new EnrutadorUrbano();
    } catch (...) {
        return nullptr;
    }
}

void motor_destruir(void* ptr) {
    try {
        delete static_cast<EnrutadorUrbano*>(ptr);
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
            for (size_t i = 0; i < r.camino.size(); ++i) {
                out_camino[i] = r.camino[i];
            }
        }
        if (out_num_camino) {
            *out_num_camino = static_cast<int>(r.camino.size());
        }
        if (out_inalcanzables) {
            for (size_t i = 0; i < r.inalcanzables.size(); ++i) {
                out_inalcanzables[i] = r.inalcanzables[i];
            }
        }
        if (out_num_inalcanzables) {
            *out_num_inalcanzables = static_cast<int>(r.inalcanzables.size());
        }
        if (out_distancia) {
            *out_distancia = r.distanciaTotal;
        }
        return static_cast<int>(r.camino.size());
    } catch (...) {
        if (out_num_camino) *out_num_camino = 0;
        if (out_num_inalcanzables) *out_num_inalcanzables = 0;
        if (out_distancia) *out_distancia = 0.0;
        return 0;
    }
}

// --- Extension regional (Region Puno, formato PRV1) ---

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
    static_cast<EnrutadorUrbano*>(ptr)->fijarMascaraModo(static_cast<unsigned char>(mascara));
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
        if (out_camino) {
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

} // extern "C"
