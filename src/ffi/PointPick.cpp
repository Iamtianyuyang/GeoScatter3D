#include "ffi/PointPick.hpp"

#include "camera/MouseRay.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

namespace gs3d::ffi {
namespace {

struct Range {
    float lo;
    float hi;

    [[nodiscard]] bool finite() const noexcept {
        return std::isfinite(lo) && std::isfinite(hi);
    }
};

// 对投影矩阵的一行作区间运算。外扩浮点乘加误差，宁可多算候选，也不丢掉边界点。
Range clip_range(const float* row, const data::PointBlockBounds& b, float z0, float z1) {
    const auto x = std::minmax({row[0] * b.lower.x, row[0] * b.upper.x});
    const auto y = std::minmax({row[4] * b.lower.y, row[4] * b.upper.y});
    const auto z = std::minmax({row[8] * z0, row[8] * z1});
    const float magnitude = std::max(-x.first, x.second) + std::max(-y.first, y.second) +
        std::max(-z.first, z.second) + std::abs(row[12]);
    const float error = 16.0f * std::numeric_limits<float>::epsilon() * magnitude +
        16.0f * std::numeric_limits<float>::min();
    return {x.first + y.first + z.first + row[12] - error,
            x.second + y.second + z.second + row[12] + error};
}

// 整块位于相机前方时，只有投影区间与容差圆完全分离才剔除。
float distance_to_range(Range clip, Range w, float size, float cursor) {
    if (!clip.finite()) return 0;
    const float lo = clip.lo / (clip.lo < 0 ? w.lo : w.hi);
    const float hi = clip.hi / (clip.hi < 0 ? w.hi : w.lo);
    const float start = (lo + 1.0f) * 0.5f * size;
    const float end = (hi + 1.0f) * 0.5f * size;
    return std::max({0.0f, start - cursor, cursor - end});
}

bool intersects(const data::PointBlockBounds& b, const PointPickQuery& q, float tolerance_sq) {
    const float z0 = q.height_offset + (q.value_height ? b.lower.value : b.lower.z) * q.height_mult;
    const float z1 = q.height_offset + (q.value_height ? b.upper.value : b.upper.z) * q.height_mult;
    if (!std::isfinite(z0) || !std::isfinite(z1)) return true;
    const auto* m = q.mvp.data();
    const auto w = clip_range(m + 3, b, z0, z1);
    // 跨过相机平面或投影溢出的块交回原逐点判据。
    if (!w.finite()) return true;
    if (w.hi <= 0) return false;
    if (w.lo <= 0) return true;
    const auto dx = distance_to_range(clip_range(m, b, z0, z1), w, q.width, q.screen_x);
    if (dx * dx > tolerance_sq) return false;
    const auto dy = distance_to_range(clip_range(m + 1, b, z0, z1), w, q.height, q.screen_y);
    return dx * dx + dy * dy <= tolerance_sq;
}

} // namespace

std::optional<std::size_t> pick_source_point(
    std::span<const data::Gs3dPoint> points, const data::PointBlockIndex& blocks,
    const PointPickQuery& q
) {
    const float tolerance = q.tolerance > 0 ? q.tolerance : 20.0f;
    const float tolerance_sq = tolerance * tolerance;
    // 大半径下浮点加一可能原值不变，首次命中圆周时也必须接收。
    float best_sq = std::numeric_limits<float>::infinity();
    std::optional<std::size_t> best;
    const auto visit = [&](std::span<const data::Gs3dPoint> candidates, const data::PointBlockBounds*) {
        for (const auto& p : candidates) {
            if (q.filter) {
                const float color = q.value_color ? p.value : p.z;
                const float normalized = (color - q.color_min) / q.color_range;
                if (normalized < q.clip_min || normalized > q.clip_max) continue;
            }
            const float z = q.height_offset + (q.value_height ? p.value : p.z) * q.height_mult;
            const auto sp = camera::MouseRay::world_to_screen(q.mvp, p.x, p.y, z, q.width, q.height);
            if (!sp) continue;
            const float dx = sp->x - q.screen_x;
            const float dy = sp->y - q.screen_y;
            const float dsq = dx * dx + dy * dy;
            if (dsq <= tolerance_sq && dsq < best_sq) {
                best_sq = dsq;
                best = static_cast<std::size_t>(&p - points.data());
                if (dsq == 0) return;
            }
        }
    };
    blocks.visit(points, [&](const auto& b) {
        return best_sq != 0 && intersects(b, q, std::min(tolerance_sq, best_sq));
    }, visit);
    return best;
}

} // namespace gs3d::ffi
