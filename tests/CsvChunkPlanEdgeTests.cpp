#include "data/CsvChunkPlanner.hpp"
#include "data/CsvChunkUtils.hpp"
#include "preprocess/CsvToGs3dConverter.hpp"

#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <string>
#include <numeric>
#include <random>
#include <string_view>
#include <vector>

namespace {

struct PlanInput {
    std::filesystem::path path = std::filesystem::temp_directory_path() /
        ("gs3d-csv-plan-" + std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count()) + ".csv");

    ~PlanInput() {
        std::error_code ec;
        std::filesystem::remove(path, ec);
    }

    void write(std::string_view bytes) const {
        std::ofstream out(path, std::ios::binary | std::ios::trunc);
        out.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
        out.close();
        REQUIRE(out);
    }
};

auto plan(const PlanInput& input, std::uint64_t header_bytes, std::uint64_t chunk_bytes) {
    gs3d::data::CsvSniffResult sniff;
    sniff.header_end_offset = header_bytes;
    return gs3d::data::CsvChunkPlanner::plan(input.path, sniff, {
        .target_chunk_bytes = chunk_bytes,
        .num_threads = 2,
        .min_parallel_file_bytes = 0
    });
}

} // namespace

TEST_CASE("CSV planning skips nominal chunks covered by a long record", "[csv][plan]")
{
    PlanInput input;
    const std::string header = "h\r\n";
    const std::string long_line = std::string(256 * 1024 + 3, 'a') + "\r\n";
    input.write(header + long_line + "b\r\nxyz");
    const auto chunks = plan(input, header.size(), 4);

    REQUIRE(chunks.size() == 3);
    const auto next = header.size() + long_line.size();
    CHECK(chunks[0].chunk_id == 0);
    CHECK(chunks[0].nominal_end == header.size() + 4);
    CHECK(chunks[0].aligned_begin == header.size());
    CHECK(chunks[0].aligned_end == next);
    CHECK(chunks[1].chunk_id == 65537);
    CHECK(chunks[1].nominal_begin == next - 1);
    CHECK(chunks[1].nominal_end == next + 3);
    CHECK(chunks[1].aligned_begin == next);
    CHECK(chunks[1].aligned_end == next + 3);
    CHECK(chunks[2].chunk_id == 65538);
    CHECK(chunks[2].aligned_begin == next + 3);
    CHECK(chunks[2].aligned_end == next + 6);

    input.write(header + std::string(256 * 1024, 'x'));
    const auto final_record = plan(input, header.size(), 1);
    REQUIRE(final_record.size() == 1);
    CHECK(final_record.front().nominal_end == header.size() + 1);
    CHECK(final_record.front().aligned_end == std::filesystem::file_size(input.path));
}

TEST_CASE("CSV sparse plans match independently aligned nominal intervals", "[csv][plan]")
{
    PlanInput input;
    constexpr std::string_view header = "header\r\n";
    constexpr std::string_view bytes = "header\r\n\n1\r\n23456789\n\nab\r\nlast";
    input.write(bytes);
    const auto align = [&](std::size_t offset) {
        if (offset == header.size()) return offset;
        const auto pos = bytes.find('\n', offset - 1);
        return pos == std::string_view::npos ? bytes.size() : pos + 1;
    };
    for (std::size_t target = 0; target <= bytes.size(); ++target) {
        CAPTURE(target);
        const auto chunks = plan(input, header.size(), target);
        const auto stride = std::max<std::size_t>(target, 1);
        std::size_t i = 0;
        for (auto begin = header.size(); begin < bytes.size(); begin += stride) {
            const auto end = std::min(bytes.size(), begin + stride);
            if (align(begin) == align(end)) continue;
            REQUIRE(i < chunks.size());
            const auto& chunk = chunks[i++];
            CHECK(chunk.chunk_id == (begin - header.size()) / stride);
            CHECK(chunk.nominal_begin == begin);
            CHECK(chunk.nominal_end == end);
            CHECK(chunk.aligned_begin == align(begin));
            CHECK(chunk.aligned_end == align(end));
        }
        CHECK(i == chunks.size());
    }
}

TEST_CASE("CSV boundary scans leave the stream at the following record", "[csv][plan]")
{
    PlanInput input;
    constexpr std::string_view bytes = "aaa\r\nbb\nc";
    input.write(bytes);
    std::ifstream file(input.path, std::ios::binary);
    REQUIRE(file);
    CHECK(gs3d::data::align_to_next_record_begin(file, 0) == 0);
    CHECK(gs3d::data::align_to_next_record_begin(file, 4) == 5);
    CHECK(gs3d::data::align_to_next_record_begin(file, 5) == 5);
    std::string line;
    std::uint64_t begin = 0;
    std::uint64_t end = 0;
    REQUIRE(gs3d::data::read_line_at_current_position(file, line, begin, end));
    CHECK(line == "bb");
    CHECK(begin == 5);
    CHECK(end == 8);
    CHECK(gs3d::data::extend_to_record_end(file, 5) == 8);
    CHECK(file.tellg() == std::streampos(8));
    CHECK(gs3d::data::extend_to_record_end(file, 8) == bytes.size());
    CHECK(gs3d::data::extend_to_record_end(file, bytes.size() + 1) == bytes.size());
    CHECK(gs3d::data::align_to_next_record_begin(file, bytes.size() + 1) == bytes.size() + 1);
}

/*
 * 单遍读取缓存必须与两遍读取**逐位等价**。
 *
 * 背景：CSV 打开原先永久走两遍（第一遍求包围盒/原点，第二遍才转成
 * Gs3dPoint），因为「单遍缓存」的启用条件被写死成「整个文件只有一个块且
 * ≤ 4 MiB」——对任何真实数据都不成立。放开成按块均摊额度之后，风险只有一个：
 * 缓存里的原始双精度坐标与「重新解析」的结果出现任何差异，都会静默写错
 * 坐标，而且不会让任何断言变红。所以这里直接拿两条路径的输出逐位对比。
 *
 * GS3D_CSV_CACHE_MB=0 强制回到两遍读取，是本用例的对照组。
 */
TEST_CASE("cached single-pass CSV conversion matches the two-pass result")
{
    namespace fs = std::filesystem;

    // 4 个分块：chunk_bytes 压到 32 KiB，文件约 160 KiB。
    const auto write_fixture = [](const fs::path& path) {
        std::ofstream out(path, std::ios::binary | std::ios::trunc);
        REQUIRE(out);
        out << "x,y,z,value\n";
        for (int i = 0; i < 1600; ++i) {
            const double x = 512345.25 + static_cast<double>(i % 40) * 0.5;
            const double y = 4012345.75 + static_cast<double>(i / 40) * 0.5;
            const double z = 120.5 + static_cast<double>(i % 7) * 0.125;
            out << x << ',' << y << ',' << z << ',' << z << '\n';
        }
        out.close();
        REQUIRE(out);
    };

    const fs::path dir = fs::temp_directory_path() /
        ("gs3d-csv-cache-" + std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count()));
    std::error_code ec;
    fs::create_directories(dir, ec);
    const fs::path csv = dir / "fixture.csv";
    write_fixture(csv);

    gs3d::data::CsvChunkPlanConfig plan;
    plan.target_chunk_bytes = 32 * 1024;
    plan.min_parallel_file_bytes = 0;

    const auto run = [&](const char* cache_mb) {
        if (cache_mb == nullptr) {
            _putenv_s("GS3D_CSV_CACHE_MB", "");
        } else {
            _putenv_s("GS3D_CSV_CACHE_MB", cache_mb);
        }
        gs3d::preprocess::CsvToGs3dConverter converter({}, plan);
        return converter.load(csv);
    };

    const auto cached = run(nullptr);
    const auto two_pass = run("0");
    _putenv_s("GS3D_CSV_CACHE_MB", "");

    REQUIRE(cached.point_count() == two_pass.point_count());
    CHECK(cached.point_count() == 1600);

    const auto& a = cached.points();
    const auto& b = two_pass.points();
    REQUIRE(a.size() == b.size());
    for (std::size_t i = 0; i < a.size(); ++i) {
        INFO("point " << i);
        CHECK(a[i].x == b[i].x);
        CHECK(a[i].y == b[i].y);
        CHECK(a[i].z == b[i].z);
        CHECK(a[i].value == b[i].value);
    }

    // 头部的原点与包围盒也必须一致：它们是 rebased() 的输入。
    CHECK(cached.header().origin_x == two_pass.header().origin_x);
    CHECK(cached.header().origin_y == two_pass.header().origin_y);
    CHECK(cached.header().bbox_min_z == two_pass.header().bbox_min_z);
    CHECK(cached.header().bbox_max_z == two_pass.header().bbox_max_z);

    fs::remove_all(dir, ec);
}
/*
 * 十进制快速路径必须与 std::from_chars **逐位**一致。
 *
 * 背景：CsvNumber 里新增了 Clinger 快速路径（≤15 位有效数字 + |指数| ≤ 22
 * 时用「尾数 × 10^exp」一次舍入）。MSVC 的 from_chars 解析 double 约 47 ns/个，
 * 而百万点 CSV 每点 4 个数就是 187 ms（单线程）——占整份文件解析时间的 57%。
 *
 * 快速路径的正确性依赖 Clinger 的结论，但「结论对」不等于「实现没写错」。
 * 这里让同一批字面量分别经过两条路径，再逐位比较落盘的坐标：
 *   - 期望值在用例里用 std::from_chars 独立算一遍（含同一个 origin 的 rebase）；
 *   - 实际值来自 CsvToGs3dConverter 的完整转换。
 * 任何一个字面量算错都会让对应坐标的位模式不同。
 */
TEST_CASE("fast decimal parsing matches from_chars bit for bit")
{
    namespace fs = std::filesystem;

    std::vector<std::string> literals = {
        "0", "0.0", "-0", "1", "-1", "0.001", "-0.001",
        "500000.25", "-500000.25", "4000000.75",
        "999999999999999",      // 15 位有效数字：快速路径上限
        "1234567890123456",     // 16 位：必须退回 from_chars
        "0.000000000000000000001",
        "1e5", "-1.5e-7",       // 指数记法：必须退回
        "  42.5  ",             // 两端空白
        "000123.4500",          // 前导零 + 尾随零
        ".5",                   // 缺整数部分
        "-.25",
    };
    // 随机补足：模拟真实坐标量级上的普通十进制写法。
    std::mt19937 rng(20260101);
    std::uniform_real_distribution<double> spread(-5.0e5, 5.0e5);
    for (int i = 0; i < 400; ++i) {
        char buffer[64];
        std::snprintf(buffer, sizeof(buffer), "%.6f", spread(rng));
        literals.emplace_back(buffer);
    }

    // 期望值：完全独立地按 from_chars 解析同一批字面量。
    std::vector<double> parsed;
    parsed.reserve(literals.size());
    for (const auto& text : literals) {
        double v = 0.0;
        const auto begin = text.data();
        const auto end = begin + text.size();
        auto first = begin;
        while (first != end && (*first == ' ' || *first == '\t')) ++first;
        auto last = end;
        while (last != first && (*(last - 1) == ' ' || *(last - 1) == '\t')) --last;
        const auto result = std::from_chars(first, last, v);
        REQUIRE(result.ec == std::errc{});
        REQUIRE(result.ptr == last);
        parsed.push_back(v);
    }

    const fs::path dir = fs::temp_directory_path() /
        ("gs3d-csv-fastnum-" + std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count()));
    std::error_code ec;
    fs::create_directories(dir, ec);
    const fs::path csv = dir / "numbers.csv";
    {
        std::ofstream out(csv, std::ios::binary | std::ios::trunc);
        REQUIRE(out);
        out << "x,y,z,value\n";
        for (std::size_t i = 0; i < literals.size(); ++i) {
            out << literals[i] << ",1.5,2.5," << static_cast<double>(i) << '\n';
        }
        out.close();
        REQUIRE(out);
    }

    gs3d::preprocess::CsvToGs3dConverter converter;
    const auto dataset = converter.load(csv);
    REQUIRE(dataset.point_count() == literals.size());

    const double origin_x = dataset.header().origin_x;
    // 期望的 origin 必须由同一批 double 的中位数算出（与转换器同一算法）。
    double lo = parsed.front();
    double hi = parsed.front();
    for (const double v : parsed) {
        lo = std::min(lo, v);
        hi = std::max(hi, v);
    }
    CHECK(origin_x == std::midpoint(lo, hi));

    const auto& points = dataset.points();
    for (std::size_t i = 0; i < parsed.size(); ++i) {
        INFO("literal '" << literals[i] << "' parsed as " << parsed[i]);
        CHECK(points[i].x == static_cast<float>(parsed[i] - origin_x));
    }

    fs::remove_all(dir, ec);
}