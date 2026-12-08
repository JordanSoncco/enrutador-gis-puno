#include "routing_core/search_index.hpp"

#include <algorithm>
#include <cctype>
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
    top_defaults_.clear();
    bloom_rejections_ = 0;

    struct JironAccum {
        double sum_lat = 0.0;
        double sum_lon = 0.0;
        std::uint32_t coord_count = 0;
        std::uint32_t edge_count = 0;
    };
    std::unordered_map<NameId, JironAccum> j_acc;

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

        if (info.name != INVALID_NAME) {
            auto& ac = j_acc[info.name];
            ++ac.edge_count;
            if (has_u) { ac.sum_lat += ula; ac.sum_lon += ulo; ++ac.coord_count; }
            if (has_v) { ac.sum_lat += vla; ac.sum_lon += vlo; ++ac.coord_count; }
        }

        const std::string_view cc = g.edgeCodCat(eid);
        if (!cc.empty()) {
            double mlat = has_u ? ula : (has_v ? vla : 0.0);
            double mlon = has_u ? ulo : (has_v ? vlo : 0.0);
            if (has_u && has_v) {
                mlat = 0.5 * (ula + vla);
                mlon = 0.5 * (ulo + vlo);
            }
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

    const std::size_t expected_exact = j_acc.size() + g.pois().size() + cod_cats.size() + 64;
    exact_bloom_.reset(expected_exact, 7);
    prefix3_bloom_.reset(expected_exact * 4, 7);

    auto index_text_keys = [&](const std::string& norm_full, const SearchItem& item) {
        if (norm_full.empty()) return;
        exact_bloom_.insert(norm_full);
        tree_.insert(norm_full, item);
        if (norm_full.size() >= 3) prefix3_bloom_.insert(norm_full.substr(0, 3));
        const auto tokens = tokenize_words(norm_full);
        for (std::size_t ti = 0; ti < tokens.size(); ++ti) {
            const auto& tok = tokens[ti];
            if (tok.size() >= 3) prefix3_bloom_.insert(tok.substr(0, 3));
            if (ti > 0 || tok != norm_full) {
                tree_.insert(tok, item);
            }
        }
    };

    std::vector<SearchItem> jiron_defaults;
    jiron_defaults.reserve(j_acc.size());
    for (const auto& [nid, ac] : j_acc) {
        const std::string name(g.pool().get(nid));
        if (name.empty() || name == "Vía Local Puno" || name == "Via Local Puno") continue;
        const double lat = ac.coord_count > 0 ? (ac.sum_lat / ac.coord_count) : 0.0;
        const double lon = ac.coord_count > 0 ? (ac.sum_lon / ac.coord_count) : 0.0;
        jiron_centroids_[nid] = JironCentroid{lat, lon, ac.edge_count};

        SearchItem item;
        item.kind = SEARCH_JIRON;
        item.id = static_cast<std::int32_t>(nid);
        item.lat = lat;
        item.lon = lon;
        item.aux = ac.edge_count;
        item.nombre = name;
        item.subtitulo = "Jiron / Avenida";
        index_text_keys(normalizar_texto(name), item);
        jiron_defaults.push_back(std::move(item));
    }

    std::sort(jiron_defaults.begin(), jiron_defaults.end(), [](const SearchItem& a, const SearchItem& b) {
        if (a.aux != b.aux) return a.aux > b.aux;
        return a.nombre < b.nombre;
    });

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
            case 1: item.subtitulo = "Centro Urbano / Ciudad"; break;
            case 2: item.subtitulo = "Plaza / Parque"; break;
            case 3: item.subtitulo = "Universidad / Instituto"; break;
            case 4: item.subtitulo = "Hospital / Salud"; break;
            case 5: item.subtitulo = "Terminal / Transporte"; break;
            case 6: item.subtitulo = "Mercado / Comercio"; break;
            default: item.subtitulo = "Lugar destacado"; break;
        }
        index_text_keys(normalizar_texto(poi.nombre), item);
        if (top_defaults_.size() < 16) top_defaults_.push_back(item);
    }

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
                                                  std::size_t limit) const {
    if (limit == 0) return {};
    const std::string norm = normalizar_texto(query);
    if (norm.empty()) {
        std::vector<SearchItem> out;
        for (const auto& it : top_defaults_) {
            if ((kind_mask & mask_bit_for_kind(it.kind)) != 0) {
                out.push_back(it);
                if (out.size() >= limit) break;
            }
        }
        return out;
    }

    // Rechazo O(1) por Bloom Filter para prefijos de >= 3 caracteres
    const auto tokens = tokenize_words(norm);
    const std::string& first_tok = !tokens.empty() ? tokens.front() : norm;
    if (first_tok.size() >= 3 && !prefix3_bloom_.mightContain(first_tok.substr(0, 3))) {
        ++bloom_rejections_;
        return {};
    }

    std::vector<SearchItem> raw;
    // Consultamos por frase completa y por primer token en el B+Tree
    tree_.rangePrefix(norm, kind_mask, limit * 4, raw);
    if (!tokens.empty() && tokens.front() != norm) {
        std::vector<SearchItem> tok_hits;
        tree_.rangePrefix(tokens.front(), kind_mask, limit * 4, tok_hits);
        raw.insert(raw.end(),
                   std::make_move_iterator(tok_hits.begin()),
                   std::make_move_iterator(tok_hits.end()));
    }

    std::vector<SearchItem> dedup;
    dedup.reserve(std::min(limit, raw.size()));
    std::unordered_set<std::uint64_t> seen;
    for (auto& item : raw) {
        if (tokens.size() > 1) {
            const std::string n_name = normalizar_texto(item.nombre);
            bool all_ok = true;
            for (const auto& t : tokens) {
                if (n_name.find(t) == std::string::npos) {
                    all_ok = false;
                    break;
                }
            }
            if (!all_ok) continue;
        }
        const std::uint64_t key = (static_cast<std::uint64_t>(item.kind) << 48) ^
                                  static_cast<std::uint64_t>(static_cast<std::uint32_t>(item.id));
        if (seen.insert(key).second) {
            dedup.push_back(std::move(item));
            if (dedup.size() >= limit) break;
        }
    }

    std::stable_sort(dedup.begin(), dedup.end(), [&](const SearchItem& a, const SearchItem& b) {
        const std::string na = normalizar_texto(a.nombre);
        const std::string nb = normalizar_texto(b.nombre);
        const bool exact_a = (na == norm);
        const bool exact_b = (nb == norm);
        if (exact_a != exact_b) return exact_a > exact_b;
        const bool pref_a = starts_with(na, norm);
        const bool pref_b = starts_with(nb, norm);
        if (pref_a != pref_b) return pref_a > pref_b;
        if (a.kind != b.kind) return a.kind < b.kind; // Jiron/POI/Cadastre
        return a.aux > b.aux;
    });

    if (dedup.size() > limit) dedup.resize(limit);
    return dedup;
}

bool SearchIndex::centroJiron(std::string_view jiron, double& lat, double& lon, std::uint32_t& edge_count) const {
    const auto hits = searchPrefix(jiron, SEARCH_MASK_JIRON, 8);
    const std::string target_norm = normalizar_texto(jiron);
    for (const auto& h : hits) {
        if (normalizar_texto(h.nombre) == target_norm) {
            auto it = jiron_centroids_.find(static_cast<NameId>(h.id));
            if (it != jiron_centroids_.end()) {
                lat = it->second.lat;
                lon = it->second.lon;
                edge_count = it->second.edge_count;
                return it->second.lat != 0.0 || it->second.lon != 0.0;
            }
        }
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
