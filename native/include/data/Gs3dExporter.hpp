#pragma once

#include "data/Gs3dFormat.hpp"

#include <cstdint>
#include <filesystem>
#include <ostream>
#include <vector>
#include <string>

namespace gs3d::data {

struct Gs3dExportResult {
    bool success = false;
    std::uint64_t point_count = 0;
    std::string error;
};

// 从原始 GS3D v2 数据文件全量导出点数据。该函数不依赖渲染缓存、LOD 或
// 当前可见瓦片，因此输出点数始终以源文件的 header.point_count 为准。
[[nodiscard]] Gs3dExportResult export_gs3d_points(
    const std::filesystem::path& source_path,
    const std::filesystem::path& target_path,
    const std::string& format
);

/*
 * 数值记法。两条导出路径历史上用了不同记法，产物字节并不相同：
 *   General  —— "%g" + max_digits10（预处理/工具路径 export_gs3d_points）
 *   FixedSix —— "%.6f"（内核 dataset.export 路径，fixed + precision(6)）
 * 合并实现时必须保留各自记法，否则导出格式会被静默改变。
 */
enum class Gs3dExportNotation {
    General,
    FixedSix,
};

/*
 * 把点集按行写进任意 ostream（";" 或 " " 分隔，"..." 记法由 notation 决定）。
 *
 * 为什么要抽出来：内核的 export_dataset 与这里的 write_points 曾是两份
 * "逐 float operator<<" 的实现，10M 点导出要 14\u201316s（产物才 200MB 量级）。
 * 共用一份快行写入器既去掉一处重复实现，也让两条路径都受益。
 */
void write_gs3d_point_rows(
    std::ostream& output,
    const std::vector<Gs3dPoint>& points,
    char separator,
    Gs3dExportNotation notation
);

} // namespace gs3d::data
