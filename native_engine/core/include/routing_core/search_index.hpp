#pragma once
// SearchIndex: BloomFilter O(1) + B+Tree (Order=32) en memoria sobre std::vector contiguos.
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "routing_core/graph_csr.hpp"

namespace routing_core {

enum SearchKind : std::uint8_t {
    SEARCH_JIRON = 1,
    SEARCH_POI = 2,
    SEARCH_CADASTRE = 3,
    SEARCH_ALL_MASK = 0x7,
};

inline constexpr std::uint8_t SEARCH_MASK_JIRON = 1u << 0;
inline constexpr std::uint8_t SEARCH_MASK_POI = 1u << 1;
inline constexpr std::uint8_t SEARCH_MASK_CADASTRE = 1u << 2;

struct SearchItem {
    std::uint8_t kind = SEARCH_JIRON;
    std::int32_t id = 0; // Jiron: NameId, POI: node_ext, Cadastre: EdgeId
    double lat = 0.0;
    double lon = 0.0;
    std::uint32_t aux = 0; // Jiron: edge_count, POI: tipo, Cadastre: flags/layer
    std::string nombre;
    std::string subtitulo;
};

struct SearchStats {
    std::uint64_t bloom_bits = 0;
    std::uint32_t bloom_hashes = 0;
    std::uint64_t bloom_rejections = 0;
    std::uint32_t bplus_entries = 0;
    std::uint32_t bplus_leaves = 0;
    std::uint32_t bplus_height = 0;
};

// Filtro de Bloom con doble hashing Kirsch-Mitzenmacher (m ≈ 10n bits, k = 7 hashes, FP < 1%).
class BloomFilter {
public:
    void reset(std::size_t expected_items, std::uint32_t k = 7);
    void insert(std::string_view key);
    bool mightContain(std::string_view key) const;

    std::uint64_t bitCount() const { return num_bits_; }
    std::uint32_t hashCount() const { return k_; }
    std::size_t itemCount() const { return item_count_; }

private:
    std::vector<std::uint64_t> words_;
    std::uint64_t num_bits_ = 4096;
    std::uint32_t k_ = 7;
    std::size_t item_count_ = 0;
};

// Arbol B+ en memoria de orden 32 con hojas enlazadas por indice contiguo uint32_t.
class BPlusTree {
public:
    static constexpr std::size_t ORDER = 32;
    static constexpr std::size_t MAX_KEYS = ORDER - 1;
    static constexpr std::size_t MIN_KEYS = (ORDER + 1) / 2 - 1;

    BPlusTree();

    void clear();
    void insert(std::string key, SearchItem item);
    void rangePrefix(std::string_view norm_prefix,
                     std::uint8_t kind_mask,
                     std::size_t limit,
                     std::vector<SearchItem>& out) const;

    std::uint32_t entryCount() const { return entry_count_; }
    std::uint32_t leafCount() const { return static_cast<std::uint32_t>(leaves_.size()); }
    std::uint32_t height() const { return height_; }

private:
    struct InternalNode {
        std::vector<std::string> keys;
        std::vector<std::uint32_t> children;
    };
    struct LeafNode {
        std::vector<std::string> keys;
        std::vector<SearchItem> values;
        std::uint32_t next_leaf = INVALID_NODE;
    };
    struct SplitUp {
        bool promoted = false;
        std::string sep_key;
        std::uint32_t right_node = INVALID_NODE;
    };

    SplitUp insertRec(std::uint32_t node_ref, std::uint32_t level, const std::string& key, SearchItem& item);
    std::uint32_t descendToLeaf(std::string_view key) const;

    std::vector<InternalNode> internals_;
    std::vector<LeafNode> leaves_;
    std::uint32_t root_ = 0;
    std::uint32_t height_ = 1;
    std::uint32_t entry_count_ = 0;
};

class SearchIndex {
public:
    void rebuild(const GrafoVialCSR& g);

    bool mightContainCadastreCode(std::string_view cod_cat) const;
    std::vector<SearchItem> searchPrefix(std::string_view query,
                                         std::uint8_t kind_mask,
                                         std::size_t limit,
                                         bool has_ref = false,
                                         double ref_lat = 0.0,
                                         double ref_lon = 0.0) const;
    bool centroJiron(std::string_view jiron,
                     double& lat,
                     double& lon,
                     std::uint32_t& edge_count,
                     bool has_ref = false,
                     double ref_lat = 0.0,
                     double ref_lon = 0.0) const;
    SearchStats stats() const;

private:
    BloomFilter exact_bloom_;
    BloomFilter prefix3_bloom_;
    BPlusTree tree_;

    struct JironCentroid {
        double lat = 0.0;
        double lon = 0.0;
        std::uint32_t edge_count = 0;
    };
    struct VocabToken {
        std::string text;
        std::uint32_t char_mask = 0;
        std::vector<std::uint32_t> item_indices;
    };
    static constexpr std::size_t kMaxFuzzyLen = 32;

    std::vector<SearchItem> fuzzySearchDP(const std::vector<std::string>& tokens,
                                          std::uint8_t kind_mask,
                                          std::size_t limit,
                                          bool has_ref = false,
                                          double ref_lat = 0.0,
                                          double ref_lon = 0.0) const;

    std::unordered_map<NameId, JironCentroid> jiron_centroids_;
    std::unordered_map<NameId, std::vector<JironCentroid>> jiron_clusters_;
    std::vector<SearchItem> all_city_pois_;
    std::vector<SearchItem> top_defaults_;
    std::vector<SearchItem> all_items_;
    std::vector<std::string> all_items_norm_;
    std::vector<VocabToken> vocab_by_len_[kMaxFuzzyLen + 1];
    mutable std::uint64_t bloom_rejections_ = 0;
};

}  // namespace routing_core
