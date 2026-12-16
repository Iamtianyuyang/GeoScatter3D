/*
 * CPU 侧性能基准（不进入 Vulkan，可在无 GPU 的机器上跑）。
 *
 * 为什么需要它：性能优化必须先有可重复的基线，否则「快了 30%」只能靠回忆。
 * 本工具把数据通路上三段最热的纯 CPU 逻辑拆开计时：
 *   csv    —— 文本解析：读文件 / 切行切字段 / 数字解析 / 完整解析
 *   lod    —— LOD 建链：间距估计 / 体素降采样 / 最小距离抽稀
 *   stats  —— 区域统计：全范围 / 中心 10%
 *
 * 用法（从仓库根目录）：
 *   ./tmp/build-win/src/Release/gs3d_perf_bench.exe --mode all
 *   ./tmp/build-win/src/Release/gs3d_perf_bench.exe --mode csv --rounds 9
 *
 * 数据源：默认在 tmp/perf-bench/surface.csv 生成 1,000,000 点规则地形
 * （含 17 位有效数字，与 Gs3dExporter 的输出同形），已存在则直接复用。
 * 每次运行打印 `key=value` 行，便于脚本比对与存档。
 *
 * 判据说明：绝对毫秒依赖机器，跨机器不可比；**同一机器上的前后对比**才是
 * 判据。改动前后各跑一次，比较对应行的中位数。
 */
#include "data/CsvChunkPlanner.hpp"
#include "data/CsvChunkReader.hpp"
#include "data/CsvNumber.hpp"
#include "data/CsvSniffer.hpp"
#include "data/Gs3dDataset.hpp"
#include "data/PointBlockIndex.hpp"
#include "data/RegionStats.hpp"
#include "ffi/LodBuilder.hpp"
#include "preprocess/CsvToGs3dConverter.hpp"

#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <random>
#include <string>
#include <string_view>
#include <vector>

namespace {

using Clock = std::chrono::steady_clock;
using gs3d::data::Gs3dPoint;

constexpr int kGrid = 1000;  // 1,000,000 点
constexpr int kDefaultRounds = 5;

double ms_since(Clock::time_point started) {
    return std::chrono::duration<double, std::milli>(Clock::now() - started).count();
}

double median_of(std::vector<double> values) {
    if (values.empty()) return 0.0;
    std::sort(values.begin(), values.end());
    return values[values.size() / 2];
}

double min_of(const std::vector<double>& values) {
    return values.empty() ? 0.0 : *std::min_element(values.begin(), values.end());
}

void print_summary(const char* name, const std::vector<double>& samples) {
    std::printf("%s median=%.3f min=%.3f n=%zu\n", name, median_of(samples),
                min_of(samples), samples.size());
}

/// 与 Gs3dExporter 同形的全精度 CSV：固定种子、规则栅格、17 位有效数字。
void write_fixture(const std::filesystem::path& path) {
    std::error_code ec;
    std::filesystem::create_directories(path.parent_path(), ec);
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    out << "x,y,z,value\n";
    std::string buffer;
    buffer.reserve(1u << 22);
    char line[192];
    for (int i = 0; i < kGrid; ++i) {
        for (int j = 0; j < kGrid; ++j) {
            const double x = 500000.25 + static_cast<double>(i);
            const double y = 4000000.75 + static_cast<double>(j);
            const double z =
                120.0 + 3.0 * std::sin(0.05 * i) * std::cos(0.04 * j);
            const int n = std::snprintf(
                line, sizeof(line), "%.17g,%.17g,%.17g,%.17g\n", x, y, z, z);
            buffer.append(line, static_cast<std::size_t>(n));
            if (buffer.size() > (1u << 21)) {
                out.write(buffer.data(), static_cast<std::streamsize>(buffer.size()));
                buffer.clear();
            }
        }
    }
    out.write(buffer.data(), static_cast<std::streamsize>(buffer.size()));
    out.close();
}

// ── csv：把解析拆成「读 / 切 / 解数字」三段 ────────────────────────────
void bench_csv(const std::filesystem::path& csv, int rounds) {
    const auto bytes = std::filesystem::file_size(csv);
    gs3d::data::CsvSniffer sniffer;
    const auto sniff = sniffer.sniff(csv);
    gs3d::data::CsvChunkPlanConfig plan;
    plan.num_threads = 1;  // 单线程：看每核吞吐，去掉并行调度噪声
    plan.min_parallel_file_bytes = 0;
    const auto chunks = gs3d::data::CsvChunkPlanner::plan(csv, sniff, plan);
    std::printf("csv bytes=%llu chunks=%zu\n",
                static_cast<unsigned long long>(bytes), chunks.size());

    std::vector<double> read_ms;
    std::vector<double> scan_ms;
    std::vector<double> numbers_ms;
    std::vector<double> full_ms;
    std::uint64_t records = 0;

    for (int round = 0; round < rounds; ++round) {
        // A：只读文件（256 KiB 块，与 for_each_chunk_line 同参数）
        {
            const auto started = Clock::now();
            std::vector<char> buffer(256 * 1024);
            for (const auto& chunk : chunks) {
                std::ifstream file(csv, std::ios::binary);
                file.seekg(static_cast<std::streamoff>(chunk.aligned_begin));
                auto remaining = chunk.aligned_end - chunk.aligned_begin;
                while (remaining > 0) {
                    const auto count = static_cast<std::streamsize>(
                        std::min<std::uint64_t>(remaining, buffer.size()));
                    file.read(buffer.data(), count);
                    remaining -= static_cast<std::uint64_t>(count);
                }
            }
            read_ms.push_back(ms_since(started));
        }
        // B：切行 + 切字段（不做数字解析）
        {
            const auto started = Clock::now();
            std::vector<char> buffer(256 * 1024);
            std::size_t lines = 0;
            for (const auto& chunk : chunks) {
                std::ifstream file(csv, std::ios::binary);
                file.seekg(static_cast<std::streamoff>(chunk.aligned_begin));
                auto remaining = chunk.aligned_end - chunk.aligned_begin;
                while (remaining > 0) {
                    const auto count = static_cast<std::streamsize>(
                        std::min<std::uint64_t>(remaining, buffer.size()));
                    file.read(buffer.data(), count);
                    remaining -= static_cast<std::uint64_t>(count);
                    std::string_view view(buffer.data(), static_cast<std::size_t>(count));
                    while (!view.empty()) {
                        const auto nl = view.find('\n');
                        std::string_view rest = view.substr(0, nl);
                        ++lines;
                        for (int k = 0; k < 4; ++k) {
                            const auto comma = rest.find(',');
                            if (comma == std::string_view::npos) break;
                            rest.remove_prefix(comma + 1);
                        }
                        if (nl == std::string_view::npos) break;
                        view.remove_prefix(nl + 1);
                    }
                }
            }
            scan_ms.push_back(ms_since(started));
        }
        // C：4 次数字解析（同一批字面量，代表解析器的稳定吞吐）
        {
            constexpr std::array<std::string_view, 4> kFields{
                "500000.25", "4000000.75", "120.125", "120.125"};
            const auto started = Clock::now();
            double sink = 0.0;
            for (int i = 0; i < kGrid * kGrid; ++i) {
                double v[4]{};
                for (int k = 0; k < 4; ++k) {
                    gs3d::data::parse_csv_number(kFields[k], v[k]);
                }
                sink += v[0] + v[1] + v[2] + v[3];
            }
            if (sink < 0.0) std::printf(" ");
            numbers_ms.push_back(ms_since(started));
        }
        // D：完整解析（统计模式，不保留点）
        {
            gs3d::data::CsvChunkReader reader({}, {.max_error_records = 0});
            const auto started = Clock::now();
            std::uint64_t valid = 0;
            for (const auto& chunk : chunks) {
                valid +=
                    reader.parse_chunk_buffered_points(csv, sniff, chunk, 0).valid_records;
            }
            full_ms.push_back(ms_since(started));
            records = valid;
        }
    }

    print_summary("csv.read_ms", read_ms);
    print_summary("csv.scan_split_ms", scan_ms);
    print_summary("csv.numbers_ms", numbers_ms);
    print_summary("csv.full_parse_ms", full_ms);
    const double full = median_of(full_ms);
    std::printf("csv.records=%llu csv.mpoints_per_second=%.2f\n",
                static_cast<unsigned long long>(records),
                full > 0.0 ? static_cast<double>(records) / 1e3 / full : 0.0);
}

// ── lod：建链拆成「间距 / 降采样 / 抽稀」──────────────────────────────
std::vector<Gs3dPoint> make_surface() {
    std::mt19937 rng(20260101u);
    std::uniform_real_distribution<float> jitter(-0.35f, 0.35f);
    std::vector<Gs3dPoint> points;
    points.reserve(static_cast<std::size_t>(kGrid) * kGrid);
    for (int i = 0; i < kGrid; ++i) {
        for (int j = 0; j < kGrid; ++j) {
            const float x = 500000.0f + static_cast<float>(i) + jitter(rng);
            const float y = 4000000.0f + static_cast<float>(j) + jitter(rng);
            const float z = 120.0f +
                3.0f * std::sin(0.05f * static_cast<float>(i)) *
                    std::cos(0.04f * static_cast<float>(j));
            points.push_back({x, y, z, z});
        }
    }
    return points;
}

void bench_lod(int rounds) {
    const auto points = make_surface();
    std::vector<double> build_ms;
    std::vector<std::size_t> level_counts;
    for (int round = 0; round < rounds; ++round) {
        gs3d::ffi::LodBuildConfig config;
        config.min_points = 150000;
        const auto started = Clock::now();
        const auto chain = gs3d::ffi::LodBuilder::build(points, config);
        build_ms.push_back(ms_since(started));
        level_counts.clear();
        for (const auto& level : chain.levels) {
            level_counts.push_back(level.points.size());
        }
    }
    print_summary("lod.build_ms", build_ms);
    std::printf("lod.points=%zu lod.levels=", points.size());
    for (std::size_t i = 0; i < level_counts.size(); ++i) {
        std::printf("%s%zu", i == 0 ? "" : ",", level_counts[i]);
    }
    std::printf("\n");
}

// ── stats：区域统计 ────────────────────────────────────────────────────
void bench_stats(int rounds) {
    const auto points = make_surface();
    const gs3d::data::PointBlockIndex blocks(points);

    gs3d::data::RegionRect full{};
    full.min_x = -1e30;
    full.max_x = 1e30;
    full.min_y = -1e30;
    full.max_y = 1e30;
    std::vector<double> full_ms;
    gs3d::data::RegionStats full_out{};
    for (int round = 0; round < rounds; ++round) {
        const auto started = Clock::now();
        (void)gs3d::data::compute_region_stats(points, full, full_out, &blocks);
        full_ms.push_back(ms_since(started));
    }

    float min_x = 1e30f, max_x = -1e30f, min_y = 1e30f, max_y = -1e30f;
    for (const auto& point : points) {
        min_x = std::min(min_x, point.x);
        max_x = std::max(max_x, point.x);
        min_y = std::min(min_y, point.y);
        max_y = std::max(max_y, point.y);
    }
    const gs3d::data::RegionRect center{
        min_x + 0.45f * (max_x - min_x), min_x + 0.55f * (max_x - min_x),
        min_y + 0.45f * (max_y - min_y), min_y + 0.55f * (max_y - min_y), 0.0, 0.0
    };
    std::vector<double> center_ms;
    gs3d::data::RegionStats center_out{};
    for (int round = 0; round < rounds; ++round) {
        const auto started = Clock::now();
        (void)gs3d::data::compute_region_stats(points, center, center_out, &blocks);
        center_ms.push_back(ms_since(started));
    }

    print_summary("stats.full_ms", full_ms);
    print_summary("stats.center_ms", center_ms);
    // 输出摘要供跨版本逐位比对（统计值必须完全不变）。
    std::printf("stats.full.count=%llu mean=%.6f std=%.6f hist=%llu,%llu,%llu,%llu,%llu\n",
                static_cast<unsigned long long>(full_out.count), full_out.mean,
                full_out.std_dev,
                static_cast<unsigned long long>(full_out.histogram[0]),
                static_cast<unsigned long long>(full_out.histogram[1]),
                static_cast<unsigned long long>(full_out.histogram[2]),
                static_cast<unsigned long long>(full_out.histogram[3]),
                static_cast<unsigned long long>(full_out.histogram[4]));
}

// ── open：GS3D 数据包打开（尾部延迟比中位数更能毁体验）──────────────
void bench_open(const std::filesystem::path& bundle, int rounds) {
    const std::filesystem::path source =
        std::filesystem::is_directory(bundle) ? bundle / "source.gs3d" : bundle;
    if (!std::filesystem::exists(source)) {
        std::printf("gs3d_read.error=missing %s\n", source.string().c_str());
        return;
    }
    std::string sidecars;
    if (std::filesystem::is_directory(bundle)) {
        for (const char* name :
             {"lod.gs3dlod", "tiles.gs3dtiles", "tiles.gs3dtiles.index"}) {
            if (std::filesystem::exists(bundle / name)) {
                sidecars += std::string(sidecars.empty() ? "" : ",") + name;
            }
        }
    }

    std::vector<double> open_ms;
    std::uint64_t points = 0;
    for (int round = 0; round < rounds; ++round) {
        const auto started = Clock::now();
        auto dataset = gs3d::data::Gs3dDatasetLoader::load(source);
        open_ms.push_back(ms_since(started));
        points = dataset.point_count();
    }
    std::sort(open_ms.begin(), open_ms.end());
    std::printf(
        "gs3d_read.median_ms=%.3f gs3d_read.p95_ms=%.3f gs3d_read.min_ms=%.3f gs3d_read.max_ms=%.3f n=%zu\n",
        open_ms[open_ms.size() / 2], open_ms[(open_ms.size() * 95) / 100],
        open_ms.front(), open_ms.back(), open_ms.size()
    );
    std::printf("gs3d_read.points=%llu gs3d_read.sidecars=%s\n",
                static_cast<unsigned long long>(points),
                sidecars.empty() ? "(none)" : sidecars.c_str());
    std::printf("gs3d_read.samples=");
    for (std::size_t i = 0; i < open_ms.size(); ++i) {
        std::printf("%s%.1f", i == 0 ? "" : ",", open_ms[i]);
    }
    std::printf("\n");
}

}  // namespace

int main(int argc, char** argv) {
    std::string mode = "all";
    int rounds = kDefaultRounds;
    std::filesystem::path csv = "tmp/perf-bench/surface.csv";
    std::filesystem::path bundle = "tmp/bench-bundle-1m";
    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--mode" && i + 1 < argc) {
            mode = argv[++i];
        } else if (arg == "--rounds" && i + 1 < argc) {
            rounds = std::max(1, std::atoi(argv[++i]));
        } else if (arg == "--csv" && i + 1 < argc) {
            csv = argv[++i];
        } else if (arg == "--bundle" && i + 1 < argc) {
            bundle = argv[++i];
        }
    }

    const bool need_csv = mode == "all" || mode == "csv";
    if (need_csv) {
        if (!std::filesystem::exists(csv)) {
            std::printf("generating fixture %s ...\n", csv.string().c_str());
            write_fixture(csv);
        }
    }

    if (need_csv) bench_csv(csv, rounds);
    if (mode == "all" || mode == "lod") bench_lod(rounds);
    if (mode == "all" || mode == "stats") bench_stats(rounds);
    // open 需要真实数据包；不存在时静默跳过（干净克隆里不一定有）。
    const bool want_open = mode == "open" || mode == "all";
    if (want_open &&
        std::filesystem::exists(
            std::filesystem::is_directory(bundle) ? bundle / "source.gs3d" : bundle)) {
        bench_open(bundle, std::max(rounds, 20));
    } else if (want_open) {
        std::printf("gs3d_read.skipped=missing %s\n", bundle.string().c_str());
    }
    return 0;
}
