#include "enrutador.hpp"
#include "geojson_parser.hpp"
#include <cmath>
#include <fstream>
#include <iostream>
#include <string>
#include <unordered_map>
#include <vector>

using namespace std;

static string localizarArchivo(const string& relativo) {
    const vector<string> prefijos = {"", "../", "../../"};
    for (const auto& p : prefijos) {
        ifstream f(p + relativo);
        if (f.good()) return p + relativo;
    }
    return relativo;
}

int main(int argc, char* argv[]) {
    string rutaMapa = (argc > 1) ? argv[1] : localizarArchivo("assets/data/mapa.txt");

    EnrutadorUrbano motor;
    if (!motor.cargarDesdeArchivo(rutaMapa)) {
        cerr << "[ERROR] No se pudo cargar: " << rutaMapa << "\n";
        return 1;
    }

    int fallos = 0;

    // Prueba 1: Camino minimo A -> B (UNAP [1] -> Terminal Terrestre [6])
    unordered_map<int, double> dist;
    unordered_map<int, int> padres;
    motor.calcularRutaMasCorta(1, dist, padres);
    vector<int> camino1 = motor.reconstruirCamino(1, 6, padres);
    bool ok1 = (std::abs(dist[6] - 2550.0) < 1e-6) &&
               (camino1 == vector<int>{1, 2, 3, 5, 6});
    cout << "[Prueba 1] Ruta A->B (UNAP -> Terminal): " << dist[6] << " m | "
         << (ok1 ? "PASS" : "FAIL") << "\n";
    if (!ok1) ++fallos;

    // Prueba 2: Bloqueo de jiron completo ("Av. Simon Bolivar") y desvio por Costanera
    motor.bloquearJironCompleto("Av. Simon Bolivar", true);
    motor.calcularRutaMasCorta(1, dist, padres);
    vector<int> camino2 = motor.reconstruirCamino(1, 6, padres);
    bool ok2 = (std::abs(dist[6] - 2650.0) < 1e-6) &&
               (camino2 == vector<int>{1, 2, 7, 6});
    cout << "[Prueba 2] Bloqueo Av. Simon Bolivar (desvio Costanera): " << dist[6] << " m | "
         << (ok2 ? "PASS" : "FAIL") << "\n";
    if (!ok2) ++fallos;
    motor.bloquearJironCompleto("Av. Simon Bolivar", false);

    // Prueba 3: TSP Voraz (multiples entregas desde UNAP [1] hacia {6, 4, 8})
    const vector<int> entregas3 = {6, 4, 8};
    Recorrido rec3 = motor.optimizarMultiplesEntregas(1, entregas3);
    bool ok3 = (std::abs(rec3.distanciaTotal - 3150.0) < 1e-6) &&
               (rec3.ordenEntregas == vector<int>{4, 8, 6}) &&
               rec3.inalcanzables.empty();
    cout << "[Prueba 3] TSP Voraz {6,4,8}: " << rec3.distanciaTotal << " m, orden [4,8,6] | "
         << (ok3 ? "PASS" : "FAIL") << "\n";
    if (!ok3) ++fallos;

    // Prueba 4: Deteccion de entregas inalcanzables (aislando Terminal Terrestre [6])
    motor.bloquearCalle(5, 6);
    motor.bloquearEsquina(7, true);
    const vector<int> entregas4 = {4, 6};
    Recorrido rec4 = motor.optimizarMultiplesEntregas(1, entregas4);
    bool ok4 = (std::abs(rec4.distanciaTotal - 1550.0) < 1e-6) &&
               (rec4.ordenEntregas == vector<int>{4}) &&
               (rec4.inalcanzables == vector<int>{6});
    cout << "[Prueba 4] Deteccion de inalcanzables (nodo 6 aislado): "
         << (ok4 ? "PASS" : "FAIL") << "\n";
    if (!ok4) ++fallos;

    motor.desbloquearCalle(5, 6);
    motor.bloquearEsquina(7, false);

    cout << "Resumen CLI: " << (4 - fallos) << "/4 pruebas superadas.\n";
    return fallos == 0 ? 0 : 1;
}
