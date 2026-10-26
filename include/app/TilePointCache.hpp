#pragma once

#include "data/Gs3dFormat.hpp"

#include <cstddef>
#include <cstdint>
#include <list>
#include <memory>
#include <mutex>
#include <shared_mutex>
#include <span>
#include <unordered_map>
#include <vector>

namespace gs3d::app {

struct TilePoints {
    std::vector<gs3d::data::Gs3dPoint> points{};
    std::vector<std::uint32_t> point_ids{};

    [[nodiscard]]
    std::size_t size() const noexcept {
        return points.size();
    }

    [[nodiscard]]
    bool empty() const noexcept {
        return points.empty();
    }
};

using SharedTilePoints = std::shared_ptr<const TilePoints>;

struct TilePointCacheStats {
    std::uint64_t max_bytes = 0;
    std::uint64_t resident_bytes = 0;
    std::size_t tile_count = 0;
    std::uint64_t hits = 0;
    std::uint64_t misses = 0;
    std::uint64_t evictions = 0;
};

class TilePointCache {
public:
    explicit TilePointCache(std::uint64_t max_bytes);

    [[nodiscard]]
    SharedTilePoints get(std::uint64_t tile_id);

    // Read-only lookup (no LRU update). Safe to call concurrently with other
    // readers. Use when the caller only needs the data, not LRU recency.
    [[nodiscard]]
    SharedTilePoints find(std::uint64_t tile_id) const;

    void put(
        std::uint64_t tile_id,
        SharedTilePoints points
    );

    // Admit speculative/stale data only when unused capacity is available.
    // The entry is inserted at the cold end of the LRU and never evicts an
    // existing hot tile. Returns true when the tile is cached (or already
    // present), false when it is invalid or there is insufficient space.
    [[nodiscard]]
    bool put_if_space(
        std::uint64_t tile_id,
        SharedTilePoints points
    );

    void clear() noexcept;

    [[nodiscard]]
    TilePointCacheStats stats() const noexcept;

private:
    struct Entry {
        SharedTilePoints points;
        std::uint64_t bytes = 0;
        std::list<std::uint64_t>::iterator lru_position;
    };

    void erase_entry(
        std::unordered_map<std::uint64_t, Entry>::iterator entry
    ) noexcept;

    const std::uint64_t max_bytes_;
    std::uint64_t resident_bytes_ = 0;
    std::uint64_t hits_ = 0;
    std::uint64_t misses_ = 0;
    std::uint64_t evictions_ = 0;
    std::list<std::uint64_t> lru_;
    std::unordered_map<std::uint64_t, Entry> entries_;
    mutable std::shared_mutex mutex_;
};


/*
 * 瓦片流式提交面的三个活类型 / 两个入口。
 *
 * 它们原本声明在 include/app/ViewerAppTileStreaming.hpp 里，和已随前端迁移
 * 到 Flutter 而删除的 `TileStreamingSystem` 挤在一起。真正在编译的只有这部分
 * （src/app/session/TileLoadCommit.cpp 与 tests/TileStreamingTests 用它们），
 * 所以搬进本头；viewer 头随之整体删除。
 */

/*
 * 单 tile 磁盘加载结果：tile ID + 已加载的点数据（不携带缓存状态）。
 * 后台 lambda 填充，主线程通过 commit_streaming_tile_load_result 验证后
 * 提交到 point_cache。
 */
struct LoadedTilePoints {
    std::uint64_t tile_id = 0;
    SharedTilePoints points;
};

/*
 * commit_streaming_tile_load_result 的返回统计。
 */
struct TileLoadCommitStats {
    std::size_t accepted = 0;
    std::size_t stale_retained = 0;
    std::size_t stale_discarded = 0;
    std::size_t already_cached = 0;
    std::size_t invalid = 0;
};

inline std::vector<std::uint64_t> build_gpu_required_tile_ids(
    const std::vector<std::uint64_t>& sorted_candidates,
    std::uint32_t resident_tile_budget
) {
    (void)resident_tile_budget;
    return sorted_candidates;
}

TileLoadCommitStats commit_streaming_tile_load_result(
    TilePointCache& cache,
    std::span<const LoadedTilePoints> loaded_tiles,
    std::span<const std::uint64_t> current_required_tile_ids
);

} // namespace gs3d::app
