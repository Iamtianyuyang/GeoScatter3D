#include "data/PointBlockIndex.hpp"

#include <cmath>
#include <new>
#include <stdexcept>

namespace gs3d::data {

namespace {

void extend(Gs3dPoint& lo, Gs3dPoint& hi, const Gs3dPoint& p) {
    lo.x = std::min(lo.x, p.x);
    lo.y = std::min(lo.y, p.y);
    lo.z = std::min(lo.z, p.z);
    lo.value = std::min(lo.value, p.value);
    hi.x = std::max(hi.x, p.x);
    hi.y = std::max(hi.y, p.y);
    hi.z = std::max(hi.z, p.z);
    hi.value = std::max(hi.value, p.value);
}

bool needs_grid(std::span<const PointBlockBounds> blocks, const PointBlockBounds& bounds) {
    // 仅在过半的连续块同时覆盖了大部分 X 和 Y 范围时启用，普通扫描线无需额外编号。
    const double w = static_cast<double>(bounds.upper.x) - bounds.lower.x;
    const double h = static_cast<double>(bounds.upper.y) - bounds.lower.y;
    if (w == 0 && h == 0) return false;
    const auto scattered = std::count_if(blocks.begin(), blocks.end(), [&](const auto& b) {
        return static_cast<double>(b.upper.x) - b.lower.x >= w * 0.5 &&
               static_cast<double>(b.upper.y) - b.lower.y >= h * 0.5;
    });
    return static_cast<std::size_t>(scattered) > blocks.size() / 2;
}

} // namespace

PointBlockIndex::Page::Page(
    std::span<const Gs3dPoint> points, const PointBlockBounds& extent,
    std::span<std::uint16_t> keys
) : cells(cells_per_page), offsets(points.size()) {
    const auto scale = [](double lo, double hi) { return hi > lo ? side / (hi - lo) : 0.0; };
    const double min_x = extent.lower.x;
    const double min_y = extent.lower.y;
    const double sx = scale(min_x, extent.upper.x);
    const double sy = scale(min_y, extent.upper.y);

    // 计数排序只移动局部编号。边界取每个单元内的真实值，量化舍入不参与查询。
    std::array<std::uint32_t, cells_per_page> cursor{};
    for (std::size_t i = 0; i < points.size(); ++i) {
        const auto& p = points[i];
        const auto x = std::min(side - 1, static_cast<std::size_t>((p.x - min_x) * sx));
        const auto y = std::min(side - 1, static_cast<std::size_t>((p.y - min_y) * sy));
        const auto key = y * side + x;
        keys[i] = static_cast<std::uint16_t>(key);
        auto& cell = cells[key];
        if (cell.end++ == 0) cell.bounds = {p, p};
        else extend(cell.bounds.lower, cell.bounds.upper, p);
    }
    std::uint32_t total = 0;
    std::size_t used = 0;
    for (std::size_t i = 0; i < cells.size(); ++i) {
        if (cells[i].end == 0) continue;
        cursor[i] = total;
        total += cells[i].end;
        cells[used++] = {cells[i].bounds, total};
    }
    cells.resize(used);
    for (std::size_t i = 0; i < points.size(); ++i) {
        offsets[cursor[keys[i]]++] = static_cast<std::uint16_t>(i);
    }
}

PointBlockIndex::PointBlockIndex(std::span<const Gs3dPoint> points)
    : source_(points.data()), count_(points.size()) {
    const auto source = points;
    // 有限性校验与建索引合并为一次遍历，小点集只校验即可。
    const bool index = count_ > block_size;
    if (index) blocks_.reserve(1 + (count_ - 1) / block_size);
    while (!points.empty()) {
        const auto block = points.first(std::min(block_size, points.size()));
        auto lo = block.front();
        auto hi = lo;
        for (const auto& p : block) {
            if (!std::isfinite(p.x) || !std::isfinite(p.y) ||
                !std::isfinite(p.z) || !std::isfinite(p.value)) {
                throw std::runtime_error("点数据含非有限数值");
            }
            extend(lo, hi, p);
        }
        if (index) {
            if (blocks_.empty()) extent_ = {lo, hi};
            extend(extent_.lower, extent_.upper, lo);
            extend(extent_.lower, extent_.upper, hi);
            blocks_.push_back({lo, hi});
        }
        points = points.subspan(block.size());
    }

    if (count_ < 8192 || !needs_grid(blocks_, extent_)) return;
    try {
        std::vector<std::uint16_t> keys(std::min(page_size, count_));
        std::vector<Page> pages;
        pages.reserve(1 + (count_ - 1) / page_size);
        for (auto tail = source; !tail.empty();) {
            const auto part = tail.first(std::min(page_size, tail.size()));
            pages.emplace_back(part, extent_, keys);
            tail = tail.subspan(part.size());
        }
        pages_ = std::move(pages);
        std::vector<PointBlockBounds>().swap(blocks_);
    } catch (const std::bad_alloc&) {
        // 乱序加速是可选的。保留已完成的连续块索引，允许低内存设备继续打开。
    }
}

} // namespace gs3d::data
