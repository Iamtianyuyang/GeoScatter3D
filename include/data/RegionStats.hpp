#pragma once

/*
 * 区域统计（数值直方图 + 均值/最值/标准差）。
 *
 * 为什么要提到 data 层：同一套扫描算法原本只存在于 A 组 C-ABI
 * （`gs3d_ffi_calculate_region_stats`，读全局 `g_state`）。引擎侧要暴露
 * `measure.region_stats` 动作时，如果直接复制一遍循环就会出现两份统计语义——
 * 而这正是本项目要消灭的东西。现在两边都调用本函数：
 *   - A 组只做入参/出参的 C 适配；
 *   - 引擎动作只做参数校验与 JSON 包装。
 *
 * 语义要点（与历史 A 组实现完全一致）：
 * - 扫描**完整源文件**，不是预览缓存（预览点数是有界的）；
 * - 只有 x/y 落在矩形内且 value 有限（非 NaN/Inf）的点参与统计；
 * - 矩形边界自动归一化（min/max 反了也能用）；
 * - 标准差为总体标准差（除以 count），不是样本标准差。
 */

#include <array>
#include <cstdint>
#include <span>
#include <string>

namespace gs3d::data {

struct Gs3dPoint;
class PointBlockIndex;

struct RegionRect {
    double min_x = 0.0f;
    double max_x = 0.0f;
    double min_y = 0.0f;
    double max_y = 0.0f;
    // 边界与拾取坐标同系。省略原点时使用局部坐标。
    double origin_x = 0.0;
    double origin_y = 0.0;
};

struct RegionStats {
    std::uint64_t count = 0;
    float mean = 0.0f;
    float min = 0.0f;
    float max = 0.0f;
    float std_dev = 0.0f;
    /// 5 个等宽区间；区间由本次统计的 [min,max] 决定。
    std::array<std::uint64_t, 5> histogram{};
};

/// 统计源文件里矩形内的点。返回 false 表示未统计到任何点或读取失败。
/// 不抛异常：读取失败按"无数据"处理（调用方据此决定错误措辞）。
[[nodiscard]] bool compute_region_stats(
    const std::string& dataset_path,
    const RegionRect& rect,
    RegionStats& out
);

/// 统计内存中一批点（合成/示例数据集没有源文件时使用）。
/// 语义与文件版本一致：矩形归一化、只统计有限 value、总体标准差。
[[nodiscard]] bool compute_region_stats(
    std::span<const Gs3dPoint> points,
    const RegionRect& rect,
    RegionStats& out,
    const PointBlockIndex* index = nullptr
);

} // namespace gs3d::data
