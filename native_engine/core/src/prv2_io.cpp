#include "routing_core/prv2_io.hpp"

#include <cstring>
#include <filesystem>
#include <fstream>
#include <vector>

namespace routing_core {

namespace {

inline std::size_t pad4(std::size_t n) { return (4 - (n & 3u)) & 3u; }

template <class T>
bool leer_pod(const char* base, std::size_t total, std::size_t offset, T& out) {
    if (offset + sizeof(T) > total) return false;
    std::memcpy(&out, base + offset, sizeof(T));
    return true;
}

bool leer_archivo_completo(const std::string& ruta, std::vector<char>& datos) {
    std::ifstream archivo;
    try {
        std::u8string u8(reinterpret_cast<const char8_t*>(ruta.data()), ruta.size());
        archivo.open(std::filesystem::path(u8), std::ios::binary | std::ios::ate);
    } catch (...) {
    }
    if (!archivo) {
        archivo.open(ruta, std::ios::binary | std::ios::ate);
    }
    if (!archivo) return false;
    const std::streamsize tam = archivo.tellg();
    if (tam < 56) return false;
    datos.resize(static_cast<std::size_t>(tam));
    archivo.seekg(0);
    return static_cast<bool>(archivo.read(datos.data(), tam));
}

bool parsear_prv1(const std::vector<char>& datos, GrafoVialCSR& grafo) {
    const std::size_t total = datos.size();
    const char* p = datos.data();
    std::uint32_t nNodos = 0, nAristas = 0, nGeom = 0, nNombres = 0, nPoi = 0;
    if (!leer_pod(p, total, 8, nNodos) || !leer_pod(p, total, 12, nAristas) ||
        !leer_pod(p, total, 16, nGeom) || !leer_pod(p, total, 20, nNombres) ||
        !leer_pod(p, total, 24, nPoi))
        return false;

    std::size_t pos = 56;
    auto check = [&](std::size_t bytes) -> bool {
        if (pos + bytes > total) return false;
        pos += bytes;
        return true;
    };

    const std::size_t pLat = pos;        if (!check(std::size_t(nNodos) * 4)) return false;
    const std::size_t pLon = pos;        if (!check(std::size_t(nNodos) * 4)) return false;
    const std::size_t pOrig = pos;       if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pDest = pos;       if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pMetros = pos;     if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pClase = pos;      if (!check(std::size_t(nAristas) + pad4(nAristas))) return false;
    const std::size_t pFlags = pos;      if (!check(std::size_t(nAristas) + pad4(nAristas))) return false;
    const std::size_t pNomIdx = pos;     if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pLocIdx = pos;     if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pGeomIni = pos;    if (!check((std::size_t(nAristas) + 1) * 4)) return false;
    const std::size_t pGeomLat = pos;    if (!check(std::size_t(nGeom) * 4)) return false;
    const std::size_t pGeomLon = pos;    if (!check(std::size_t(nGeom) * 4)) return false;
    const std::size_t pOffs = pos;       if (!check((std::size_t(nNombres) + 1) * 4)) return false;

    std::uint32_t bytesNombres = 0;
    if (!leer_pod(p, total, pOffs + std::size_t(nNombres) * 4, bytesNombres)) return false;
    const std::size_t pTexto = pos;
    if (!check(std::size_t(bytesNombres) + pad4(bytesNombres))) return false;

    const std::size_t pPoiNodo = pos;    if (!check(std::size_t(nPoi) * 4)) return false;
    const std::size_t pPoiTipo = pos;    if (!check(std::size_t(nPoi) + pad4(nPoi))) return false;
    const std::size_t pPoiNom = pos;     if (!check(std::size_t(nPoi) * 4)) return false;
    const std::size_t pPoiLat = pos;     if (!check(std::size_t(nPoi) * 4)) return false;
    const std::size_t pPoiLon = pos;     if (!check(std::size_t(nPoi) * 4)) return false;

    std::vector<std::string> nombres(nNombres);
    for (std::uint32_t i = 0; i < nNombres; ++i) {
        std::uint32_t a = 0, b = 0;
        leer_pod(p, total, pOffs + std::size_t(i) * 4, a);
        leer_pod(p, total, pOffs + std::size_t(i + 1) * 4, b);
        if (b < a || pTexto + b > total) return false;
        nombres[i].assign(p + pTexto + a, b - a);
    }

    BaseGraphData d;
    d.lat_e6.resize(nNodos);
    d.lon_e6.resize(nNodos);
    d.elev_m.assign(nNodos, 3827);
    if (nNodos > 0) {
        std::memcpy(d.lat_e6.data(), p + pLat, std::size_t(nNodos) * 4);
        std::memcpy(d.lon_e6.data(), p + pLon, std::size_t(nNodos) * 4);
    }

    d.edge_u.resize(nAristas);
    d.edge_v.resize(nAristas);
    d.edge_m.resize(nAristas);
    d.edge_t.resize(nAristas);
    d.edge_clase.resize(nAristas);
    d.edge_via.resize(nAristas);
    d.edge_name.resize(nAristas);
    d.geom_head.resize(std::size_t(nAristas) + 1);
    d.geom_lat.resize(nGeom);
    d.geom_lon.resize(nGeom);

    if (nAristas > 0) {
        std::memcpy(d.edge_u.data(), p + pOrig, std::size_t(nAristas) * 4);
        std::memcpy(d.edge_v.data(), p + pDest, std::size_t(nAristas) * 4);
        std::memcpy(d.edge_m.data(), p + pMetros, std::size_t(nAristas) * 4);
        std::memcpy(d.edge_clase.data(), p + pClase, nAristas);
        std::memcpy(d.edge_via.data(), p + pFlags, nAristas);
        std::memcpy(d.geom_head.data(), p + pGeomIni, (std::size_t(nAristas) + 1) * 4);
    } else {
        d.geom_head[0] = 0;
    }
    if (nGeom > 0) {
        std::memcpy(d.geom_lat.data(), p + pGeomLat, std::size_t(nGeom) * 4);
        std::memcpy(d.geom_lon.data(), p + pGeomLon, std::size_t(nGeom) * 4);
    }

    // Construir pool con claves desambiguadas "Jiron (Localidad)"
    StringPool tmp_pool;
    tmp_pool.intern("Vía Local Puno");
    std::unordered_map<std::uint64_t, NameId> pair_to_id;
    for (std::uint32_t e = 0; e < nAristas; ++e) {
        d.edge_t[e] = static_cast<float>(d.edge_m[e] / velocidad_clase_ms(d.edge_clase[e]));
        std::uint32_t ni = 0, li = 0;
        leer_pod(p, total, pNomIdx + std::size_t(e) * 4, ni);
        leer_pod(p, total, pLocIdx + std::size_t(e) * 4, li);
        const std::uint64_t k = (static_cast<std::uint64_t>(ni) << 32) | li;
        auto it = pair_to_id.find(k);
        if (it == pair_to_id.end()) {
            std::string clave = "Vía Local Puno";
            if (ni > 0 && ni < nNombres && !nombres[ni].empty()) {
                clave = nombres[ni];
                if (li > 0 && li < nNombres && !nombres[li].empty() && nombres[li] != "Puno") {
                    clave += " (" + nombres[li] + ")";
                }
            }
            const NameId nid = tmp_pool.intern(clave);
            it = pair_to_id.emplace(k, nid).first;
        }
        d.edge_name[e] = it->second;
    }

    d.pool_names.resize(tmp_pool.size());
    for (std::size_t i = 0; i < tmp_pool.size(); ++i) {
        d.pool_names[i] = std::string(tmp_pool.get(static_cast<NameId>(i)));
    }

    d.pois.reserve(nPoi);
    for (std::uint32_t i = 0; i < nPoi; ++i) {
        PoiBase poi;
        std::uint32_t pn = 0, pni = 0;
        std::int32_t pla = 0, plo = 0;
        leer_pod(p, total, pPoiNodo + std::size_t(i) * 4, pn);
        poi.tipo = static_cast<std::uint8_t>(p[pPoiTipo + i]);
        leer_pod(p, total, pPoiNom + std::size_t(i) * 4, pni);
        leer_pod(p, total, pPoiLat + std::size_t(i) * 4, pla);
        leer_pod(p, total, pPoiLon + std::size_t(i) * 4, plo);
        poi.node = pn;
        poi.nombre = (pni < nNombres && !nombres[pni].empty()) ? nombres[pni] : std::string("POI");
        poi.lat = pla / 1e6;
        poi.lon = plo / 1e6;
        d.pois.push_back(std::move(poi));
    }

    return grafo.cargarBase(std::move(d));
}

bool parsear_prv2(const std::vector<char>& datos, GrafoVialCSR& grafo) {
    const std::size_t total = datos.size();
    if (total < 64) return false;
    const char* p = datos.data();

    std::uint16_t version = 0, flags_hdr = 0;
    std::uint32_t nNodos = 0, nAristas = 0, nDirEdges = 0, nGeom = 0, nNombres = 0, nCodCat = 0, nPoi = 0;
    if (!leer_pod(p, total, 4, version) || !leer_pod(p, total, 6, flags_hdr) ||
        !leer_pod(p, total, 8, nNodos) || !leer_pod(p, total, 12, nAristas) ||
        !leer_pod(p, total, 16, nDirEdges) || !leer_pod(p, total, 20, nGeom) ||
        !leer_pod(p, total, 24, nNombres) || !leer_pod(p, total, 28, nCodCat) ||
        !leer_pod(p, total, 32, nPoi))
        return false;

    std::size_t pos = 64;
    auto check = [&](std::size_t bytes) -> bool {
        if (pos + bytes > total) return false;
        pos += bytes;
        return true;
    };

    const std::size_t pLat = pos;       if (!check(std::size_t(nNodos) * 4)) return false;
    const std::size_t pLon = pos;       if (!check(std::size_t(nNodos) * 4)) return false;
    const std::size_t pElev = pos;      if (!check(std::size_t(nNodos) * 2 + pad4(std::size_t(nNodos) * 2))) return false;
    const std::size_t pOrig = pos;      if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pDest = pos;      if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pMetros = pos;    if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pTiempo = pos;    if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pClase = pos;     if (!check(std::size_t(nAristas) + pad4(nAristas))) return false;
    const std::size_t pFlags = pos;     if (!check(std::size_t(nAristas) + pad4(nAristas))) return false;
    const std::size_t pNomIdx = pos;    if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pLocIdx = pos;    if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pCodIdx = pos;    if (!check(std::size_t(nAristas) * 4)) return false;
    const std::size_t pGeomIni = pos;   if (!check((std::size_t(nAristas) + 1) * 4)) return false;
    const std::size_t pGeomLat = pos;   if (!check(std::size_t(nGeom) * 4)) return false;
    const std::size_t pGeomLon = pos;   if (!check(std::size_t(nGeom) * 4)) return false;

    const bool has_csr = (flags_hdr & 4u) != 0 && nDirEdges == 2 * nAristas;
    std::size_t pHeadOut = 0, pEdgesOut = 0;
    if (has_csr) {
        pHeadOut = pos;   if (!check((std::size_t(nNodos) + 1) * 4)) return false;
        pEdgesOut = pos;  if (!check(std::size_t(nDirEdges) * sizeof(EdgeCSR))) return false;
    }

    const std::size_t pOffs = pos;      if (!check((std::size_t(nNombres) + 1) * 4)) return false;
    std::uint32_t bytesNombres = 0;
    if (!leer_pod(p, total, pOffs + std::size_t(nNombres) * 4, bytesNombres)) return false;
    const std::size_t pTexto = pos;
    if (!check(std::size_t(bytesNombres) + pad4(bytesNombres))) return false;

    const std::size_t pPoiNodo = pos;   if (!check(std::size_t(nPoi) * 4)) return false;
    const std::size_t pPoiTipo = pos;   if (!check(std::size_t(nPoi) + pad4(nPoi))) return false;
    const std::size_t pPoiNom = pos;    if (!check(std::size_t(nPoi) * 4)) return false;
    const std::size_t pPoiLat = pos;    if (!check(std::size_t(nPoi) * 4)) return false;
    const std::size_t pPoiLon = pos;    if (!check(std::size_t(nPoi) * 4)) return false;

    std::vector<std::string> nombres(nNombres);
    for (std::uint32_t i = 0; i < nNombres; ++i) {
        std::uint32_t a = 0, b = 0;
        leer_pod(p, total, pOffs + std::size_t(i) * 4, a);
        leer_pod(p, total, pOffs + std::size_t(i + 1) * 4, b);
        if (b < a || pTexto + b > total) return false;
        nombres[i].assign(p + pTexto + a, b - a);
    }

    BaseGraphData d;
    d.lat_e6.resize(nNodos);
    d.lon_e6.resize(nNodos);
    d.elev_m.resize(nNodos);
    if (nNodos > 0) {
        std::memcpy(d.lat_e6.data(), p + pLat, std::size_t(nNodos) * 4);
        std::memcpy(d.lon_e6.data(), p + pLon, std::size_t(nNodos) * 4);
        std::memcpy(d.elev_m.data(), p + pElev, std::size_t(nNodos) * 2);
    }

    d.edge_u.resize(nAristas);
    d.edge_v.resize(nAristas);
    d.edge_m.resize(nAristas);
    d.edge_t.resize(nAristas);
    d.edge_clase.resize(nAristas);
    d.edge_via.resize(nAristas);
    d.edge_name.resize(nAristas);
    d.geom_head.resize(std::size_t(nAristas) + 1);
    d.geom_lat.resize(nGeom);
    d.geom_lon.resize(nGeom);

    if (nAristas > 0) {
        std::memcpy(d.edge_u.data(), p + pOrig, std::size_t(nAristas) * 4);
        std::memcpy(d.edge_v.data(), p + pDest, std::size_t(nAristas) * 4);
        std::memcpy(d.edge_m.data(), p + pMetros, std::size_t(nAristas) * 4);
        std::memcpy(d.edge_t.data(), p + pTiempo, std::size_t(nAristas) * 4);
        std::memcpy(d.edge_clase.data(), p + pClase, nAristas);
        std::memcpy(d.edge_via.data(), p + pFlags, nAristas);
        std::memcpy(d.geom_head.data(), p + pGeomIni, (std::size_t(nAristas) + 1) * 4);
    } else {
        d.geom_head[0] = 0;
    }
    if (nGeom > 0) {
        std::memcpy(d.geom_lat.data(), p + pGeomLat, std::size_t(nGeom) * 4);
        std::memcpy(d.geom_lon.data(), p + pGeomLon, std::size_t(nGeom) * 4);
    }

    StringPool tmp_pool;
    tmp_pool.intern("Vía Local Puno");
    std::unordered_map<std::uint64_t, NameId> pair_to_id;
    std::vector<NameId> prebuilt_name_remap;
    if (has_csr) {
        // Si trae CSR preconstruido, los name_id del EdgeCSR apuntan a indices directos de `nombres`
        // o si ya vienen desambiguados en pool, los mantenemos alineados 1:1.
        tmp_pool.clear();
        for (const auto& s : nombres) tmp_pool.intern(s.empty() ? std::string_view("Vía Local Puno") : std::string_view(s));
        for (std::uint32_t e = 0; e < nAristas; ++e) {
            std::uint32_t ni = 0;
            leer_pod(p, total, pNomIdx + std::size_t(e) * 4, ni);
            d.edge_name[e] = ni < nombres.size() ? ni : 0;
        }
        d.has_csr = true;
        d.head_out.resize(std::size_t(nNodos) + 1);
        d.edges_out.resize(nDirEdges);
        std::memcpy(d.head_out.data(), p + pHeadOut, (std::size_t(nNodos) + 1) * 4);
        if (nDirEdges > 0) {
            std::memcpy(d.edges_out.data(), p + pEdgesOut, std::size_t(nDirEdges) * sizeof(EdgeCSR));
        }
    } else {
        for (std::uint32_t e = 0; e < nAristas; ++e) {
            std::uint32_t ni = 0, li = 0;
            leer_pod(p, total, pNomIdx + std::size_t(e) * 4, ni);
            leer_pod(p, total, pLocIdx + std::size_t(e) * 4, li);
            const std::uint64_t k = (static_cast<std::uint64_t>(ni) << 32) | li;
            auto it = pair_to_id.find(k);
            if (it == pair_to_id.end()) {
                std::string clave = "Vía Local Puno";
                if (ni > 0 && ni < nNombres && !nombres[ni].empty()) {
                    clave = nombres[ni];
                    if (li > 0 && li < nNombres && !nombres[li].empty() && nombres[li] != "Puno") {
                        clave += " (" + nombres[li] + ")";
                    }
                }
                it = pair_to_id.emplace(k, tmp_pool.intern(clave)).first;
            }
            d.edge_name[e] = it->second;
        }
    }

    d.pool_names.resize(tmp_pool.size());
    for (std::size_t i = 0; i < tmp_pool.size(); ++i) {
        d.pool_names[i] = std::string(tmp_pool.get(static_cast<NameId>(i)));
    }

    if (nCodCat > 0 && nAristas > 0) {
        d.edge_cod_cat.resize(nAristas);
        for (std::uint32_t e = 0; e < nAristas; ++e) {
            std::uint32_t ci = 0;
            leer_pod(p, total, pCodIdx + std::size_t(e) * 4, ci);
            if (ci > 0 && ci < nNombres && !nombres[ci].empty()) {
                d.edge_cod_cat[e] = nombres[ci];
            }
        }
    }

    d.pois.reserve(nPoi);
    for (std::uint32_t i = 0; i < nPoi; ++i) {
        PoiBase poi;
        std::uint32_t pn = 0, pni = 0;
        std::int32_t pla = 0, plo = 0;
        leer_pod(p, total, pPoiNodo + std::size_t(i) * 4, pn);
        poi.tipo = static_cast<std::uint8_t>(p[pPoiTipo + i]);
        leer_pod(p, total, pPoiNom + std::size_t(i) * 4, pni);
        leer_pod(p, total, pPoiLat + std::size_t(i) * 4, pla);
        leer_pod(p, total, pPoiLon + std::size_t(i) * 4, plo);
        poi.node = pn;
        poi.nombre = (pni < nNombres && !nombres[pni].empty()) ? nombres[pni] : std::string("POI");
        poi.lat = pla / 1e6;
        poi.lon = plo / 1e6;
        d.pois.push_back(std::move(poi));
    }

    return grafo.cargarBase(std::move(d));
}

}  // namespace

bool cargarBinarioPRV(const std::string& ruta, GrafoVialCSR& grafo) {
    std::vector<char> datos;
    if (!leer_archivo_completo(ruta, datos) || datos.size() < 56) return false;
    if (std::memcmp(datos.data(), "PRV2", 4) == 0) return parsear_prv2(datos, grafo);
    if (std::memcmp(datos.data(), "PRV1", 4) == 0) return parsear_prv1(datos, grafo);
    return false;
}

}  // namespace routing_core
