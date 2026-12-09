#include "routing_core/cadastre_pipeline.hpp"

#include "simdjson.h"

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <map>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace routing_core {

namespace {

struct Pt {
    double lat = 0.0;
    double lon = 0.0;
    bool has_elev = false;
    double elev = 3827.0;
};

struct RawPoint {
    std::int32_t id = -1;
    std::string nombre;
    Pt pos;
    bool has_explicit_id = false;
};

struct RawLine {
    std::int32_t orig_ext = -1;
    std::int32_t dest_ext = -1;
    std::string jiron;
    std::string cod_cat;
    double metros_hint = 0.0;
    std::uint8_t via_flags = 0; // bit0 oneway, bit1 pedestrian
    bool reverse_oneway = false;
    bool bridge_or_tunnel = false;
    int layer_level = 0;
    std::vector<Pt> pts;
};

bool leer_texto_archivo(const std::string& ruta, std::string& out) {
    std::ifstream in;
    try {
        std::u8string u8(reinterpret_cast<const char8_t*>(ruta.data()), ruta.size());
        in.open(std::filesystem::path(u8), std::ios::binary);
    } catch (...) {
    }
    if (!in) in.open(ruta, std::ios::binary);
    if (!in) return false;
    in.seekg(0, std::ios::end);
    const auto sz = in.tellg();
    if (sz <= 0) return false;
    out.resize(static_cast<std::size_t>(sz));
    in.seekg(0);
    return static_cast<bool>(in.read(out.data(), sz));
}

bool parsear_pt(simdjson::ondemand::array arr, Pt& out) {
    double v[3] = {0.0, 0.0, 0.0};
    int k = 0;
    for (auto elem : arr) {
        double d = 0.0;
        if (elem.get_double().get(d) != simdjson::SUCCESS) return false;
        if (k < 3) v[k] = d;
        ++k;
    }
    if (k < 2) return false;
    out.lon = v[0];
    out.lat = v[1];
    if (k >= 3) {
        out.has_elev = true;
        out.elev = v[2];
    }
    return true;
}

void convertir_si_utm(Pt& p, bool forzar_utm, bool& detecto_utm) {
    if (forzar_utm || looks_like_utm19s(p.lon, p.lat)) {
        detecto_utm = true;
        double lat = 0.0, lon = 0.0;
        utm19s_to_wgs84(p.lon, p.lat, lat, lon);
        p.lat = lat;
        p.lon = lon;
    } else if (std::abs(p.lon) < 45.0 && std::abs(p.lat) > 45.0 && std::abs(p.lat) <= 180.0) {
        // Corrige orden invertido [lat, lon] en WGS84
        std::swap(p.lon, p.lat);
    }
}

std::string sv_to_str(std::string_view sv) { return std::string(sv.data(), sv.size()); }

bool leer_int_flexible(simdjson::ondemand::value val, std::int32_t& out) {
    std::int64_t iv = 0;
    if (val.get_int64().get(iv) == simdjson::SUCCESS) {
        out = static_cast<std::int32_t>(iv);
        return true;
    }
    std::string_view sv;
    if (val.get_string().get(sv) == simdjson::SUCCESS) {
        try {
            out = static_cast<std::int32_t>(std::stol(std::string(sv)));
            return true;
        } catch (...) {
        }
    }
    return false;
}

bool leer_bool_o_str_si(simdjson::ondemand::value val, std::string& str_out, bool& bool_out) {
    bool b = false;
    if (val.get_bool().get(b) == simdjson::SUCCESS) {
        bool_out = b;
        str_out = b ? "yes" : "no";
        return true;
    }
    std::int64_t iv = 0;
    if (val.get_int64().get(iv) == simdjson::SUCCESS) {
        bool_out = (iv != 0);
        str_out = std::to_string(iv);
        return true;
    }
    std::string_view sv;
    if (val.get_string().get(sv) == simdjson::SUCCESS) {
        str_out = sv_to_str(sv);
        bool_out = (str_out == "yes" || str_out == "1" || str_out == "true" || str_out == "si");
        return true;
    }
    return false;
}

struct DSU {
    std::vector<std::uint32_t> p;
    explicit DSU(std::size_t n) : p(n) {
        for (std::size_t i = 0; i < n; ++i) p[i] = static_cast<std::uint32_t>(i);
    }
    std::uint32_t find(std::uint32_t x) {
        while (p[x] != x) {
            p[x] = p[p[x]];
            x = p[x];
        }
        return x;
    }
    void unite(std::uint32_t a, std::uint32_t b) {
        a = find(a);
        b = find(b);
        if (a != b) p[b] = a;
    }
};

// Interseccion de dos segmentos AB y CD en plano local. Devuelve true si se cruzan estrictamente en interior.
bool interseccion_segmentos(double ax, double ay, double bx, double by,
                            double cx, double cy, double dx, double dy,
                            double& t_ab, double& t_cd) {
    const double r_x = bx - ax, r_y = by - ay;
    const double s_x = dx - cx, s_y = dy - cy;
    const double denom = r_x * s_y - r_y * s_x;
    if (std::abs(denom) < 1e-9) return false;
    const double qpx = cx - ax, qpy = cy - ay;
    t_ab = (qpx * s_y - qpy * s_x) / denom;
    t_cd = (qpx * r_y - qpy * r_x) / denom;
    return (t_ab > 1e-5 && t_ab < 1.0 - 1e-5 && t_cd >= -1e-5 && t_cd <= 1.0 + 1e-5) ||
           (t_cd > 1e-5 && t_cd < 1.0 - 1e-5 && t_ab >= -1e-5 && t_ab <= 1.0 + 1e-5);
}

}  // namespace

CadastreReport CadastrePipeline::procesar(
    GrafoVialCSR& grafo,
    FlatRTree& rtree,
    const std::string& ruta_o_json,
    const CadastreOptions& opts,
    std::unordered_map<int, std::pair<double, double>>* out_coords) {
    CadastreReport report;
    std::string raw;
    if (opts.is_inline_json) {
        raw = ruta_o_json;
    } else if (!leer_texto_archivo(ruta_o_json, raw)) {
        report.error_message = "No se pudo abrir el archivo GeoJSON: " + ruta_o_json;
        return report;
    }
    if (raw.empty()) {
        report.error_message = "Archivo GeoJSON vacio.";
        return report;
    }

    simdjson::padded_string padded(raw);
    simdjson::ondemand::parser parser;
    simdjson::ondemand::document doc;
    if (parser.iterate(padded).get(doc) != simdjson::SUCCESS) {
        report.error_message = "JSON invalido segun simdjson.";
        return report;
    }

    bool header_utm19s = false;
    simdjson::ondemand::object root;
    if (doc.get_object().get(root) != simdjson::SUCCESS) {
        report.error_message = "El documento GeoJSON no es un objeto raiz.";
        return report;
    }

    // Revisar crs opcional antes de features
    std::vector<RawPoint> raw_points;
    std::vector<RawLine> raw_lines;
    bool has_explicit_topology = false;

    for (auto field : root) {
        std::string_view key;
        if (field.unescaped_key().get(key) != simdjson::SUCCESS) continue;
        if (key == "crs") {
            std::string_view crs_raw = simdjson::to_json_string(field.value());
            if (crs_raw.find("32719") != std::string_view::npos) header_utm19s = true;
        } else if (key == "features") {
            simdjson::ondemand::array features;
            if (field.value().get_array().get(features) != simdjson::SUCCESS) continue;
            for (auto feat_val : features) {
                simdjson::ondemand::object feat;
                if (feat_val.get_object().get(feat) != simdjson::SUCCESS) continue;

                RawPoint rpt;
                RawLine rln;
                std::string geom_type;
                std::vector<std::vector<Pt>> multi_pts;
                bool has_props_id = false;
                bool has_orig = false, has_dest = false;

                for (auto ff : feat) {
                    std::string_view fk;
                    if (ff.unescaped_key().get(fk) != simdjson::SUCCESS) continue;
                    if (fk == "properties") {
                        simdjson::ondemand::object props;
                        if (ff.value().get_object().get(props) != simdjson::SUCCESS) continue;
                        for (auto pf : props) {
                            std::string_view pk;
                            if (pf.unescaped_key().get(pk) != simdjson::SUCCESS) continue;
                            if (pk == "id") {
                                if (leer_int_flexible(pf.value(), rpt.id)) has_props_id = true;
                            } else if (pk == "nombre" || pk == "name") {
                                std::string_view sv;
                                if (pf.value().get_string().get(sv) == simdjson::SUCCESS) {
                                    rpt.nombre = sv_to_str(sv);
                                    if (rln.jiron.empty()) rln.jiron = rpt.nombre;
                                }
                            } else if (pk == "jiron" || pk == "nombre_jiron" || pk == "NOM_VIA") {
                                std::string_view sv;
                                if (pf.value().get_string().get(sv) == simdjson::SUCCESS) rln.jiron = sv_to_str(sv);
                            } else if (pk == "COD_CAT" || pk == "codigo_catastral") {
                                std::string_view sv;
                                if (pf.value().get_string().get(sv) == simdjson::SUCCESS) rln.cod_cat = sv_to_str(sv);
                            } else if (pk == "origen" || pk == "source") {
                                if (leer_int_flexible(pf.value(), rln.orig_ext)) has_orig = true;
                            } else if (pk == "destino" || pk == "target") {
                                if (leer_int_flexible(pf.value(), rln.dest_ext)) has_dest = true;
                            } else if (pk == "metros" || pk == "length") {
                                double m = 0.0;
                                if (pf.value().get_double().get(m) == simdjson::SUCCESS) rln.metros_hint = m;
                            } else if (pk == "oneway" || pk == "SENTIDO") {
                                std::string s;
                                bool b = false;
                                if (leer_bool_o_str_si(pf.value(), s, b)) {
                                    if (s == "-1") {
                                        rln.via_flags |= VIA_SENTIDO_UNICO;
                                        rln.reverse_oneway = true;
                                    } else if (b) {
                                        rln.via_flags |= VIA_SENTIDO_UNICO;
                                    }
                                }
                            } else if (pk == "junction") {
                                std::string_view sv;
                                if (pf.value().get_string().get(sv) == simdjson::SUCCESS) {
                                    if (sv == "roundabout" || sv == "circular") {
                                        rln.via_flags |= VIA_SENTIDO_UNICO;
                                    }
                                }
                            } else if (pk == "highway" || pk == "CLASE") {
                                std::string_view sv;
                                if (pf.value().get_string().get(sv) == simdjson::SUCCESS) {
                                    if (sv == "pedestrian" || sv == "footway") rln.via_flags |= VIA_PEATONAL;
                                }
                            } else if (pk == "bridge" || pk == "tunnel") {
                                std::string s;
                                bool b = false;
                                if (leer_bool_o_str_si(pf.value(), s, b) && b) rln.bridge_or_tunnel = true;
                            } else if (pk == "layer") {
                                std::int32_t lv = 0;
                                if (leer_int_flexible(pf.value(), lv)) rln.layer_level = lv;
                            }
                        }
                    } else if (fk == "geometry") {
                        simdjson::ondemand::object geom;
                        if (ff.value().get_object().get(geom) != simdjson::SUCCESS) continue;
                        for (auto gf : geom) {
                            std::string_view gk;
                            if (gf.unescaped_key().get(gk) != simdjson::SUCCESS) continue;
                            if (gk == "type") {
                                std::string_view sv;
                                if (gf.value().get_string().get(sv) == simdjson::SUCCESS) geom_type = sv_to_str(sv);
                            } else if (gk == "coordinates") {
                                if (geom_type == "Point") {
                                    simdjson::ondemand::array arr;
                                    if (gf.value().get_array().get(arr) == simdjson::SUCCESS) {
                                        parsear_pt(arr, rpt.pos);
                                    }
                                } else if (geom_type == "LineString") {
                                    simdjson::ondemand::array arr;
                                    if (gf.value().get_array().get(arr) == simdjson::SUCCESS) {
                                        for (auto pv : arr) {
                                            simdjson::ondemand::array pa;
                                            Pt pt;
                                            if (pv.get_array().get(pa) == simdjson::SUCCESS && parsear_pt(pa, pt)) {
                                                rln.pts.push_back(pt);
                                            }
                                        }
                                    }
                                } else if (geom_type == "MultiLineString") {
                                    simdjson::ondemand::array arr;
                                    if (gf.value().get_array().get(arr) == simdjson::SUCCESS) {
                                        for (auto lv : arr) {
                                            simdjson::ondemand::array la;
                                            if (lv.get_array().get(la) != simdjson::SUCCESS) continue;
                                            std::vector<Pt> line_pts;
                                            for (auto pv : la) {
                                                simdjson::ondemand::array pa;
                                                Pt pt;
                                                if (pv.get_array().get(pa) == simdjson::SUCCESS && parsear_pt(pa, pt)) {
                                                    line_pts.push_back(pt);
                                                }
                                            }
                                            if (line_pts.size() >= 2) multi_pts.push_back(std::move(line_pts));
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if (geom_type == "Point") {
                    rpt.has_explicit_id = has_props_id;
                    if (!has_props_id) rpt.id = -1;
                    raw_points.push_back(std::move(rpt));
                } else if (geom_type == "LineString" && (rln.pts.size() >= 2 || (has_orig && has_dest))) {
                    if (has_orig && has_dest) has_explicit_topology = true;
                    if (rln.reverse_oneway) std::reverse(rln.pts.begin(), rln.pts.end());
                    if (rln.jiron.empty()) rln.jiron = "Via_Local";
                    raw_lines.push_back(std::move(rln));
                } else if (geom_type == "MultiLineString") {
                    for (auto& part : multi_pts) {
                        RawLine seg = rln;
                        seg.orig_ext = -1;
                        seg.dest_ext = -1;
                        seg.pts = std::move(part);
                        if (seg.reverse_oneway) std::reverse(seg.pts.begin(), seg.pts.end());
                        if (seg.jiron.empty()) seg.jiron = "Via_Local";
                        raw_lines.push_back(std::move(seg));
                    }
                }
            }
        }
    }

    if (raw_points.empty() && raw_lines.empty()) {
        report.error_message = "El GeoJSON no contiene geometrias Point/LineString validas.";
        return report;
    }

    // Reproyeccion UTM 19S -> WGS84
    bool detecto_utm = header_utm19s;
    for (auto& pt : raw_points) convertir_si_utm(pt.pos, header_utm19s, detecto_utm);
    for (auto& ln : raw_lines) {
        for (auto& pt : ln.pts) convertir_si_utm(pt, header_utm19s, detecto_utm);
    }
    report.was_utm19s = detecto_utm;
    report.detected_crs = detecto_utm ? "EPSG:32719 (UTM 19S -> WGS84)" : "EPSG:4326 (WGS84)";

    // Asegurar indice espacial actualizado antes de enganchar a la red base
    rtree.ensureUpToDate(grafo);

    auto e6 = [](double v) { return static_cast<std::int32_t>(std::lround(v * 1e6)); };
    auto encode_geom = [&](const std::vector<Pt>& pts, std::vector<std::int32_t>& glat, std::vector<std::int32_t>& glon) {
        glat.reserve(pts.size());
        glon.reserve(pts.size());
        for (const auto& p : pts) {
            glat.push_back(e6(p.lat));
            glon.push_back(e6(p.lon));
        }
    };

    // Helper para enganchar un punto a la red existente (nodo cercano o split de arista) cuando hace falta.
    auto snap_punto_a_red = [&](const Pt& pt, double max_m, NodeId& out_node, bool& snapped) -> bool {
        snapped = false;
        const SnapResult sr = rtree.mapMatch(grafo, pt.lat, pt.lon, -1.0, max_m, 0);
        if (!sr.found) return false;
        if (sr.fraction_t <= 0.05) {
            const EdgeInfo info = grafo.edgeInfo(sr.edge_id);
            out_node = info.u;
            snapped = true;
            return true;
        }
        if (sr.fraction_t >= 0.95) {
            const EdgeInfo info = grafo.edgeInfo(sr.edge_id);
            out_node = info.v;
            snapped = true;
            return true;
        }
        if (opts.commit) {
            const SplitResult sp = grafo.dividirArista(sr.edge_id, sr.fraction_t, 0, opts.layer_id);
            if (sp.node != INVALID_NODE) {
                out_node = sp.node;
                snapped = true;
                return true;
            }
        } else {
            snapped = true;
            return true;
        }
        return false;
    };

    // =========================================================================
    // RAMA A: GeoJSON con topologia explicita (Point + origen/destino, ej. fixtures/tests/red_vial_puno)
    // =========================================================================
    if (has_explicit_topology) {
        std::unordered_map<std::int32_t, std::int32_t> ext_remap; // id en archivo -> id en grafo
        std::unordered_map<std::int32_t, Pt> file_pt_coords;

        int auto_id = 1000;
        for (const auto& rp : raw_points) {
            std::int32_t fid = rp.id >= 0 ? rp.id : auto_id++;
            file_pt_coords[fid] = rp.pos;
            if (out_coords) (*out_coords)[fid] = {rp.pos.lat, rp.pos.lon};

            const NodeId existente = grafo.nodoDeExterno(fid);
            bool colisiona_en_base = false;
            if (existente != INVALID_NODE && grafo.baseNodeCount() > 0 && existente < grafo.baseNodeCount()) {
                double bla = 0, blo = 0;
                if (grafo.coordNodo(existente, bla, blo) && haversine_m(bla, blo, rp.pos.lat, rp.pos.lon) > 50.0) {
                    colisiona_en_base = true;
                }
            }
            const std::int32_t target_ext = colisiona_en_base ? grafo.asignarIdExterno() : fid;
            ext_remap[fid] = target_ext;
            const std::string nom = rp.nombre.empty() ? ("Esquina " + std::to_string(target_ext)) : rp.nombre;
            if (opts.commit) {
                grafo.agregarNodo(target_ext, true, rp.pos.lat, rp.pos.lon,
                                  static_cast<std::int16_t>(std::lround(rp.pos.elev)), nom, opts.layer_id);
            }
            ++report.nodes_added;
        }

        auto resolver_extremo = [&](std::int32_t file_id, const Pt& pt_geom, bool tiene_pt) -> std::int32_t {
            auto it = ext_remap.find(file_id);
            if (it != ext_remap.end()) return it->second;

            // El ID no vino como Point en este archivo: verificar si existe en la red base cerca de pt_geom.
            const NodeId en_grafo = grafo.nodoDeExterno(file_id);
            if (en_grafo != INVALID_NODE) {
                if (!tiene_pt || !grafo.tieneCoord(en_grafo)) return file_id;
                double gla = 0, glo = 0;
                if (grafo.coordNodo(en_grafo, gla, glo) && haversine_m(gla, glo, pt_geom.lat, pt_geom.lon) <= 50.0) {
                    return file_id;
                }
            }

            // ID ausente o colisionando con PRV (bug clasico de catastro_puno 15/16/17): enganche espacial
            if (tiene_pt) {
                NodeId snapped_node = INVALID_NODE;
                bool snapped = false;
                if (snap_punto_a_red(pt_geom, opts.snap_dangle_m, snapped_node, snapped)) {
                    ++report.dangles_snapped;
                    return opts.commit ? grafo.externoDeNodo(snapped_node) : -99;
                }
                const std::int32_t new_ext = (en_grafo == INVALID_NODE && file_id > 0) ? file_id : grafo.asignarIdExterno();
                if (opts.commit) {
                    grafo.agregarNodo(new_ext, true, pt_geom.lat, pt_geom.lon, 3827,
                                      "Esquina " + std::to_string(new_ext), opts.layer_id);
                }
                ++report.nodes_added;
                return new_ext;
            }
            return file_id;
        };

        for (const auto& ln : raw_lines) {
            const bool tiene_p0 = !ln.pts.empty();
            const bool tiene_p1 = ln.pts.size() >= 2;
            const std::int32_t u_ext = resolver_extremo(ln.orig_ext, tiene_p0 ? ln.pts.front() : Pt{}, tiene_p0);
            const std::int32_t v_ext = resolver_extremo(ln.dest_ext, tiene_p1 ? ln.pts.back() : Pt{}, tiene_p1);

            double metros = ln.metros_hint;
            if (metros <= 0.0 && ln.pts.size() >= 2) {
                for (std::size_t i = 0; i + 1 < ln.pts.size(); ++i) {
                    metros += haversine_m(ln.pts[i].lat, ln.pts[i].lon, ln.pts[i + 1].lat, ln.pts[i + 1].lon);
                }
            } else if (metros <= 0.0) {
                const auto itA = file_pt_coords.find(ln.orig_ext);
                const auto itB = file_pt_coords.find(ln.dest_ext);
                if (itA != file_pt_coords.end() && itB != file_pt_coords.end()) {
                    metros = haversine_m(itA->second.lat, itA->second.lon, itB->second.lat, itB->second.lon);
                }
            }
            if (metros <= 0.0) continue;

            report.total_meters += metros;
            ++report.edges_added;

            if (opts.commit) {
                const NodeId u = grafo.nodoDeExterno(u_ext);
                const NodeId v = grafo.nodoDeExterno(v_ext);
                if (u != INVALID_NODE && v != INVALID_NODE && u != v) {
                    const NameId nid = grafo.pool().intern(ln.jiron);
                    const std::uint8_t clase = (ln.via_flags & VIA_PEATONAL) ? 8 : 6;
                    const float t_s = static_cast<float>(metros / velocidad_clase_ms(clase));
                    std::uint16_t fuv = static_cast<std::uint16_t>((clase << EDGE_CLASE_SHIFT) |
                                                              (opts.mark_as_catastro ? EDGE_FLAG_CATASTRO : 0));
                    if (ln.via_flags & VIA_PEATONAL) fuv |= EDGE_FLAG_SOLO_PEATONAL;
                    std::uint16_t fvu = fuv | ((ln.via_flags & VIA_SENTIDO_UNICO) ? EDGE_FLAG_CONTRAMANO : 0);
                    std::vector<std::int32_t> glat, glon;
                    encode_geom(ln.pts, glat, glon);
                    grafo.agregarArista(u, v, static_cast<float>(metros), t_s, nid, fuv, fvu, opts.layer_id,
                                        std::move(glat), std::move(glon));
                }
            }
        }

        report.ok = true;
        return report;
    }

    // =========================================================================
    // RAMA B: Catastro GIS Crudo (snapping <=2m + planar noding + dangles <=12m)
    // =========================================================================
    // 1. Planar noding sobre polilineas crudas usando proyeccion local en double
    Pt ref = raw_lines.front().pts.front();
    const ProyectorLocal pr(ref.lat, ref.lon);

    struct SegRef {
        std::size_t line_idx;
        std::size_t seg_idx;
        double ax, ay, bx, by;
        double minx, miny, maxx, maxy;
    };
    std::vector<SegRef> segs;
    for (std::size_t li = 0; li < raw_lines.size(); ++li) {
        const auto& pts = raw_lines[li].pts;
        for (std::size_t si = 0; si + 1 < pts.size(); ++si) {
            SegRef s;
            s.line_idx = li;
            s.seg_idx = si;
            pr.a_xy(pts[si].lat, pts[si].lon, s.ax, s.ay);
            pr.a_xy(pts[si + 1].lat, pts[si + 1].lon, s.bx, s.by);
            s.minx = std::min(s.ax, s.bx);
            s.maxx = std::max(s.ax, s.bx);
            s.miny = std::min(s.ay, s.by);
            s.maxy = std::max(s.ay, s.by);
            segs.push_back(s);
        }
    }

    // Parametros t de corte por cada segmento
    std::vector<std::vector<double>> cuts(segs.size());
    std::sort(segs.begin(), segs.end(), [](const SegRef& a, const SegRef& b) { return a.minx < b.minx; });
    std::map<std::pair<std::size_t, std::size_t>, std::vector<double>> cuts_map;

    for (std::size_t i = 0; i < segs.size(); ++i) {
        for (std::size_t j = i + 1; j < segs.size(); ++j) {
            if (segs[j].minx > segs[i].maxx + 0.01) break; // sweep and prune en X
            if (segs[j].maxy < segs[i].miny - 0.01 || segs[j].miny > segs[i].maxy + 0.01) continue;
            if (segs[i].line_idx == segs[j].line_idx) continue;

            const auto& L1 = raw_lines[segs[i].line_idx];
            const auto& L2 = raw_lines[segs[j].line_idx];
            if (L1.bridge_or_tunnel != L2.bridge_or_tunnel || L1.layer_level != L2.layer_level) continue;

            double t1 = 0.0, t2 = 0.0;
            if (interseccion_segmentos(segs[i].ax, segs[i].ay, segs[i].bx, segs[i].by,
                                       segs[j].ax, segs[j].ay, segs[j].bx, segs[j].by, t1, t2)) {
                if (t1 > 1e-4 && t1 < 1.0 - 1e-4) {
                    cuts_map[{segs[i].line_idx, segs[i].seg_idx}].push_back(t1);
                }
                if (t2 > 1e-4 && t2 < 1.0 - 1e-4) {
                    cuts_map[{segs[j].line_idx, segs[j].seg_idx}].push_back(t2);
                }
                ++report.intersections_created;
            }
        }
    }

    // Reconstruir sub-lineas partidas en los cruces
    struct SubLine {
        std::size_t src_line;
        std::vector<Pt> pts;
        bool start_is_intersection = false;
        bool end_is_intersection = false;
    };
    std::vector<SubLine> sublines;
    for (std::size_t li = 0; li < raw_lines.size(); ++li) {
        const auto& pts = raw_lines[li].pts;
        SubLine cur;
        cur.src_line = li;
        cur.pts.push_back(pts.front());

        for (std::size_t si = 0; si + 1 < pts.size(); ++si) {
            auto it = cuts_map.find({li, si});
            if (it != cuts_map.end() && !it->second.empty()) {
                auto& ts = it->second;
                std::sort(ts.begin(), ts.end());
                ts.erase(std::unique(ts.begin(), ts.end(), [](double a, double b) { return std::abs(a - b) < 1e-4; }),
                         ts.end());
                for (double t : ts) {
                    Pt mid;
                    mid.lat = pts[si].lat + (pts[si + 1].lat - pts[si].lat) * t;
                    mid.lon = pts[si].lon + (pts[si + 1].lon - pts[si].lon) * t;
                    mid.elev = pts[si].elev + (pts[si + 1].elev - pts[si].elev) * t;
                    cur.pts.push_back(mid);
                    cur.end_is_intersection = true;
                    sublines.push_back(std::move(cur));

                    cur = SubLine{};
                    cur.src_line = li;
                    cur.start_is_intersection = true;
                    cur.pts.push_back(mid);
                }
            }
            cur.pts.push_back(pts[si + 1]);
        }
        if (cur.pts.size() >= 2) sublines.push_back(std::move(cur));
    }

    // 2. Snapping conservador de vertices extremos (<= opts.snap_vertex_m) con grilla espacial + DSU
    struct Endpoint {
        Pt pos;
        std::size_t sub_idx;
        bool is_end;
    };
    std::vector<Endpoint> endpoints;
    endpoints.reserve(sublines.size() * 2);
    for (std::size_t i = 0; i < sublines.size(); ++i) {
        endpoints.push_back({sublines[i].pts.front(), i, false});
        endpoints.push_back({sublines[i].pts.back(), i, true});
    }

    const double cell_m = std::max(0.5, opts.snap_vertex_m);
    std::unordered_map<std::int64_t, std::vector<std::uint32_t>> grid;
    auto cell_key = [&](double x, double y) -> std::int64_t {
        const auto cx = static_cast<std::int64_t>(std::floor(x / cell_m));
        const auto cy = static_cast<std::int64_t>(std::floor(y / cell_m));
        return (cx << 32) ^ (cy & 0xFFFFFFFFLL);
    };

    std::vector<std::pair<double, double>> ep_xy(endpoints.size());
    for (std::uint32_t i = 0; i < endpoints.size(); ++i) {
        double x = 0, y = 0;
        pr.a_xy(endpoints[i].pos.lat, endpoints[i].pos.lon, x, y);
        ep_xy[i] = {x, y};
        grid[cell_key(x, y)].push_back(i);
    }

    DSU dsu(endpoints.size());
    for (std::uint32_t i = 0; i < endpoints.size(); ++i) {
        const auto [xi, yi] = ep_xy[i];
        const auto cx = static_cast<std::int64_t>(std::floor(xi / cell_m));
        const auto cy = static_cast<std::int64_t>(std::floor(yi / cell_m));
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                auto it = grid.find(((cx + dx) << 32) ^ ((cy + dy) & 0xFFFFFFFFLL));
                if (it == grid.end()) continue;
                for (std::uint32_t j : it->second) {
                    if (j <= i) continue;
                    if (std::hypot(xi - ep_xy[j].first, yi - ep_xy[j].second) <= opts.snap_vertex_m) {
                        dsu.unite(i, j);
                    }
                }
            }
        }
    }

    // Conteo de grado por cluster para detectar dangles (grado == 1) y engancharlos a red base
    std::unordered_map<std::uint32_t, std::vector<std::uint32_t>> clusters;
    for (std::uint32_t i = 0; i < endpoints.size(); ++i) clusters[dsu.find(i)].push_back(i);

    std::unordered_map<std::uint32_t, Pt> cluster_pos;
    std::unordered_map<std::uint32_t, NodeId> cluster_node;
    std::unordered_map<std::uint32_t, std::int32_t> cluster_ext;

    for (const auto& [cid, members] : clusters) {
        double slat = 0, slon = 0, selev = 0;
        for (std::uint32_t m : members) {
            slat += endpoints[m].pos.lat;
            slon += endpoints[m].pos.lon;
            selev += endpoints[m].pos.elev;
        }
        Pt avg{slat / members.size(), slon / members.size(), true, selev / members.size()};
        cluster_pos[cid] = avg;

        NodeId base_node = INVALID_NODE;
        bool snapped = false;
        // Enganchar tanto dangles (grado 1) como nodos muy cercanos (<= 3 m) a la red base
        const double rad = (members.size() == 1) ? opts.snap_dangle_m : std::min(opts.snap_vertex_m * 1.5, 3.0);
        if (grafo.numNodes() > 0 && snap_punto_a_red(avg, rad, base_node, snapped)) {
            if (members.size() == 1) ++report.dangles_snapped;
            if (opts.commit && base_node != INVALID_NODE) {
                cluster_node[cid] = base_node;
                cluster_ext[cid] = grafo.externoDeNodo(base_node);
                double bla = 0, blo = 0;
                if (grafo.coordNodo(base_node, bla, blo)) cluster_pos[cid] = Pt{bla, blo, true, avg.elev};
            } else {
                cluster_node[cid] = 0; // marcado como conectado en dry-run
            }
        } else {
            const std::int32_t ext = opts.commit ? grafo.asignarIdExterno() : static_cast<std::int32_t>(1000000 + cid);
            cluster_ext[cid] = ext;
            if (opts.commit) {
                const NodeId nid = grafo.agregarNodo(ext, true, avg.lat, avg.lon,
                                                     static_cast<std::int16_t>(std::lround(avg.elev)), {}, opts.layer_id);
                cluster_node[cid] = nid;
            }
            ++report.nodes_added;
        }
    }

    // Contar componentes conectadas entre clusters (que no tocan la red base)
    DSU comp_dsu(clusters.size());
    std::unordered_map<std::uint32_t, std::uint32_t> cid_to_idx;
    std::uint32_t ci = 0;
    for (const auto& [cid, _] : clusters) cid_to_idx[cid] = ci++;
    for (std::size_t i = 0; i < sublines.size(); ++i) {
        const std::uint32_t ca = dsu.find(static_cast<std::uint32_t>(2 * i));
        const std::uint32_t cb = dsu.find(static_cast<std::uint32_t>(2 * i + 1));
        comp_dsu.unite(cid_to_idx[ca], cid_to_idx[cb]);
    }
    std::unordered_set<std::uint32_t> comps_sin_conexion;
    std::unordered_set<std::uint32_t> comps_con_base;
    for (const auto& [cid, _] : clusters) {
        const std::uint32_t root_c = comp_dsu.find(cid_to_idx[cid]);
        if (cluster_node.count(cid)) comps_con_base.insert(root_c);
        else comps_sin_conexion.insert(root_c);
    }
    for (std::uint32_t rc : comps_con_base) comps_sin_conexion.erase(rc);
    report.isolated_components = static_cast<std::uint32_t>(comps_sin_conexion.size());

    // Insertar aristas limpias
    for (std::size_t i = 0; i < sublines.size(); ++i) {
        auto& sl = sublines[i];
        const std::uint32_t ca = dsu.find(static_cast<std::uint32_t>(2 * i));
        const std::uint32_t cb = dsu.find(static_cast<std::uint32_t>(2 * i + 1));
        if (ca == cb) continue;

        sl.pts.front() = cluster_pos[ca];
        sl.pts.back() = cluster_pos[cb];
        double metros = 0.0;
        for (std::size_t k = 0; k + 1 < sl.pts.size(); ++k) {
            metros += haversine_m(sl.pts[k].lat, sl.pts[k].lon, sl.pts[k + 1].lat, sl.pts[k + 1].lon);
        }
        if (metros < 0.5) continue;

        report.total_meters += metros;
        ++report.edges_added;

        if (opts.commit) {
            const RawLine& src = raw_lines[sl.src_line];
            const NodeId u = cluster_node[ca];
            const NodeId v = cluster_node[cb];
            const NameId nid = grafo.pool().intern(src.jiron);
            const std::uint8_t clase = (src.via_flags & VIA_PEATONAL) ? 8 : 6;
            const float t_s = static_cast<float>(metros / velocidad_clase_ms(clase));
            std::uint16_t fuv = static_cast<std::uint16_t>((clase << EDGE_CLASE_SHIFT) |
                                                           (opts.mark_as_catastro ? EDGE_FLAG_CATASTRO : 0));
            if (src.via_flags & VIA_PEATONAL) fuv |= EDGE_FLAG_SOLO_PEATONAL;
            if (src.bridge_or_tunnel) fuv |= EDGE_FLAG_PUENTE;
            std::uint16_t fvu = fuv | ((src.via_flags & VIA_SENTIDO_UNICO) ? EDGE_FLAG_CONTRAMANO : 0);

            std::vector<std::int32_t> glat, glon;
            encode_geom(sl.pts, glat, glon);
            grafo.agregarArista(u, v, static_cast<float>(metros), t_s, nid, fuv, fvu, opts.layer_id,
                                std::move(glat), std::move(glon), src.cod_cat);
        }
    }

    report.ok = true;
    return report;
}

}  // namespace routing_core
