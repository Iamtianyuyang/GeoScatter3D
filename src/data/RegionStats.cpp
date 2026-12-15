#include "data/RegionStats.hpp"

#include "data/Gs3dFormat.hpp"
#include "data/Gs3dReader.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

namespace gs3d::data {

namespace {

/// 两遍扫描的共用累加器：第一遍 accumulate()，第二遍按最终 [min,max] 分桶。
class RegionStatsAccumulator {
public:
    explicit RegionStatsAccumulator(const RegionRect& rect)
        : x0_(std::min(rect.min_x, rect.max_x)),
          x1_(std::max(rect.min_x, rect.max_x)),
          y0_(std::min(rect.min_y, rect.max_y)),
          y1_(std::max(rect.min_y, rect.max_y)) {}

    [[nodiscard]] bool inside(const Gs3dPoint& point) const {
        return point.x >= x0_ && point.x <= x1_ && point.y >= y0_ &&
            point.y <= y1_ && std::isfinite(point.value);
    }

    void accumulate(const Gs3dPoint& point) {
        ++count_;
        const double delta = point.value - mean_;
        mean_ += delta / static_cast<double>(count_);
        m2_ += delta * (point.value - mean_);
        value_min_ = std::min(value_min_, point.value);
        value_max_ = std::max(value_max_, point.value);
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
    std::span<const Gs3dPoint> points, const RegionRect& rect, RegionStats& out
) {
    out = RegionStats{};
    RegionStatsAccumulator accumulator(rect);
    for (const auto& point : points) {
        if (accumulator.inside(point)) accumulator.accumulate(point);
    }
    if (!accumulator.has_points()) return false;
    for (const auto& point : points) {
        if (accumulator.inside(point)) accumulator.bin(point, out);
    }
    accumulator.fill(out);
    return true;
}

} // namespace gs3d::data
