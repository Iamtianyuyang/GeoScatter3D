#include "data/RegionStats.hpp"

#include "data/Gs3dFormat.hpp"
#include "data/PointBlockIndex.hpp"
#include "data/Gs3dReader.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

namespace gs3d::data {

namespace {

/// 用 Welford 算法按源顺序累计，已有完整极值时可同时分桶。
class RegionStatsAccumulator {
public:
    explicit RegionStatsAccumulator(const RegionRect& rect)
        : x0_(std::min(rect.min_x, rect.max_x)),
          x1_(std::max(rect.min_x, rect.max_x)),
          y0_(std::min(rect.min_y, rect.max_y)),
          y1_(std::max(rect.min_y, rect.max_y)),
          ox_(rect.origin_x), oy_(rect.origin_y) {}

    [[nodiscard]] bool inside(const Gs3dPoint& point) const {
        // 与拾取对外提供的世界坐标逐位对齐，大原点下反减原点会漏掉边界点。
        const double x = ox_ + point.x;
        const double y = oy_ + point.y;
        return x >= x0_ && x <= x1_ && y >= y0_ && y <= y1_ && std::isfinite(point.value);
    }

    [[nodiscard]] bool intersects(const PointBlockBounds& bounds) const {
        return ox_ + bounds.upper.x >= x0_ && ox_ + bounds.lower.x <= x1_ &&
            oy_ + bounds.upper.y >= y0_ && oy_ + bounds.lower.y <= y1_;
    }

    [[nodiscard]] bool contains(const PointBlockBounds& bounds) const {
        return ox_ + bounds.lower.x >= x0_ && ox_ + bounds.upper.x <= x1_ &&
            oy_ + bounds.lower.y >= y0_ && oy_ + bounds.upper.y <= y1_;
    }

    void accumulate_moments(const Gs3dPoint& point) {
        ++count_;
        const double delta = point.value - mean_;
        mean_ += delta / static_cast<double>(count_);
        m2_ += delta * (point.value - mean_);
    }

    void accumulate(const Gs3dPoint& point) {
        accumulate_moments(point);
        value_min_ = std::min(value_min_, point.value);
        value_max_ = std::max(value_max_, point.value);
    }

    void accumulate_all(std::span<const Gs3dPoint> points, const PointBlockBounds& extent,
                        RegionStats& out) {
        // 索引范围来自所有源点。已知最终极值时可在同一趟按原次序计算方差和分桶。
        value_min_ = extent.lower.value;
        value_max_ = extent.upper.value;
        for (const auto& p : points) {
            accumulate_moments(p);
            bin(p, out);
        }
        fill(out);
    }

    [[nodiscard]] bool has_points() const noexcept { return count_ > 0; }

    void bin(const Gs3dPoint& point, RegionStats& out) const {
        const int slot = value_max_ > value_min_
            ? std::clamp(
                  static_cast<int>(
                      (static_cast<double>(point.value) - value_min_) /
                      (static_cast<double>(value_max_) - value_min_) * 5.0
                  ),
                  0, 4
              )
            : 0;
        ++out.histogram[static_cast<std::size_t>(slot)];
    }

    void fill(RegionStats& out) const {
        out.count = count_;
        out.mean = static_cast<float>(mean_);
        out.min = value_min_;
        out.max = value_max_;
        out.std_dev = static_cast<float>(
            std::sqrt(std::max(0.0, m2_ / static_cast<double>(count_)))
        );
    }

private:
    double x0_;
    double x1_;
    double y0_;
    double y1_;
    double ox_;
    double oy_;
    std::uint64_t count_ = 0;
    double mean_ = 0.0;
    double m2_ = 0.0;
    float value_min_ = std::numeric_limits<float>::max();
    float value_max_ = std::numeric_limits<float>::lowest();
};

} // namespace

bool compute_region_stats(
    const std::string& dataset_path, const RegionRect& rect, RegionStats& out
) {
    out = RegionStats{};
    if (dataset_path.empty()) return false;

    RegionStatsAccumulator accumulator(rect);
    try {
        // 两趟扫描：第一趟算均值/方差/最值（Welford），第二趟按 [min,max]
        // 分桶。分桶区间依赖第一趟的结果，因此不能合并成一趟。
        Gs3dReader::visit_points(dataset_path, [&](auto block) {
            for (const auto& point : block) {
                if (accumulator.inside(point)) accumulator.accumulate(point);
            }
            return true;
        });
        if (!accumulator.has_points()) return false;

        Gs3dReader::visit_points(dataset_path, [&](auto block) {
            for (const auto& point : block) {
                if (accumulator.inside(point)) accumulator.bin(point, out);
            }
            return true;
        });

        accumulator.fill(out);
        return true;
    } catch (...) {
        out = RegionStats{};
        return false;
    }
}

bool compute_region_stats(
    std::span<const Gs3dPoint> points, const RegionRect& rect, RegionStats& out,
    const PointBlockIndex* index
) {
    out = RegionStats{};
    RegionStatsAccumulator accumulator(rect);
    const auto* extent = index ? index->extent_for(points) : nullptr;
    if (extent && !accumulator.intersects(*extent)) return false;
    if (extent && accumulator.contains(*extent)) {
        accumulator.accumulate_all(points, *extent, out);
        return true;
    }
    const auto scan = [&](auto consume) {
        const auto visit = [&](std::span<const Gs3dPoint> block, const PointBlockBounds* bounds) {
            // 索引只包含已校验的有限点。完全落在区内的块可以连续累加。
            if (bounds && accumulator.contains(*bounds)) {
                for (const auto& point : block) consume(point);
            } else {
                for (const auto& point : block) {
                    if (accumulator.inside(point)) consume(point);
                }
            }
        };
        if (index) {
            index->visit(points, [&](const auto& b) { return accumulator.intersects(b); }, visit);
        } else {
            visit(points, nullptr);
        }
    };
    scan([&](const auto& point) { accumulator.accumulate(point); });
    if (!accumulator.has_points()) return false;
    scan([&](const auto& point) { accumulator.bin(point, out); });
    accumulator.fill(out);
    return true;
}

} // namespace gs3d::data
