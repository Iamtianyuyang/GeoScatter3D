#include "data/RegionStats.hpp"

#include "data/Gs3dFormat.hpp"
#include "data/PointBlockIndex.hpp"
#include "data/Gs3dReader.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

namespace gs3d::data {

namespace {

/*
 * 两趟统计：第一趟只求极值，第二趟以「极值中点」为位移求离差平方和并分桶。
 *
 * 为什么不再用单趟 Welford：Welford 每点都要做一次除法（delta / count），
 * 而 double 除法与 mean_ 串成一条约 15 拍的依赖链——百万点就是十几毫秒，
 * 是「全范围统计」最大的单项成本，且随点数线性增长、无法被乱序执行掩盖。
 * 拆成显式两趟后，第一趟只有比较，第二趟只有乘加，两者都能四路并行；
 * 位移量取 [min, max] 的中点，离差 |v - mid| ≤ 跨度 / 2，
 * 因此不会像「直接累计 Σx²」那样在大偏移量下发生灾难性相消。
 *
 * 确定性：lane 按访问序号（全局第几个命中点）分配，两条路径命中的子序列
 * 与顺序完全相同，所以分块索引路径与全扫描路径的结果逐位一致。
 */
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

    /// 第一趟：只累计计数与极值（位移量依赖最终极值，此处还不能求离差）。
    void accumulate(const Gs3dPoint& point) {
        ++count_;
        value_min_ = std::min(value_min_, point.value);
        value_max_ = std::max(value_max_, point.value);
    }

    /// 极值全部已知（全范围统计）时直接进入第二趟，省掉第一趟整份遍历。
    void seed_extent(const PointBlockBounds& extent) {
        value_min_ = extent.lower.value;
        value_max_ = extent.upper.value;
        prepare_second_pass();
    }

    /// 第一趟结束后调用：固定位移量与直方图刻度。
    void prepare_second_pass() {
        deviations_ = 0;
        shift_ = 0.5 * (static_cast<double>(value_min_) +
                        static_cast<double>(value_max_));
        bin_scale_ = value_max_ > value_min_
            ? 5.0 / (static_cast<double>(value_max_) -
                     static_cast<double>(value_min_))
            : 0.0;
    }

    /// 第二趟：离差平方和 + 直方图分桶。
    void accumulate_deviation(const Gs3dPoint& point, RegionStats& out) {
        const double deviation = static_cast<double>(point.value) - shift_;
        const auto lane = static_cast<std::size_t>(deviations_ & 3u);
        deviation_sum_[lane] += deviation;
        deviation_sq_[lane] += deviation * deviation;
        ++deviations_;
        bin(static_cast<double>(point.value), out);
    }

    /// 全范围统计：极值来自索引，一趟即可完成离差平方和与分桶。
    void accumulate_all(std::span<const Gs3dPoint> points, RegionStats& out) {
        for (const auto& point : points) {
            ++count_;
            accumulate_deviation(point, out);
        }
    }

    [[nodiscard]] bool has_points() const noexcept { return count_ > 0; }

    void bin(double value, RegionStats& out) const {
        const int slot = bin_scale_ > 0.0
            ? std::clamp(static_cast<int>((value - value_min_) * bin_scale_), 0, 4)
            : 0;
        ++out.histogram[static_cast<std::size_t>(slot)];
    }

    void fill(RegionStats& out) const {
        const double count = static_cast<double>(count_);
        const double shifted_mean =
            ((deviation_sum_[0] + deviation_sum_[1]) +
             (deviation_sum_[2] + deviation_sum_[3])) /
            count;
        const double shifted_sq =
            (deviation_sq_[0] + deviation_sq_[1]) +
            (deviation_sq_[2] + deviation_sq_[3]);
        const double variance = std::max(
            0.0, shifted_sq / count - shifted_mean * shifted_mean
        );
        out.count = count_;
        out.mean = static_cast<float>(shift_ + shifted_mean);
        out.min = value_min_;
        out.max = value_max_;
        out.std_dev = static_cast<float>(std::sqrt(variance));
    }

private:
    double x0_;
    double x1_;
    double y0_;
    double y1_;
    double ox_;
    double oy_;
    std::uint64_t count_ = 0;
    /// 第二趟的访问序号（只用于分配并行 lane，不影响语义）。
    std::uint64_t deviations_ = 0;
    double shift_ = 0.0;
    double bin_scale_ = 0.0;
    std::array<double, 4> deviation_sum_{};
    std::array<double, 4> deviation_sq_{};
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
        // 两趟扫描：第一趟求极值，第二趟按 [min,max] 求离差平方和并分桶。
        // 分桶区间依赖第一趟的结果，因此不能合并成一趟。
        Gs3dReader::visit_points(dataset_path, [&](auto block) {
            for (const auto& point : block) {
                if (accumulator.inside(point)) accumulator.accumulate(point);
            }
            return true;
        });
        if (!accumulator.has_points()) return false;

        accumulator.prepare_second_pass();
        Gs3dReader::visit_points(dataset_path, [&](auto block) {
            for (const auto& point : block) {
                if (accumulator.inside(point)) {
                    accumulator.accumulate_deviation(point, out);
                }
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
        accumulator.seed_extent(*extent);
        accumulator.accumulate_all(points, out);
        accumulator.fill(out);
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
    accumulator.prepare_second_pass();
    scan([&](const auto& point) { accumulator.accumulate_deviation(point, out); });
    accumulator.fill(out);
    return true;
}

} // namespace gs3d::data
