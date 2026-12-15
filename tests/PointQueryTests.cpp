#include "camera/MouseRay.hpp"
#include "data/PointBlockIndex.hpp"
#include "data/RegionStats.hpp"
#include "ffi/PointPick.hpp"

#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <cmath>
#include <limits>
#include <random>
#include <stdexcept>
#include <vector>

namespace {

using gs3d::data::Gs3dPoint;
using gs3d::data::PointBlockIndex;
using gs3d::data::RegionRect;
using gs3d::data::RegionStats;
using gs3d::ffi::PointPickQuery;
using gs3d::ffi::pick_source_point;

// 直接沿用逐点参考算法，不使用块边界与候选选择代码。
std::optional<std::size_t> reference_pick(
    std::span<const Gs3dPoint> points, const PointPickQuery& q
) {
    std::optional<std::size_t> hit;
    const float radius = q.tolerance > 0 ? q.tolerance : 20.0f;
    float best = std::numeric_limits<float>::infinity();
    for (std::size_t i = 0; i < points.size(); ++i) {
        const auto& p = points[i];
        const float normalized = ((q.value_color ? p.value : p.z) - q.color_min) / q.color_range;
        if (q.filter && (normalized < q.clip_min || normalized > q.clip_max)) continue;
        const float height = q.height_offset + (q.value_height ? p.value : p.z) * q.height_mult;
        const auto projected = gs3d::camera::MouseRay::world_to_screen(
            q.mvp, p.x, p.y, height, q.width, q.height);
        if (!projected) continue;
        const float dx = projected->x - q.screen_x;
        const float dy = projected->y - q.screen_y;
        const float distance = dx * dx + dy * dy;
        if (distance <= radius * radius && distance < best) {
            best = distance;
            hit = i;
        }
    }
    return hit;
}

std::vector<Gs3dPoint> terrain() {
    std::vector<Gs3dPoint> points;
    for (int x = -32; x <= 32; ++x) {
        for (int y = -64; y <= 64; ++y) {
            points.push_back({
                0.25f * x, 0.125f * y, 3 * std::sin(x + 0.125f * y),
                10 * std::cos(0.25f * x - 0.5f * y)
            });
        }
    }
    return points;
}

void compare_region(
    std::span<const Gs3dPoint> points, const PointBlockIndex& blocks, RegionRect rect
) {
    RegionStats expected{};
    RegionStats result{};
    const auto valid = gs3d::data::compute_region_stats(points, rect, expected);
    CHECK(gs3d::data::compute_region_stats(points, rect, result, &blocks) == valid);
    CHECK(result.count == expected.count);
    CHECK(result.min == expected.min);
    CHECK(result.max == expected.max);
    CHECK(result.mean == expected.mean);
    CHECK(result.std_dev == expected.std_dev);
    CHECK(result.histogram == expected.histogram);
}

} // namespace

TEST_CASE("源点索引按连续块访问且无效来源回退扫描", "[queries]") {
    auto points = terrain();
    const PointBlockIndex blocks(points);
    std::size_t scanned = 0;
    const auto count = [&](auto part, const gs3d::data::PointBlockBounds*) { scanned += part.size(); };
    const auto contains_x = [](const auto& b) { return b.lower.x <= 0 && b.upper.x >= 0; };
    blocks.visit(points, contains_x, count);
    REQUIRE(scanned >= 129);
    CHECK(scanned < points.size() / 10);
    const auto copy = points;
    scanned = 0;
    blocks.visit(copy, contains_x, count);
    CHECK(scanned == copy.size());
    points.back().value = std::numeric_limits<float>::infinity();
    REQUIRE_THROWS_AS(PointBlockIndex{points}, std::runtime_error);
    points.resize(1);
    points[0].z = std::numeric_limits<float>::quiet_NaN();
    REQUIRE_THROWS_AS(PointBlockIndex{points}, std::runtime_error);
}

TEST_CASE("源点拾取保留等距顺序、容差边界和末尾单点", "[queries]") {
    std::vector<Gs3dPoint> points(PointBlockIndex::block_size * 2 + 1, {1, 1, 0, 0});
    points[0] = {-0.25f, 0, 0, 1};
    points.back() = {0.25f, 0, 0, 2};
    const PointBlockIndex blocks(points);
    PointPickQuery query{gs3d::camera::Mat4::identity(), 128, 128, 64, 64, 16};
    CHECK(pick_source_point(points, blocks, query) == 0);
    query.tolerance = std::nextafter(16.0f, 0.0f);
    CHECK_FALSE(pick_source_point(points, blocks, query));
    query.tolerance = 0;
    query.filter = query.value_color = true;
    query.clip_min = query.clip_max = 2;
    CHECK(pick_source_point(points, blocks, query) == points.size() - 1);
    query.clip_min = query.clip_max = 10;
    CHECK_FALSE(pick_source_point(points, blocks, query));
}

TEST_CASE("拾取与全扫描在透视、正交、近相机和乱序输入中选到相同源点", "[queries]") {
    auto points = terrain();
    std::mt19937 rng(6021);
    for (int order = 0; order < 2; ++order) {
        if (order) std::shuffle(points.begin(), points.end(), rng);
        const PointBlockIndex blocks(points);
        for (int mode = 0; mode < 12; ++mode) {
            gs3d::camera::Camera camera;
            camera.set_viewport(915, 617);
            if (mode % 3 == 0) camera.set_orthographic(18, 0.1f, 150);
            else camera.set_perspective(57, 0.1f, 150);
            const float distance = mode % 3 == 1 ? 0.5f : 20.0f;
            camera.look_at({distance, -distance, distance}, {0, 0, 0}, {0, 0, 1});
            PointPickQuery q{camera.view_projection_matrix(), 915, 617, 0, 0, 6};
            q.filter = (mode & 1) != 0;
            q.value_color = (mode & 2) != 0;
            q.value_height = (mode & 4) != 0;
            q.height_offset = 1.25f;
            q.height_mult = mode < 6 ? 0.5f : 3.0f;
            q.color_min = -10;
            q.color_range = 20;
            q.clip_min = 0.45f;
            q.clip_max = 0.75f;
            for (int probe = 0; probe < 42; ++probe) {
                q.screen_x = static_cast<float>(rng() % 955) - 20;
                q.screen_y = static_cast<float>(rng() % 657) - 20;
                q.tolerance = probe % 2 ? 0.5f : 14;
                // 精确投影及其容差圆边缘同样必须能命中，尤其是穿过相机平面的块。
                if (probe % 3 == 0) {
                    const auto& p = points[rng() % points.size()];
                    const auto sp = gs3d::camera::MouseRay::world_to_screen(
                        q.mvp, p.x, p.y, q.height_offset + (q.value_height ? p.value : p.z) *
                            q.height_mult, q.width, q.height);
                    if (sp) {
                        q.screen_x = sp->x + (probe % 2 ? q.tolerance : 0);
                        q.screen_y = sp->y;
                    }
                }
                CAPTURE(order, mode, probe);
                REQUIRE(pick_source_point(points, blocks, q) == reference_pick(points, q));
            }
        }
    }
}

TEST_CASE("区域统计对乱序、反向边界、零宽与全范围保持逐项一致", "[queries]") {
    auto points = terrain();
    std::mt19937 random(983);
    for (int order = 0; order < 2; ++order) {
        if (order) std::shuffle(points.begin(), points.end(), random);
        const PointBlockIndex index(points);
        compare_region(points, index, {-8, 8, -8, 8});
        compare_region(points, index, {-3, -3, 5, -7});
        compare_region(points, index, {8, 8, 8, 8});
        compare_region(points, index, {-12, -9, -5, 5});
        for (int i = 0; i < 40; ++i) {
            const auto edge = [&] { return static_cast<double>(random() % 177) * 0.125 - 11; };
            compare_region(points, index, {edge(), edge(), edge(), edge()});
        }
    }
}

TEST_CASE("大容差圆周和重叠点按源顺序拾取", "[queries]") {
    std::vector<Gs3dPoint> points(1025, {0, 0, 0, 1});
    const PointBlockIndex blocks(points);
    PointPickQuery query{gs3d::camera::Mat4::identity(), 8192, 128, 0, 64, 4096};
    REQUIRE(pick_source_point(points, blocks, query) == 0);
    query.screen_x = 4096;
    REQUIRE(pick_source_point(points, blocks, query) == 0);
}

TEST_CASE("拾取的大地坐标作为区域边界时仍包含该点", "[queries]") {
    constexpr double ox = 10000000.0;
    constexpr double oy = -40000000.0;
    std::vector<Gs3dPoint> points(1024, {2, 3, 0, 2});
    points.back() = {0.001f, -0.001f, 0, 3};
    const PointBlockIndex blocks(points);
    const auto x = ox + points.back().x;
    const auto y = oy + points.back().y;
    const RegionRect rect{x, x, y, y, ox, oy};
    RegionStats result{};
    REQUIRE(gs3d::data::compute_region_stats(points, rect, result, &blocks));
    CHECK(result.count == 1);
    CHECK(result.mean == 3);
    compare_region(points, blocks, rect);
    compare_region(points, blocks, {ox + 2, x, y, oy + 3, ox, oy});
    compare_region(points, blocks, {x, x, std::nextafter(y, 0.0), oy, ox, oy});
}

TEST_CASE("乱序网格跨页时仍按源编号筛选，保留页尾与重复点", "[queries]") {
    auto row = terrain();
    std::vector<Gs3dPoint> points;
    for (int i = 0; i < 16; ++i) points.insert(points.end(), row.begin(), row.end());
    std::mt19937 random(9142);
    std::shuffle(points.begin(), points.end(), random);
    for (const auto i : {65535, 65536, 131071, 131072}) points[i] = {0, 0, 0, 20};
    points.back() = {0, 0, 0, 20};
    const PointBlockIndex index(points);
    const auto center = [](const auto& b) {
        return b.lower.x <= 0 && b.upper.x >= 0 && b.lower.y <= 0 && b.upper.y >= 0;
    };
    std::size_t last = 0;
    std::size_t visited = 0;
    int duplicates = 0;
    index.visit(points, center, [&](auto block, const gs3d::data::PointBlockBounds*) {
        const auto first = static_cast<std::size_t>(block.data() - points.data());
        REQUIRE(first >= last);
        last = first + block.size();
        visited += block.size();
        for (const auto& point : block) duplicates += point.value == 20;
    });
    CHECK(visited < points.size() / 10);
    CHECK(last == points.size());
    CHECK(duplicates == 5);
    PointPickQuery q{gs3d::camera::Mat4::identity(), 1024, 1024, 512, 512, 10};
    q.filter = q.value_color = true;
    q.clip_min = q.clip_max = 20;
    CHECK(pick_source_point(points, index, q) == 65535);
    compare_region(points, index, {0, 0, 0, 0});
    compare_region(points, index, {-7, 5, 8, -8});
    compare_region(points, index, {-8, 8, -8, 8});
}
