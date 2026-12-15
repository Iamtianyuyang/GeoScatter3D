#include "preprocess/CsvToGs3dConverter.hpp"
#include "util/Log.hpp"

#include "data/CsvChunkPlanner.hpp"
#include "data/CsvChunkReader.hpp"
#include "data/CsvSniffer.hpp"
#include "data/Gs3dFormat.hpp"
#include "util/Stopwatch.hpp"

#include <algorithm>
#include <atomic>
#include <filesystem>
#include <fstream>
#include <future>
#include <numeric>
#include <span>
#include <stdexcept>
#include <system_error>
#include <thread>
#include <vector>

namespace gs3d::preprocess {

namespace {

using gs3d::data::StatisticsResult;
using gs3d::data::Gs3dDataset;
using gs3d::data::Gs3dFormat;
using gs3d::data::Gs3dHeader;
using gs3d::data::Gs3dPoint;

std::size_t resolve_thread_count(
    std::uint32_t requested_threads,
    std::size_t chunk_count
) noexcept {
    if (chunk_count <= 1) return 1;
    if (requested_threads != 0) {
        return std::min<std::size_t>(requested_threads, chunk_count);
    }
#if defined(__ANDROID__)
    constexpr unsigned kMaxWorkers = 3;
#else
    constexpr unsigned kMaxWorkers = 12;
#endif
    const auto hw = std::thread::hardware_concurrency();
    return std::min<std::size_t>(chunk_count, std::clamp(hw, 1u, kMaxWorkers));
}

// 调用线程负责一个工作槽，每个槽依次领取多个块。异常时停止派发并等待
// 所有工作线程，确保它们引用的统计数组和最终点缓冲仍然存活。
template <typename Function>
void for_each_chunk(std::size_t count, std::size_t workers, const Function& process) {
    if (workers <= 1) {
        for (std::size_t i = 0; i < count; ++i) process(i);
        return;
    }

    std::atomic<std::size_t> next{0};
    const auto run = [&] {
        for (;;) {
            const auto index = next.fetch_add(1, std::memory_order_relaxed);
            if (index >= count) return;
            try {
                process(index);
            } catch (...) {
                next.store(count, std::memory_order_relaxed);
                throw;
            }
        }
    };

    std::vector<std::future<void>> futures;
    futures.reserve(workers - 1);
    try {
        for (std::size_t i = 1; i < workers; ++i) {
            try {
                futures.push_back(std::async(std::launch::async, run));
            } catch (const std::system_error&) {
                // 线程资源紧张时，已启动的槽与调用线程仍可完成剩余块。
                break;
            }
        }
        run();
        for (auto& future : futures) future.get();
    } catch (...) {
        next.store(count, std::memory_order_relaxed);
        for (auto& future : futures) {
            if (future.valid()) future.wait();
        }
        throw;
    }
}

[[nodiscard]]
double million_points_per_second(
    std::uint64_t point_count,
    double seconds
) noexcept {
    return seconds > 0.0
        ? static_cast<double>(point_count) / seconds / 1'000'000.0
        : 0.0;
}

[[nodiscard]]
double mebibytes_per_second(
    std::uint64_t byte_count,
    double seconds
) noexcept {
    return seconds > 0.0
        ? static_cast<double>(byte_count) / seconds / (1024.0 * 1024.0)
        : 0.0;
}

void merge_bounds(
    StatisticsResult& out,
    const gs3d::data::CsvChunkStatsResult& chunk
) {
    if (chunk.empty) return;
    if (out.empty) {
        out.xmin = chunk.xmin;
        out.xmax = chunk.xmax;
        out.ymin = chunk.ymin;
        out.ymax = chunk.ymax;
        out.zmin = chunk.zmin;
        out.zmax = chunk.zmax;
        out.value_min = chunk.value_min;
        out.value_max = chunk.value_max;
        out.empty = false;
        return;
    }

    out.xmin = std::min(out.xmin, chunk.xmin);
    out.xmax = std::max(out.xmax, chunk.xmax);
    out.ymin = std::min(out.ymin, chunk.ymin);
    out.ymax = std::max(out.ymax, chunk.ymax);
    out.zmin = std::min(out.zmin, chunk.zmin);
    out.zmax = std::max(out.zmax, chunk.zmax);
    out.value_min = std::min(out.value_min, chunk.value_min);
    out.value_max = std::max(out.value_max, chunk.value_max);
}

[[nodiscard]]
Gs3dHeader build_header(const StatisticsResult& stats) {
    auto header = Gs3dFormat::create_empty_header();
    header.point_count = stats.point_count;
    header.point_data_offset = gs3d::data::GS3D_HEADER_V2_SIZE;
    header.origin_x = stats.origin_x;
    header.origin_y = stats.origin_y;
    header.origin_z = stats.origin_z;

    const gs3d::data::CsvRawPoint low{stats.xmin, stats.ymin, stats.zmin, stats.value_min};
    const gs3d::data::CsvRawPoint high{stats.xmax, stats.ymax, stats.zmax, stats.value_max};
    const auto local_min = low.rebased(stats);
    const auto local_max = high.rebased(stats);
    header.bbox_min_x = local_min.x;
    header.bbox_min_y = local_min.y;
    header.bbox_min_z = local_min.z;
    header.bbox_max_x = local_max.x;
    header.bbox_max_y = local_max.y;
    header.bbox_max_z = local_max.z;
    header.value_min = stats.value_min;
    header.value_max = stats.value_max;
    return header;
}

void write_gs3d(
    const std::filesystem::path& path,
    const Gs3dHeader& header,
    const std::vector<Gs3dPoint>& points
) {
    const auto parent = path.parent_path();
    if (!parent.empty()) {
        std::error_code ec;
        std::filesystem::create_directories(parent, ec);
        if (ec) {
            throw std::runtime_error(
                "CsvToGs3dConverter: failed to create directory: " +
                parent.string()
            );
        }
    }

    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    if (!out.is_open()) {
        throw std::runtime_error(
            "CsvToGs3dConverter: failed to open output file: " + path.string()
        );
    }

    if (!Gs3dFormat::write_header(out, header)) {
        throw std::runtime_error(
            "CsvToGs3dConverter: failed to write .gs3d header"
        );
    }

    if (!Gs3dFormat::write_points(out, points)) {
        throw std::runtime_error(
            "CsvToGs3dConverter: failed to write .gs3d point data"
        );
    }

    out.flush();
    if (!out.good()) {
        throw std::runtime_error(
            "CsvToGs3dConverter: failed to flush output file"
        );
    }
}

} // namespace

CsvToGs3dConverter::CsvToGs3dConverter(
    gs3d::data::CsvReadConfig config,
    gs3d::data::CsvChunkPlanConfig chunk_plan_config
)
    : config_(std::move(config))
    , chunk_plan_config_(std::move(chunk_plan_config))
{
}

Gs3dDataset CsvToGs3dConverter::load(const std::filesystem::path& path) const {
    return convert_impl(path, {}).second;
}

std::pair<CsvConvertResult, Gs3dDataset> CsvToGs3dConverter::convert(
    const std::filesystem::path& csv_path,
    const std::filesystem::path& gs3d_path
) const {
    if (gs3d_path.empty()) throw std::invalid_argument("GS3D 输出路径不能为空");
    return convert_impl(csv_path, gs3d_path);
}

std::pair<CsvConvertResult, Gs3dDataset> CsvToGs3dConverter::convert_impl(
    const std::filesystem::path& csv_path,
    const std::filesystem::path& gs3d_path
) const {
    const auto sniff = gs3d::data::CsvSniffer(config_).sniff(csv_path);
    const auto& schema = sniff.resolved_schema;
    if (gs3d_path.empty() && (sniff.header_fields.size() < 3 || schema.z_col == schema.x_col ||
        schema.z_col == schema.y_col)) {
        throw std::runtime_error("请检查表头，至少需要 X、Y 和高程三列");
    }

    const auto chunks = gs3d::data::CsvChunkPlanner::plan(csv_path, sniff, chunk_plan_config_);
    const auto workers = resolve_thread_count(chunk_plan_config_.num_threads, chunks.size());
    if (workers > 1) {
        gs3d::util::log::info() << "[CSV] parallel convert: chunks=" << chunks.size()
                               << ", threads=" << workers << '\n';
    }

    // 只为单块小文件保留原始双精度坐标。密集短行超出额度后改走两遍读取。
    constexpr std::size_t kCachePoints = (2 * 1024 * 1024) / sizeof(gs3d::data::CsvRawPoint);
    const bool cache = chunks.size() == 1 &&
        chunks.front().aligned_end - chunks.front().aligned_begin <= 4ull * 1024 * 1024;
    const gs3d::data::CsvChunkReader reader(config_, {.max_error_records = 0});
    gs3d::util::Stopwatch stats_timer;
    std::vector<gs3d::data::CsvChunkBufferedPointResult> results(chunks.size());
    for_each_chunk(chunks.size(), workers, [&](std::size_t i) {
        results[i] = reader.parse_chunk_buffered_points(
            csv_path, sniff, chunks[i], cache ? kCachePoints : 0
        );
    });

    // 对齐到行尾时可能跳过整个名义块，按任务顺序计算偏移，不能用块编号作下标。
    StatisticsResult stats;
    std::vector<Gs3dPoint> points;
    std::vector<std::size_t> offsets(chunks.size());
    for (std::size_t i = 0; i < results.size(); ++i) {
        const auto& result = results[i];
        if (result.valid_records > points.max_size() - stats.point_count) {
            throw std::runtime_error("CsvToGs3dConverter: point count exceeds addressable memory");
        }
        offsets[i] = static_cast<std::size_t>(stats.point_count);
        stats.point_count += result.valid_records;
        stats.invalid_records += result.invalid_records;
        merge_bounds(stats, result);
    }
    if (stats.empty || stats.point_count == 0) {
        throw std::runtime_error(
            "CsvToGs3dConverter: no valid point records found in " + csv_path.string()
        );
    }
    if (gs3d_path.empty() && stats.invalid_records != 0) {
        throw std::runtime_error("存在 " + std::to_string(stats.invalid_records) +
                                 " 行无效点，请修正后重新打开");
    }
    stats.origin_x = std::midpoint(stats.xmin, stats.xmax);
    stats.origin_y = std::midpoint(stats.ymin, stats.ymax);
    stats.origin_z = std::midpoint(stats.zmin, stats.zmax);
    const auto header = build_header(stats);
    if (!Gs3dFormat::is_valid_header(header)) {
        throw std::runtime_error(
            "CsvToGs3dConverter: invalid header: " + Gs3dFormat::describe_header_error(header)
        );
    }
    const double stats_seconds = stats_timer.elapsed_seconds();

    gs3d::util::Stopwatch point_timer;
    points.resize(static_cast<std::size_t>(stats.point_count));
    for_each_chunk(chunks.size(), workers, [&](std::size_t i) {
        const auto& result = results[i];
        const auto output = std::span<Gs3dPoint>(points).subspan(
            offsets[i], static_cast<std::size_t>(result.valid_records)
        );
        if (!result.points.empty()) {
            std::transform(result.points.begin(), result.points.end(), output.begin(),
                           [&](const auto& point) { return point.rebased(stats); });
            return;
        }
        const auto written = reader.parse_chunk_into_points(
            csv_path, sniff, chunks[i], stats, output
        );
        if (written.valid_records != result.valid_records ||
            written.invalid_records != result.invalid_records) {
            throw std::runtime_error(
                "CsvToGs3dConverter: input changed between statistics and point conversion passes"
            );
        }
    });
    sniff.verify_source(csv_path);
    const double point_seconds = point_timer.elapsed_seconds();

    gs3d::util::Stopwatch write_timer;
    if (!gs3d_path.empty()) write_gs3d(gs3d_path, header, points);
    const double write_seconds = gs3d_path.empty() ? 0.0 : write_timer.elapsed_seconds();
    CsvConvertResult result;
    result.written_points = stats.point_count;
    result.invalid_records = stats.invalid_records;
    result.output_file_size = Gs3dFormat::expected_file_size(header);

    gs3d::util::log::info()
        << "[TIME] csv.stats_seconds = " << stats_seconds << '\n'
        << "[PERF] csv.stats_mpoints_per_second = "
        << million_points_per_second(stats.point_count, stats_seconds) << '\n'
        << "[TIME] csv.point_convert_seconds = " << point_seconds << '\n'
        << "[PERF] csv.point_convert_mpoints_per_second = "
        << million_points_per_second(stats.point_count, point_seconds) << '\n'
        << "[TIME] csv.write_seconds = " << write_seconds << '\n'
        << "[PERF] csv.write_mib_per_second = "
        << mebibytes_per_second(result.output_file_size, write_seconds) << '\n';

    return {result, Gs3dDataset(header, std::move(points), gs3d_path)};
}

} // namespace gs3d::preprocess
