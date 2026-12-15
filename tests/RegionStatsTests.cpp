#include "data/RegionStats.hpp"

#include "data/Gs3dFormat.hpp"

#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <cstddef>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

using gs3d::data::compute_region_stats;
using gs3d::data::Gs3dFormat;
using gs3d::data::Gs3dHeader;
using gs3d::data::Gs3dPoint;
using gs3d::data::RegionRect;
using gs3d::data::RegionStats;

namespace {

/// 写一个最小可读的 GS3D v2 数据集（4 个点构成 2x2 网格）。
std::filesystem::path write_fixture_dataset() {
    std::vector<Gs3dPoint> points{
        {0.0f, 0.0f, 0.0f, 1.0f},
        {1.0f, 0.0f, 0.0f, 2.0f},
        {0.0f, 1.0f, 0.0f, 3.0f},
        {1.0f, 1.0f, 0.0f, 4.0f},
    };
    Gs3dHeader header = Gs3dFormat::create_empty_header();
    header.point_count = points.size();
    header.point_data_offset = gs3d::data::GS3D_HEADER_V2_SIZE;
    header.bbox_min_x = 0.0f;
    header.bbox_min_y = 0.0f;
    header.bbox_min_z = 0.0f;
    header.bbox_max_x = 1.0f;
    header.bbox_max_y = 1.0f;
    header.bbox_max_z = 0.0f;
    header.value_min = 1.0f;
    header.value_max = 4.0f;

    const auto path = std::filesystem::temp_directory_path() /
        ("gs3d-region-stats-" +
         std::to_string(
             static_cast<unsigned long long>(
                 std::hash<std::string>{}(std::filesystem::temp_directory_path().string())
             )
         ) +
         ".gs3d");
    std::ofstream out(path, std::ios::binary);
    REQUIRE(out.good());
    REQUIRE(Gs3dFormat::write_header(out, header));
    REQUIRE(Gs3dFormat::write_points(out, points));
    out.close();
    return path;
}

} // namespace

TEST_CASE("Region stats scans the whole dataset for a covering rect", "[data][region_stats]") {
    const auto path = write_fixture_dataset();
    RegionStats stats;
    const RegionRect rect{-10.0f, 10.0f, -10.0f, 10.0f};
    REQUIRE(compute_region_stats(path.string(), rect, stats));
    CHECK(stats.count == 4);
    CHECK(stats.mean == Catch::Approx(2.5f));
    CHECK(stats.min == Catch::Approx(1.0f));
    CHECK(stats.max == Catch::Approx(4.0f));
    // 总体标准差（除以 count）：values 1..4 → sqrt(1.25) ≈ 1.118
    CHECK(stats.std_dev == Catch::Approx(1.1180f).epsilon(0.001));
    // 直方图必须覆盖全部命中点。
    std::uint64_t histogram_total = 0;
    for (const auto bin : stats.histogram) histogram_total += bin;
    CHECK(histogram_total == stats.count);
    std::filesystem::remove(path);
}

TEST_CASE("Region stats honours the rect filter and normalizes inverted bounds", "[data][region_stats]") {
    const auto path = write_fixture_dataset();

    RegionStats left_column;
    REQUIRE(compute_region_stats(path.string(), RegionRect{-0.5f, 0.5f, -0.5f, 1.5f}, left_column));
    CHECK(left_column.count == 2);
    CHECK(left_column.mean == Catch::Approx(2.0f));

    // min/max 传反必须等价（历史 A 组行为，配对端不能出现分歧）。
    RegionStats inverted;
    REQUIRE(compute_region_stats(path.string(), RegionRect{0.5f, -0.5f, 1.5f, -0.5f}, inverted));
    CHECK(inverted.count == left_column.count);
    CHECK(inverted.mean == Catch::Approx(left_column.mean));

    std::filesystem::remove(path);
}

TEST_CASE("Region stats reports no points instead of fabricating zeros", "[data][region_stats]") {
    const auto path = write_fixture_dataset();
    RegionStats stats;
    // 完全在数据框外的矩形：必须返回 false 且统计值保持中性。
    CHECK_FALSE(compute_region_stats(path.string(), RegionRect{100.0f, 200.0f, 100.0f, 200.0f}, stats));
    CHECK(stats.count == 0);
    CHECK(stats.mean == 0.0f);
    CHECK(stats.min == 0.0f);
    CHECK(stats.max == 0.0f);
    CHECK(stats.std_dev == 0.0f);
    std::filesystem::remove(path);
}

TEST_CASE("Region stats stays precise on a large offset", "[data][region_stats]") {
    /*
     * 两趟实现以 [min,max] 的中点为位移量。这条用例钉住位移的正确性：
     * 若退回「直接累计 Σx²」，1e6 量级的平方和会吃掉千分之一的离差，
     * 方差出现可见偏差（float 累计则直接归零）。
     */
    constexpr std::size_t kCount = 4096;
    std::vector<Gs3dPoint> points;
    points.reserve(kCount);
    long double sum = 0.0L;
    long double sum_sq = 0.0L;
    for (std::size_t i = 0; i < kCount; ++i) {
        const float value = static_cast<float>(1'000'000.0 + static_cast<double>(i % 7));
        points.push_back({static_cast<float>(i), 0.0f, 0.0f, value});
        sum += static_cast<long double>(value);
        sum_sq += static_cast<long double>(value) * static_cast<long double>(value);
    }
    const long double mean = sum / static_cast<long double>(kCount);
    const long double variance = sum_sq / static_cast<long double>(kCount) - mean * mean;
    const auto expected_std_dev = static_cast<float>(std::sqrt(variance));

    RegionStats stats;
    REQUIRE(compute_region_stats(
        points, RegionRect{-1.0, 1.0e7, -1.0, 1.0}, stats
    ));
    CHECK(stats.count == kCount);
    CHECK(stats.mean == Catch::Approx(static_cast<float>(mean)).epsilon(1e-7));
    CHECK(stats.std_dev == Catch::Approx(expected_std_dev).epsilon(1e-6));
}

TEST_CASE("Region stats tolerates a missing dataset path", "[data][region_stats]") {
    RegionStats stats;
    CHECK_FALSE(compute_region_stats("", RegionRect{}, stats));
    CHECK(stats.count == 0);
    CHECK_FALSE(compute_region_stats(
        "tmp/definitely-not-a-dataset.gs3d", RegionRect{-1, 1, -1, 1}, stats
    ));
    CHECK(stats.count == 0);
}
