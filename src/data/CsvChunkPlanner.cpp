#include "data/CsvChunkPlanner.hpp"

#include "data/CsvChunkUtils.hpp"

#include <algorithm>
#include <fstream>
#include <limits>
#include <stdexcept>
#include <thread>

namespace gs3d::data {
namespace {

std::uint32_t resolve_thread_count(
    const CsvChunkPlanConfig& config,
    std::uint64_t data_bytes
) noexcept {
    if (data_bytes < config.min_parallel_file_bytes) {
        return 1;
    }

    if (config.num_threads > 0) {
        return config.num_threads;
    }

    const auto hw = std::thread::hardware_concurrency();
    return std::max<std::uint32_t>(1u, hw);
}

} // namespace

std::vector<CsvByteChunk> CsvChunkPlanner::plan(
    const std::filesystem::path& path,
    const CsvSniffResult& sniff,
    const CsvChunkPlanConfig& config
) {
    std::ifstream file(path, std::ios::binary);
    if (!file.is_open()) {
        throw std::runtime_error(
            "CsvChunkPlanner: failed to open file: " + path.string()
        );
    }

    const auto total_size = file_size(file);
    const auto data_begin = sniff.header_end_offset;
    if (data_begin >= total_size) {
        return {};
    }

    const auto data_bytes = total_size - data_begin;
    const auto worker_count = resolve_thread_count(config, data_bytes);
    if (worker_count <= 1 || data_bytes <= config.target_chunk_bytes) {
        return {
            CsvByteChunk{
                .chunk_id = 0,
                .nominal_begin = data_begin,
                .nominal_end = total_size,
                .aligned_begin = data_begin,
                .aligned_end = total_size,
            }
        };
    }

    const auto chunk_bytes = std::max<std::uint64_t>(
        1,
        config.target_chunk_bytes
    );

    std::vector<CsvByteChunk> chunks;
    auto aligned_begin = data_begin;
    while (aligned_begin < total_size) {
        // 上一块行尾覆盖的所有名义边界都会对齐到同一位置。直接跳到
        // 包含下一行起点的名义块，保留原始块编号和偏移，不重复扫描长行。
        const auto chunk_id = (aligned_begin - data_begin) / chunk_bytes;
        if (chunk_id > std::numeric_limits<std::uint32_t>::max()) {
            throw std::runtime_error("CsvChunkPlanner: chunk id exceeds uint32_t range");
        }
        const auto nominal_begin = data_begin + chunk_id * chunk_bytes;
        const auto nominal_end = nominal_begin +
            std::min(chunk_bytes, total_size - nominal_begin);
        const auto aligned_end = nominal_end == total_size
            ? total_size
            : align_to_next_record_begin(file, nominal_end);
        if (aligned_end < nominal_end || aligned_end > total_size) {
            throw std::runtime_error("CsvChunkPlanner: input changed during planning");
        }

        chunks.push_back({
            .chunk_id = static_cast<std::uint32_t>(chunk_id),
            .nominal_begin = nominal_begin,
            .nominal_end = nominal_end,
            .aligned_begin = aligned_begin,
            .aligned_end = aligned_end
        });
        aligned_begin = aligned_end;
    }

    return chunks;
}

} // namespace gs3d::data
