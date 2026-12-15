#pragma once

#include "data/Gs3dFormat.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <cstdint>
#include <cstddef>
#include <span>
#include <vector>

namespace gs3d::data {

struct PointBlockBounds {
    Gs3dPoint lower;
    Gs3dPoint upper;
};

// 空间相邻的源点按每 128 点保留 32 字节边界。乱序点用局部编号定位网格单元。
// 索引只适用不可变点集，不重排、不复制点。
class PointBlockIndex {
public:
    static constexpr std::size_t block_size = 128;
    PointBlockIndex() = default;
    explicit PointBlockIndex(std::span<const Gs3dPoint> points);

    [[nodiscard]] const PointBlockBounds* extent_for(std::span<const Gs3dPoint> points) const {
        return (!blocks_.empty() || !pages_.empty()) && points.size() == count_ && points.data() == source_
            ? &extent_ : nullptr;
    }

    // 排除整块后仍按原始顺序访问，保留拾取等距时的优先级和统计累加顺序。
    // 调用方未建索引或已切换数据时，直接扫描提供的点集。
    template<typename Intersects, typename Visit>
    void visit(std::span<const Gs3dPoint> points, Intersects intersects, Visit consume) const {
        if (!extent_for(points)) {
            if (!points.empty()) consume(points, nullptr);
            return;
        }
        if (!intersects(extent_)) return;
        if (!pages_.empty()) {
            for (const auto& page : pages_) {
                const auto part = points.first(page.offsets.size());
                page.visit(part, intersects, consume);
                points = points.subspan(part.size());
            }
            return;
        }
        std::size_t start = 0;
        for (const auto& bounds : blocks_) {
            if (intersects(bounds)) {
                consume(points.subspan(start, std::min(block_size, points.size() - start)), &bounds);
            }
            start += block_size;
        }
    }

private:
    // 每页至多 65536 点，局部编号可用 16 位。按页查询只需固定的 8 KiB 位图。
    static constexpr std::size_t page_size = 1u << 16;
    static constexpr std::size_t side = 32;
    static constexpr std::size_t cells_per_page = side * side;
    struct Cell {
        PointBlockBounds bounds{};
        std::uint32_t end = 0;
    };
    struct Page {
        std::vector<Cell> cells;
        std::vector<std::uint16_t> offsets;

        Page(std::span<const Gs3dPoint> points, const PointBlockBounds& extent,
             std::span<std::uint16_t> keys);

        template<typename Intersects, typename Visit>
        void visit(std::span<const Gs3dPoint> points, Intersects& intersects, Visit& consume) const {
            // 先判定候选比例。范围过大时，顺序扫描比散读编号更便宜。
            std::array<bool, cells_per_page> selected;
            std::size_t count = 0;
            std::size_t begin = 0;
            for (std::size_t i = 0; i < cells.size(); ++i) {
                const auto& cell = cells[i];
                selected[i] = intersects(cell.bounds);
                if (selected[i]) count += cell.end - begin;
                begin = cell.end;
            }
            if (!count) return;
            if (count > points.size() / 3) {
                consume(points, nullptr);
                return;
            }
            // 单元遍历顺序与源点不同，按位图从低到高取出原始编号。
            std::array<std::uint64_t, page_size / 64> mask{};
            begin = 0;
            for (std::size_t i = 0; i < cells.size(); ++i) {
                const auto end = cells[i].end;
                if (selected[i]) {
                    for (std::size_t j = begin; j < end; ++j) {
                        const auto id = offsets[j];
                        mask[id / 64] |= std::uint64_t{1} << (id % 64);
                    }
                }
                begin = end;
            }
            for (std::size_t i = 0; i < (points.size() + 63) / 64; ++i) {
                for (auto bits = mask[i]; bits; bits &= bits - 1) {
                    const auto id = i * 64 + std::countr_zero(bits);
                    consume(points.subspan(id, 1), nullptr);
                }
            }
        }
    };

    // 地址只用于辨认源数组，不通过它访问数据。释放点集时同时释放索引。
    const Gs3dPoint* source_ = nullptr;
    std::size_t count_ = 0;
    PointBlockBounds extent_{};
    std::vector<PointBlockBounds> blocks_;
    std::vector<Page> pages_;
};

} // namespace gs3d::data
