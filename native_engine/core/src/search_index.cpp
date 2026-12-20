#include "routing_core/search_index.hpp"

#include <algorithm>
#include <bit>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <unordered_map>
#include <unordered_set>

namespace routing_core {

namespace {

inline std::uint64_t splitmix64(std::uint64_t x) {
    x += 0x9e3779b97f4a7c15ULL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return x ^ (x >> 31);
}

std::pair<std::uint64_t, std::uint64_t> hash_pair(std::string_view s) {
    // FNV-1a 64-bit base + semilla alternativa mezcladas con SplitMix64 (Kirsch-Mitzenmacher)
    std::uint64_t h1 = 14695981039346656037ULL;
    std::uint64_t h2 = 0x517cc1b727220a95ULL;
    for (unsigned char c : s) {
        h1 ^= c;
        h1 *= 1099511628211ULL;
        h2 = (h2 * 1315423911ULL) ^ (static_cast<std::uint64_t>(c) + 0x9e3779b9ULL);
    }
    h1 = splitmix64(h1);
    h2 = splitmix64(h2) | 1ULL; // garantiza impar (coprimo con potencias de 2 y mejor dispersion mod m)
    return {h1, h2};
}

bool starts_with(std::string_view text, std::string_view prefix) {
    return text.size() >= prefix.size() && text.compare(0, prefix.size(), prefix) == 0;
}

std::vector<std::string> tokenize_words(std::string_view norm) {
    std::vector<std::string> tokens;
    std::string cur;
    for (unsigned char c : norm) {
        if (std::isalnum(c)) {
            cur.push_back(static_cast<char>(c));
        } else if (!cur.empty()) {
            if (cur.size() >= 2) tokens.push_back(cur);
            cur.clear();
        }
    }
    if (cur.size() >= 2) tokens.push_back(std::move(cur));
    return tokens;
}

inline std::uint8_t mask_bit_for_kind(std::uint8_t kind) {
    switch (kind) {
        case SEARCH_JIRON: return SEARCH_MASK_JIRON;
        case SEARCH_POI: return SEARCH_MASK_POI;
        case SEARCH_CADASTRE: return SEARCH_MASK_CADASTRE;
        default: return 0;
    }
}

inline std::uint32_t char_bitmask(std::string_view s) {
    std::uint32_t mask = 0;
    for (unsigned char c : s) {
        if (c >= 'a' && c <= 'z') {
            mask |= (1u << (c - 'a'));
        } else if (c >= '0' && c <= '9') {
            mask |= (1u << (26 + ((c - '0') % 6)));
        }
    }
    return mask;
}

inline int popcount32(std::uint32_t x) {
    return std::popcount(x);
}

bool is_generic_prefix_token(const std::string& tok) {
    return tok == "jr" || tok == "jiron" || tok == "av" || tok == "avenida" ||
           tok == "psje" || tok == "pje" || tok == "psj" || tok == "pasaje" ||
           tok == "calle" || tok == "ca" || tok == "de" || tok == "del" ||
           tok == "la" || tok == "el" || tok == "los" || tok == "las";
}

bool token_matches_name(const std::string& tok, const std::string& n_name) {
    if (n_name.find(tok) != std::string::npos) return true;
    if (tok == "jiron") return n_name.find("jr") != std::string::npos;
    if (tok == "jr") return n_name.find("jiron") != std::string::npos;
    if (tok == "avenida") return n_name.find("av") != std::string::npos;
    if (tok == "av") return n_name.find("avenida") != std::string::npos;
    if (tok == "pasaje") {
        return n_name.find("psje") != std::string::npos ||
               n_name.find("pje") != std::string::npos ||
               n_name.find("psj") != std::string::npos;
    }
    return false;
}

std::uint64_t make_dedup_key(const SearchItem& item) {
    std::uint64_t key = (static_cast<std::uint64_t>(item.kind) << 48) ^
                        static_cast<std::uint64_t>(static_cast<std::uint32_t>(item.id));
    if (item.kind == SEARCH_JIRON) {
        const std::int32_t qlat = static_cast<std::int32_t>(std::lround(item.lat * 20.0));
        const std::int32_t qlon = static_cast<std::int32_t>(std::lround(item.lon * 20.0));
        key ^= (static_cast<std::uint64_t>(static_cast<std::uint32_t>(qlat)) << 24) ^
               (static_cast<std::uint64_t>(static_cast<std::uint32_t>(qlon)) << 8);
    }
    return key;
}

// Distancia de edicion Damerau-Levenshtein (Optimal String Alignment) con Programacion Dinamica
// en espacio O(min(m,n)) sobre arreglos fijos en stack y poda temprana por max_dist.
int damerau_levenshtein_bounded(std::string_view a, std::string_view b, int max_dist) {
    const int m = static_cast<int>(a.size());
    const int n = static_cast<int>(b.size());
    if (std::abs(m - n) > max_dist) return max_dist + 1;
    if (m == 0) return n;
    if (n == 0) return m;
    if (m > 64 || n > 64) return max_dist + 1;

    std::uint8_t prev2[65];
    std::uint8_t prev1[65];
    std::uint8_t curr[65];

    for (int j = 0; j <= n; ++j) prev1[j] = static_cast<std::uint8_t>(j);

    for (int i = 1; i <= m; ++i) {
        curr[0] = static_cast<std::uint8_t>(i);
        int row_min = curr[0];
        const char ca = a[static_cast<std::size_t>(i - 1)];
        for (int j = 1; j <= n; ++j) {
            const char cb = b[static_cast<std::size_t>(j - 1)];
            const int cost = (ca == cb) ? 0 : 1;
            int val = std::min({
                static_cast<int>(prev1[j]) + 1,
                static_cast<int>(curr[j - 1]) + 1,
                static_cast<int>(prev1[j - 1]) + cost,
            });
            if (i > 1 && j > 1 &&
                ca == b[static_cast<std::size_t>(j - 2)] &&
                a[static_cast<std::size_t>(i - 2)] == cb) {
                val = std::min(val, static_cast<int>(prev2[j - 2]) + 1);
            }
            curr[j] = static_cast<std::uint8_t>(std::min(val, max_dist + 1));
            if (curr[j] < row_min) row_min = curr[j];
        }
        if (row_min > max_dist) return max_dist + 1;
        for (int j = 0; j <= n; ++j) {
            prev2[j] = prev1[j];
            prev1[j] = curr[j];
        }
    }
    return static_cast<int>(prev1[n]);
}

}  // namespace

// ---------------------------------------------------------------------------
// BloomFilter
// ---------------------------------------------------------------------------
void BloomFilter::reset(std::size_t expected_items, std::uint32_t k) {
    k_ = std::max<std::uint32_t>(1, std::min<std::uint32_t>(k, 12));
    const std::size_t raw_bits = std::max<std::size_t>(4096, expected_items * 10);
    num_bits_ = ((raw_bits + 63) / 64) * 64;
    words_.assign(num_bits_ / 64, 0ULL);
    item_count_ = 0;
}

void BloomFilter::insert(std::string_view key) {
    if (key.empty() || words_.empty()) return;
    const auto [h1, h2] = hash_pair(key);
    for (std::uint32_t i = 0; i < k_; ++i) {
        const std::uint64_t bit = (h1 + static_cast<std::uint64_t>(i) * h2) % num_bits_;
        words_[static_cast<std::size_t>(bit >> 6)] |= (1ULL << (bit & 63ULL));
    }
    ++item_count_;
}

bool BloomFilter::mightContain(std::string_view key) const {
    if (key.empty() || words_.empty()) return false;
    const auto [h1, h2] = hash_pair(key);
    for (std::uint32_t i = 0; i < k_; ++i) {
        const std::uint64_t bit = (h1 + static_cast<std::uint64_t>(i) * h2) % num_bits_;
        if (((words_[static_cast<std::size_t>(bit >> 6)] >> (bit & 63ULL)) & 1ULL) == 0ULL) {
            return false;
        }
    }
    return true;
}

// ---------------------------------------------------------------------------
// BPlusTree (Order = 32)
// ---------------------------------------------------------------------------
BPlusTree::BPlusTree() { clear(); }

void BPlusTree::clear() {
    internals_.clear();
    leaves_.clear();
    leaves_.emplace_back();
    root_ = 0;
    height_ = 1;
    entry_count_ = 0;
}

void BPlusTree::insert(std::string key, SearchItem item) {
    if (key.empty()) return;
    const SplitUp up = insertRec(root_, 1, key, item);
    if (up.promoted) {
        InternalNode new_root;
        new_root.keys.push_back(up.sep_key);
        new_root.children.push_back(root_);
        new_root.children.push_back(up.right_node);
        root_ = static_cast<std::uint32_t>(internals_.size());
        internals_.push_back(std::move(new_root));
        ++height_;
    }
    ++entry_count_;
}

BPlusTree::SplitUp BPlusTree::insertRec(std::uint32_t node_ref,
                                        std::uint32_t level,
                                        const std::string& key,
                                        SearchItem& item) {
    if (level == height_) {
        LeafNode& leaf = leaves_[node_ref];
        auto it = std::lower_bound(leaf.keys.begin(), leaf.keys.end(), key);
        const std::size_t idx = static_cast<std::size_t>(it - leaf.keys.begin());
        leaf.keys.insert(leaf.keys.begin() + static_cast<std::ptrdiff_t>(idx), key);
        leaf.values.insert(leaf.values.begin() + static_cast<std::ptrdiff_t>(idx), std::move(item));

        if (leaf.keys.size() <= MAX_KEYS) {
            return {};
        }

        const std::size_t mid = leaf.keys.size() / 2;
        const std::uint32_t right_idx = static_cast<std::uint32_t>(leaves_.size());
        LeafNode right;
        right.keys.assign(std::make_move_iterator(leaves_[node_ref].keys.begin() + static_cast<std::ptrdiff_t>(mid)),
                          std::make_move_iterator(leaves_[node_ref].keys.end()));
        right.values.assign(std::make_move_iterator(leaves_[node_ref].values.begin() + static_cast<std::ptrdiff_t>(mid)),
                            std::make_move_iterator(leaves_[node_ref].values.end()));
        right.next_leaf = leaves_[node_ref].next_leaf;

        leaves_[node_ref].keys.resize(mid);
        leaves_[node_ref].values.resize(mid);
        leaves_[node_ref].next_leaf = right_idx;

        std::string sep = right.keys.front();
        leaves_.push_back(std::move(right));
        return SplitUp{true, std::move(sep), right_idx};
    }

    // Nodo interno
    const std::size_t ci = static_cast<std::size_t>(
        std::upper_bound(internals_[node_ref].keys.begin(), internals_[node_ref].keys.end(), key) -
        internals_[node_ref].keys.begin());
    const std::uint32_t child_ref = internals_[node_ref].children[ci];
    const SplitUp child_up = insertRec(child_ref, level + 1, key, item);
    if (!child_up.promoted) {
        return {};
    }

    InternalNode& in = internals_[node_ref];
    in.keys.insert(in.keys.begin() + static_cast<std::ptrdiff_t>(ci), child_up.sep_key);
    in.children.insert(in.children.begin() + static_cast<std::ptrdiff_t>(ci) + 1, child_up.right_node);
    if (in.keys.size() <= MAX_KEYS) {
        return {};
    }

    const std::size_t mid = in.keys.size() / 2;
    std::string up_key = std::move(in.keys[mid]);
    InternalNode right;
    right.keys.assign(std::make_move_iterator(in.keys.begin() + static_cast<std::ptrdiff_t>(mid + 1)),
                      std::make_move_iterator(in.keys.end()));
    right.children.assign(in.children.begin() + static_cast<std::ptrdiff_t>(mid + 1), in.children.end());
    in.keys.resize(mid);
    in.children.resize(mid + 1);

    const std::uint32_t right_idx = static_cast<std::uint32_t>(internals_.size());
    internals_.push_back(std::move(right));
    return SplitUp{true, std::move(up_key), right_idx};
}

std::uint32_t BPlusTree::descendToLeaf(std::string_view key) const {
    std::uint32_t cur = root_;
    for (std::uint32_t lvl = 1; lvl < height_; ++lvl) {
        const InternalNode& in = internals_[cur];
        const std::size_t idx = static_cast<std::size_t>(
            std::upper_bound(in.keys.begin(), in.keys.end(), key,
                             [](std::string_view lhs, const std::string& rhs) { return lhs < rhs; }) -
            in.keys.begin());
        cur = in.children[idx];
    }
    return cur;
}

void BPlusTree::rangePrefix(std::string_view norm_prefix,
                            std::uint8_t kind_mask,
                            std::size_t limit,
                            std::vector<SearchItem>& out) const {
    out.clear();
    if (leaves_.empty() || limit == 0) return;

    std::uint32_t leaf_idx = descendToLeaf(norm_prefix);
    std::size_t i = 0;
    if (!norm_prefix.empty()) {
        const auto& ks = leaves_[leaf_idx].keys;
        i = static_cast<std::size_t>(
            std::lower_bound(ks.begin(), ks.end(), norm_prefix,
                             [](const std::string& lhs, std::string_view rhs) { return lhs < rhs; }) -
            ks.begin());
    }

    while (leaf_idx != INVALID_NODE && out.size() < limit) {
        const LeafNode& leaf = leaves_[leaf_idx];
        for (; i < leaf.keys.size() && out.size() < limit; ++i) {
            if (!norm_prefix.empty() && !starts_with(leaf.keys[i], norm_prefix)) {
                return;
            }
            const SearchItem& item = leaf.values[i];
            if ((kind_mask & mask_bit_for_kind(item.kind)) != 0) {
                out.push_back(item);
            }
        }
        leaf_idx = leaf.next_leaf;
        i = 0;
    }
}

// ---------------------------------------------------------------------------
// SearchIndex
// ---------------------------------------------------------------------------
void SearchIndex::rebuild(const GrafoVialCSR& g) {
    tree_.clear();
    jiron_centroids_.clear();
    jiron_clusters_.clear();
    all_city_pois_.clear();
    top_defaults_.clear();
    all_items_.clear();
    all_items_norm_.clear();
    for (std::size_t L = 0; L <= kMaxFuzzyLen; ++L) vocab_by_len_[L].clear();
    bloom_rejections_ = 0;

    struct JironClusterAccum {
        double sum_lat = 0.0;
        double sum_lon = 0.0;
        std::uint32_t edge_count = 0;
        double lat() const { return edge_count > 0 ? sum_lat / static_cast<double>(edge_count) : 0.0; }
        double lon() const { return edge_count > 0 ? sum_lon / static_cast<double>(edge_count) : 0.0; }
    };
    constexpr double kClusterRadiusM = 3500.0;
    constexpr std::size_t kMaxClustersPerName = 16;
    std::unordered_map<NameId, std::vector<JironClusterAccum>> j_clusters;

    struct CodCatRec {
        EdgeId edge_id = 0;
        std::string cod_cat;
        std::string jiron;
        double lat = 0.0;
        double lon = 0.0;
        std::uint32_t layer = 0;
    };
    std::vector<CodCatRec> cod_cats;

    g.forEachUsableEdge([&](EdgeId eid) {
        const EdgeInfo info = g.edgeInfo(eid);
        double ula = 0.0, ulo = 0.0, vla = 0.0, vlo = 0.0;
        const bool has_u = g.coordNodo(info.u, ula, ulo);
        const bool has_v = g.coordNodo(info.v, vla, vlo);
        double mlat = has_u ? ula : (has_v ? vla : 0.0);
        double mlon = has_u ? ulo : (has_v ? vlo : 0.0);
        if (has_u && has_v) {
            mlat = 0.5 * (ula + vla);
            mlon = 0.5 * (ulo + vlo);
        }

        if (info.name != INVALID_NAME && (has_u || has_v)) {
            auto& clusters = j_clusters[info.name];
            std::size_t best_idx = clusters.size();
            double best_dist = kClusterRadiusM;
            for (std::size_t ci = 0; ci < clusters.size(); ++ci) {
                const double d = equirect_m(mlat, mlon, clusters[ci].lat(), clusters[ci].lon());
                if (d <= best_dist) {
                    best_dist = d;
                    best_idx = ci;
                }
            }
            if (best_idx < clusters.size()) {
                clusters[best_idx].sum_lat += mlat;
                clusters[best_idx].sum_lon += mlon;
                ++clusters[best_idx].edge_count;
            } else if (clusters.size() < kMaxClustersPerName) {
                clusters.push_back(JironClusterAccum{mlat, mlon, 1u});
            } else {
                std::size_t near_idx = 0;
                double near_d = 1e18;
                for (std::size_t ci = 0; ci < clusters.size(); ++ci) {
                    const double d = equirect_m(mlat, mlon, clusters[ci].lat(), clusters[ci].lon());
                    if (d < near_d) {
                        near_d = d;
                        near_idx = ci;
                    }
                }
                clusters[near_idx].sum_lat += mlat;
                clusters[near_idx].sum_lon += mlon;
                ++clusters[near_idx].edge_count;
            }
        }

        const std::string_view cc = g.edgeCodCat(eid);
        if (!cc.empty()) {
            cod_cats.push_back(CodCatRec{
                eid,
                std::string(cc),
                std::string(g.pool().get(info.name)),
                mlat,
                mlon,
                info.layer,
            });
        }
    });

    std::size_t total_jiron_clusters = 0;
    for (const auto& [nid, cs] : j_clusters) total_jiron_clusters += cs.size();

    const std::size_t expected_exact = total_jiron_clusters + g.pois().size() + cod_cats.size() + 64;
    exact_bloom_.reset(expected_exact, 7);
    prefix3_bloom_.reset(expected_exact * 4, 7);
    all_items_.reserve(expected_exact);
    all_items_norm_.reserve(expected_exact);
    std::unordered_map<std::string, std::vector<std::uint32_t>> vocab_map;
    vocab_map.reserve(expected_exact * 2);

    auto index_text_keys = [&](const std::string& norm_full, const SearchItem& item) {
        if (norm_full.empty()) return;
        const std::uint32_t item_idx = static_cast<std::uint32_t>(all_items_.size());
        all_items_.push_back(item);
        all_items_norm_.push_back(norm_full);

        exact_bloom_.insert(norm_full);
        tree_.insert(norm_full, item);
        if (norm_full.size() >= 3) prefix3_bloom_.insert(norm_full.substr(0, 3));
        const auto tokens = tokenize_words(norm_full);
        for (std::size_t ti = 0; ti < tokens.size(); ++ti) {
            const auto& tok = tokens[ti];
            if (tok.size() >= 3) {
                prefix3_bloom_.insert(tok.substr(0, 3));
                if (tok.size() <= kMaxFuzzyLen) {
                    vocab_map[tok].push_back(item_idx);
                }
            }
            if (ti > 0 || tok != norm_full) {
                tree_.insert(tok, item);
            }
        }
        if (norm_full.size() >= 3 && norm_full.size() <= kMaxFuzzyLen && tokens.empty()) {
            vocab_map[norm_full].push_back(item_idx);
        }
    };

    // 1. POIs y Ciudades PRIMERO (priorizando tipo == 0 Ciudad Principal y tipo == 1 Centro Urbano / Ciudad)
    std::vector<SearchItem> poi_items;
    poi_items.reserve(g.pois().size());
    for (const auto& poi : g.pois()) {
        if (poi.nombre.empty()) continue;
        const std::int32_t ext = g.externoDeNodo(poi.node);
        SearchItem item;
        item.kind = SEARCH_POI;
        item.id = ext;
        item.lat = poi.lat;
        item.lon = poi.lon;
        item.aux = poi.tipo;
        item.nombre = poi.nombre;
        switch (poi.tipo) {
            case 0: item.subtitulo = "Ciudad Principal"; break;
            case 1: item.subtitulo = "Centro Urbano / Ciudad"; break;
            case 2: item.subtitulo = "Plaza / Parque"; break;
            case 3: item.subtitulo = "Universidad / Instituto"; break;
            case 4: item.subtitulo = "Hospital / Salud"; break;
            case 5: item.subtitulo = "Terminal / Transporte"; break;
            case 6: item.subtitulo = "Mercado / Comercio"; break;
            default: item.subtitulo = "Lugar destacado"; break;
        }
        poi_items.push_back(std::move(item));
    }
    std::stable_sort(poi_items.begin(), poi_items.end(), [](const SearchItem& a, const SearchItem& b) {
        const bool ca = (a.aux <= 1);
        const bool cb = (b.aux <= 1);
        if (ca != cb) return ca > cb;
        return a.aux < b.aux;
    });
    for (const auto& item : poi_items) {
        index_text_keys(normalizar_texto(item.nombre), item);
        if (item.aux <= 1) all_city_pois_.push_back(item);
        if (top_defaults_.size() < 16) top_defaults_.push_back(item);
    }

    auto nearest_city_name = [&](double lat, double lon) -> std::string {
        double best_d = 15000.0;
        const std::string* best_name = nullptr;
        for (const auto& city : all_city_pois_) {
            const double d = equirect_m(lat, lon, city.lat, city.lon);
            if (d < best_d) {
                best_d = d;
                best_name = &city.nombre;
            }
        }
        return best_name ? *best_name : std::string();
    };

    // 2. Jirones y Avenidas (agrupados espacialmente por cluster para evitar promedios entre ciudades)
    std::vector<SearchItem> jiron_defaults;
    jiron_defaults.reserve(total_jiron_clusters);
    for (auto& [nid, clusters] : j_clusters) {
        const std::string name(g.pool().get(nid));
        if (name.empty() || name == "Vía Local Puno" || name == "Via Local Puno") continue;
        if (clusters.empty()) continue;

        std::sort(clusters.begin(), clusters.end(), [](const JironClusterAccum& a, const JironClusterAccum& b) {
            return a.edge_count > b.edge_count;
        });

        std::vector<JironCentroid> centroids;
        centroids.reserve(clusters.size());
        for (const auto& c : clusters) {
            centroids.push_back(JironCentroid{c.lat(), c.lon(), c.edge_count});
        }
        jiron_centroids_[nid] = centroids.front();
        const bool multi_cluster = centroids.size() > 1;
        jiron_clusters_[nid] = std::move(centroids);

        const std::string norm_name = normalizar_texto(name);
        for (const auto& jc : jiron_clusters_[nid]) {
            SearchItem item;
            item.kind = SEARCH_JIRON;
            item.id = static_cast<std::int32_t>(nid);
            item.lat = jc.lat;
            item.lon = jc.lon;
            item.aux = jc.edge_count;
            item.nombre = name;
            if (multi_cluster) {
                const std::string city = nearest_city_name(jc.lat, jc.lon);
                item.subtitulo = city.empty() ? std::string("Jiron / Avenida")
                                              : (std::string("Jiron / Avenida · ") + city);
            } else {
                item.subtitulo = "Jiron / Avenida";
            }
            index_text_keys(norm_name, item);
            jiron_defaults.push_back(std::move(item));
        }
    }

    std::sort(jiron_defaults.begin(), jiron_defaults.end(), [](const SearchItem& a, const SearchItem& b) {
        if (a.aux != b.aux) return a.aux > b.aux;
        return a.nombre < b.nombre;
    });

    // 3. Codigos Catastrales
    for (const auto& cc : cod_cats) {
        SearchItem item;
        item.kind = SEARCH_CADASTRE;
        item.id = static_cast<std::int32_t>(cc.edge_id);
        item.lat = cc.lat;
        item.lon = cc.lon;
        item.aux = cc.layer;
        item.nombre = cc.cod_cat;
        item.subtitulo = cc.jiron.empty() ? std::string("Via catastral") : cc.jiron;
        index_text_keys(normalizar_texto(cc.cod_cat), item);
    }

    const std::size_t max_jiron_def = std::min<std::size_t>(24, jiron_defaults.size());
    for (std::size_t i = 0; i < max_jiron_def; ++i) {
        top_defaults_.push_back(std::move(jiron_defaults[i]));
    }

    // Volcar vocabulario difuso indexado por longitud para respaldo Damerau-Levenshtein PD
    for (auto& [tok, idxs] : vocab_map) {
        std::sort(idxs.begin(), idxs.end());
        idxs.erase(std::unique(idxs.begin(), idxs.end()), idxs.end());
        VocabToken vt;
        vt.char_mask = char_bitmask(tok);
        vt.text = tok;
        vt.item_indices = std::move(idxs);
        vocab_by_len_[tok.size()].push_back(std::move(vt));
    }
}

std::vector<SearchItem> SearchIndex::fuzzySearchDP(const std::vector<std::string>& tokens,
                                                   std::uint8_t kind_mask,
                                                   std::size_t limit,
                                                   bool has_ref,
                                                   double ref_lat,
                                                   double ref_lon) const {
    if (tokens.empty() || limit == 0) return {};
    // Seleccionar el token no generico mas largo como ancla (mayor poder discriminante)
    const std::string* anchor_ptr = &tokens.front();
    for (const auto& t : tokens) {
        const bool t_gen = is_generic_prefix_token(t);
        const bool a_gen = is_generic_prefix_token(*anchor_ptr);
        if (a_gen != t_gen) {
            if (!t_gen) anchor_ptr = &t;
        } else if (t.size() > anchor_ptr->size()) {
            anchor_ptr = &t;
        }
    }
    const std::string& anchor = *anchor_ptr;
    if (anchor.size() < 4 || anchor.size() > kMaxFuzzyLen) return {};

    const int max_dist = (anchor.size() <= 5) ? 1 : 2;
    const std::uint32_t q_mask = char_bitmask(anchor);
    const std::size_t min_len = std::max<std::size_t>(3, anchor.size() > static_cast<std::size_t>(max_dist) ? anchor.size() - max_dist : 3);
    const std::size_t max_len = std::min<std::size_t>(kMaxFuzzyLen, anchor.size() + static_cast<std::size_t>(max_dist));

    std::unordered_map<std::uint32_t, int> best_dist;
    for (std::size_t L = min_len; L <= max_len; ++L) {
        for (const VocabToken& vt : vocab_by_len_[L]) {
            if (popcount32(q_mask & ~vt.char_mask) > max_dist ||
                popcount32(vt.char_mask & ~q_mask) > max_dist) {
                continue;
            }
            const int d = damerau_levenshtein_bounded(anchor, vt.text, max_dist);
            if (d <= max_dist) {
                for (std::uint32_t idx : vt.item_indices) {
                    const SearchItem& it = all_items_[idx];
                    if ((kind_mask & mask_bit_for_kind(it.kind)) == 0) continue;
                    auto found = best_dist.find(idx);
                    if (found == best_dist.end() || d < found->second) {
                        best_dist[idx] = d;
                    }
                }
            }
        }
    }

    if (best_dist.empty()) return {};

    struct Candidate {
        std::uint32_t idx;
        int dist;
    };
    std::vector<Candidate> cands;
    cands.reserve(best_dist.size());
    for (const auto& [idx, d] : best_dist) {
        if (tokens.size() > 1) {
            const std::string& n_name = all_items_norm_[idx];
            const auto name_toks = tokenize_words(n_name);
            bool all_ok = true;
            for (const auto& t : tokens) {
                if (&t == anchor_ptr) continue;
                if (token_matches_name(t, n_name)) continue;
                bool approx_ok = false;
                for (const auto& nt : name_toks) {
                    if (nt.size() >= 3 && damerau_levenshtein_bounded(t, nt, 1) <= 1) {
                        approx_ok = true;
                        break;
                    }
                }
                if (!approx_ok) {
                    all_ok = false;
                    break;
                }
            }
            if (!all_ok) continue;
        }
        cands.push_back(Candidate{idx, d});
    }

    std::stable_sort(cands.begin(), cands.end(), [&](const Candidate& a, const Candidate& b) {
        if (a.dist != b.dist) return a.dist < b.dist;
        const SearchItem& ia = all_items_[a.idx];
        const SearchItem& ib = all_items_[b.idx];
        if (has_ref) {
            const double da = equirect_m(ref_lat, ref_lon, ia.lat, ia.lon);
            const double db = equirect_m(ref_lat, ref_lon, ib.lat, ib.lon);
            if (std::abs(da - db) > 50.0) return da < db;
        }
        const bool city_a = (ia.kind == SEARCH_POI && ia.aux <= 1);
        const bool city_b = (ib.kind == SEARCH_POI && ib.aux <= 1);
        if (city_a != city_b) return city_a > city_b;
        const bool poi_a = (ia.kind == SEARCH_POI);
        const bool poi_b = (ib.kind == SEARCH_POI);
        if (poi_a != poi_b) return poi_a > poi_b;
        if (ia.kind != ib.kind) return ia.kind < ib.kind;
        if (ia.kind == SEARCH_POI) return ia.aux < ib.aux;
        return ia.aux > ib.aux;
    });

    std::vector<SearchItem> out;
    out.reserve(std::min(limit, cands.size()));
    std::unordered_set<std::uint64_t> seen;
    for (const auto& c : cands) {
        const SearchItem& src = all_items_[c.idx];
        const std::uint64_t key = make_dedup_key(src);
        if (!seen.insert(key).second) continue;
        SearchItem item = src;
        item.subtitulo = std::string("Coincidencia aproximada (PD) · ") + item.subtitulo;
        out.push_back(std::move(item));
        if (out.size() >= limit) break;
    }
    return out;
}

bool SearchIndex::mightContainCadastreCode(std::string_view cod_cat) const {
    const std::string norm = normalizar_texto(cod_cat);
    if (norm.empty()) return false;
    const bool ok = exact_bloom_.mightContain(norm);
    if (!ok) ++bloom_rejections_;
    return ok;
}

std::vector<SearchItem> SearchIndex::searchPrefix(std::string_view query,
                                                  std::uint8_t kind_mask,
                                                  std::size_t limit,
                                                  bool has_ref,
                                                  double ref_lat,
                                                  double ref_lon) const {
    if (limit == 0) return {};
    const std::string norm = normalizar_texto(query);
    if (norm.empty()) {
        if (has_ref && (kind_mask & SEARCH_MASK_POI) != 0 && (kind_mask & SEARCH_MASK_JIRON) == 0 &&
            !all_city_pois_.empty()) {
            std::vector<SearchItem> cities = all_city_pois_;
            std::stable_sort(cities.begin(), cities.end(), [&](const SearchItem& a, const SearchItem& b) {
                const double da_km = equirect_m(ref_lat, ref_lon, a.lat, a.lon) / 1000.0;
                const double db_km = equirect_m(ref_lat, ref_lon, b.lat, b.lon) / 1000.0;
                const double sa = da_km - (a.aux == 0 ? 15.0 : 0.0);
                const double sb = db_km - (b.aux == 0 ? 15.0 : 0.0);
                return sa < sb;
            });
            if (cities.size() > limit) cities.resize(limit);
            return cities;
        }
        std::vector<SearchItem> out;
        for (const auto& it : top_defaults_) {
            if ((kind_mask & mask_bit_for_kind(it.kind)) != 0) {
                out.push_back(it);
                if (out.size() >= limit) break;
            }
        }
        return out;
    }

    const auto tokens = tokenize_words(norm);
    std::string anchor_tok = !tokens.empty() ? tokens.front() : norm;
    if (tokens.size() > 1) {
        const std::string* best_tok = &tokens.front();
        for (const auto& t : tokens) {
            const bool t_gen = is_generic_prefix_token(t);
            const bool b_gen = is_generic_prefix_token(*best_tok);
            if (b_gen != t_gen) {
                if (!t_gen) best_tok = &t;
            } else if (t.size() > best_tok->size()) {
                best_tok = &t;
            }
        }
        anchor_tok = *best_tok;
    }

    bool bloom_rejected = false;
    if (anchor_tok.size() >= 3 && !prefix3_bloom_.mightContain(anchor_tok.substr(0, 3))) {
        ++bloom_rejections_;
        bloom_rejected = true;
    }

    if (!bloom_rejected) {
        std::vector<SearchItem> raw;
        const std::size_t poi_cap = has_ref ? std::max<std::size_t>(limit * 6, 128) : limit * 3;
        const std::size_t other_cap = has_ref ? std::max<std::size_t>(limit * 8, 256) : limit * 4;
        auto query_tree_prioritized = [&](std::string_view q) {
            if ((kind_mask & SEARCH_MASK_POI) != 0) {
                std::vector<SearchItem> poi_hits;
                tree_.rangePrefix(q, SEARCH_MASK_POI, poi_cap, poi_hits);
                raw.insert(raw.end(),
                           std::make_move_iterator(poi_hits.begin()),
                           std::make_move_iterator(poi_hits.end()));
            }
            const std::uint8_t other_mask = static_cast<std::uint8_t>(kind_mask & ~SEARCH_MASK_POI);
            if (other_mask != 0) {
                std::vector<SearchItem> other_hits;
                tree_.rangePrefix(q, other_mask, other_cap, other_hits);
                raw.insert(raw.end(),
                           std::make_move_iterator(other_hits.begin()),
                           std::make_move_iterator(other_hits.end()));
            }
        };

        query_tree_prioritized(norm);
        if (!anchor_tok.empty() && anchor_tok != norm) {
            query_tree_prioritized(anchor_tok);
        }

        // Deduplicar TODOS los candidatos ANTES de ordenar y recortar por limit
        std::vector<SearchItem> dedup;
        dedup.reserve(raw.size());
        std::unordered_set<std::uint64_t> seen;
        for (auto& item : raw) {
            if (tokens.size() > 1) {
                const std::string n_name = normalizar_texto(item.nombre);
                bool all_ok = true;
                for (const auto& t : tokens) {
                    if (!token_matches_name(t, n_name)) {
                        all_ok = false;
                        break;
                    }
                }
                if (!all_ok) continue;
            }
            const std::uint64_t key = make_dedup_key(item);
            if (seen.insert(key).second) {
                dedup.push_back(std::move(item));
            }
        }

        if (!dedup.empty()) {
            if (has_ref) {
                auto score_item = [&](const SearchItem& item) -> double {
                    const std::string n = normalizar_texto(item.nombre);
                    double score = 40.0;
                    if (n == norm) {
                        score = 120.0;
                    } else if (starts_with(n, norm)) {
                        score = 70.0;
                    }
                    if (item.kind == SEARCH_POI) {
                        score += (item.aux <= 1) ? 35.0 : 15.0;
                    }
                    const double dist_km = equirect_m(ref_lat, ref_lon, item.lat, item.lon) / 1000.0;
                    score += 85.0 / (1.0 + dist_km / 5.0);
                    if (item.kind == SEARCH_JIRON) {
                        score += std::min(5.0, static_cast<double>(item.aux) * 0.1);
                    }
                    return score;
                };
                std::stable_sort(dedup.begin(), dedup.end(), [&](const SearchItem& a, const SearchItem& b) {
                    return score_item(a) > score_item(b);
                });
            } else {
                std::stable_sort(dedup.begin(), dedup.end(), [&](const SearchItem& a, const SearchItem& b) {
                    const std::string na = normalizar_texto(a.nombre);
                    const std::string nb = normalizar_texto(b.nombre);
                    const bool exact_a = (na == norm);
                    const bool exact_b = (nb == norm);
                    if (exact_a != exact_b) return exact_a > exact_b;
                    const bool pref_a = starts_with(na, norm);
                    const bool pref_b = starts_with(nb, norm);
                    if (pref_a != pref_b) return pref_a > pref_b;
                    const bool poi_a = (a.kind == SEARCH_POI);
                    const bool poi_b = (b.kind == SEARCH_POI);
                    if (poi_a != poi_b) return poi_a > poi_b;
                    if (poi_a && poi_b) {
                        const bool city_a = (a.aux <= 1);
                        const bool city_b = (b.aux <= 1);
                        if (city_a != city_b) return city_a > city_b;
                        return a.aux < b.aux;
                    }
                    if (a.kind != b.kind) return a.kind < b.kind;
                    return a.aux > b.aux;
                });
            }

            if (dedup.size() > limit) dedup.resize(limit);
            return dedup;
        }
    }

    // Respaldo difuso con Programacion Dinamica (Damerau-Levenshtein) cuando Bloom o B+Tree no hallan resultados
    bool has_fuzzy_token = false;
    for (const auto& t : tokens) {
        if (t.size() >= 4) {
            has_fuzzy_token = true;
            break;
        }
    }
    if (has_fuzzy_token) {
        return fuzzySearchDP(tokens, kind_mask, limit, has_ref, ref_lat, ref_lon);
    }
    return {};
}

bool SearchIndex::centroJiron(std::string_view jiron,
                              double& lat,
                              double& lon,
                              std::uint32_t& edge_count,
                              bool has_ref,
                              double ref_lat,
                              double ref_lon) const {
    const auto hits = searchPrefix(jiron, SEARCH_MASK_JIRON, 16, has_ref, ref_lat, ref_lon);
    const std::string target_norm = normalizar_texto(jiron);

    const JironCentroid* best_cluster = nullptr;
    double best_dist = 1e18;

    auto eval_clusters_for_name_id = [&](NameId nid) {
        auto it = jiron_clusters_.find(nid);
        if (it == jiron_clusters_.end() || it->second.empty()) return;
        if (!has_ref) {
            if (!best_cluster || it->second.front().edge_count > best_cluster->edge_count) {
                best_cluster = &it->second.front();
            }
            return;
        }
        for (const auto& jc : it->second) {
            if (jc.lat == 0.0 && jc.lon == 0.0) continue;
            const double d = equirect_m(ref_lat, ref_lon, jc.lat, jc.lon);
            if (d < best_dist) {
                best_dist = d;
                best_cluster = &jc;
            }
        }
    };

    for (const auto& h : hits) {
        if (normalizar_texto(h.nombre) == target_norm) {
            eval_clusters_for_name_id(static_cast<NameId>(h.id));
        }
    }
    if (!best_cluster && !hits.empty()) {
        for (const auto& h : hits) {
            eval_clusters_for_name_id(static_cast<NameId>(h.id));
        }
    }
    if (best_cluster && (best_cluster->lat != 0.0 || best_cluster->lon != 0.0)) {
        lat = best_cluster->lat;
        lon = best_cluster->lon;
        edge_count = best_cluster->edge_count;
        return true;
    }
    return false;
}

SearchStats SearchIndex::stats() const {
    SearchStats s;
    s.bloom_bits = exact_bloom_.bitCount() + prefix3_bloom_.bitCount();
    s.bloom_hashes = exact_bloom_.hashCount();
    s.bloom_rejections = bloom_rejections_;
    s.bplus_entries = tree_.entryCount();
    s.bplus_leaves = tree_.leafCount();
    s.bplus_height = tree_.height();
    return s;
}

}  // namespace routing_core
