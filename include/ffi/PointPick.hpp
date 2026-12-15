#pragma once

#include "camera/Camera.hpp"
#include "data/PointBlockIndex.hpp"

#include <optional>

namespace gs3d::ffi {

// 与视口变换和着色筛选使用同一组参数，查询结果为未抽稀的源点序号。
struct PointPickQuery {
    camera::Mat4 mvp;
    float width;
    float height;
    float screen_x;
    float screen_y;
    float tolerance;
    float height_offset = 0;
    float height_mult = 1;
    bool value_height = false;
    bool value_color = false;
    bool filter = false;
    float color_min = 0;
    float color_range = 1;
    float clip_min = 0;
    float clip_max = 1;
};

[[nodiscard]] std::optional<std::size_t> pick_source_point(
    std::span<const data::Gs3dPoint> points,
    const data::PointBlockIndex& blocks,
    const PointPickQuery& query
);

} // namespace gs3d::ffi
