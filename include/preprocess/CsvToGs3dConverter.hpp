#pragma once

#include "data/CsvChunkPlanner.hpp"
#include "data/CsvSniffer.hpp"
#include "data/CsvStreamReader.hpp"
#include "data/Gs3dDataset.hpp"

#include <cstdint>
#include <filesystem>
#include <utility>

namespace gs3d::preprocess {

struct CsvConvertResult {
    std::uint64_t written_points  = 0;
    std::uint64_t invalid_records = 0;
    std::uint64_t output_file_size = 0;
};

// 先计算双精度原点，再重定位坐标。小文件缓存原始点，大文件按块重读。
class CsvToGs3dConverter {
public:
    // 工作台直接打开文本时使用较细的任务粒度，调用方显式传入的规划参数优先。
    explicit CsvToGs3dConverter(
        gs3d::data::CsvReadConfig config = {},
        gs3d::data::CsvChunkPlanConfig chunk_plan_config = {
            .target_chunk_bytes = 2ull * 1024 * 1024,
            .num_threads = 0,
            .min_parallel_file_bytes = 4ull * 1024 * 1024
        }
    );

    // Returns {CsvConvertResult, Gs3dDataset}.
    // The dataset is ready for tile/LOD writing without any further I/O.
    [[nodiscard]]
    std::pair<CsvConvertResult, gs3d::data::Gs3dDataset> convert(
        const std::filesystem::path& csv_path,
        const std::filesystem::path& gs3d_path
    ) const;

    // 直接查看文本时只在内存中构建点集，不在源文件旁写入中间文件。
    [[nodiscard]] gs3d::data::Gs3dDataset load(
        const std::filesystem::path& path) const;

private:
    gs3d::data::CsvReadConfig config_;
    gs3d::data::CsvChunkPlanConfig chunk_plan_config_;

    [[nodiscard]]
    std::pair<CsvConvertResult, gs3d::data::Gs3dDataset> convert_impl(
        const std::filesystem::path& csv_path,
        const std::filesystem::path& gs3d_path
    ) const;
};

} // namespace gs3d::preprocess
