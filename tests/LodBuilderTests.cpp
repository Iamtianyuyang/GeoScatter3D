#include "ffi/LodBuilder.hpp"

#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <istream>
#include <iterator>
#include <string>
#include <cstdint>
#include <limits>
#include <random>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace {

gs3d::data::Gs3dPoint make_point(float x, float y, float z) {
    gs3d::data::Gs3dPoint point{};
    point.x = x;
    point.y = y;
    point.z = z;
    point.value = z;
    return point;
}

/// 单位间距规则栅格：edge×edge 个点，间距 1.0。
std::vector<gs3d::data::Gs3dPoint> make_grid(int edge) {
    std::vector<gs3d::data::Gs3dPoint> points;
    points.reserve(static_cast<std::size_t>(edge) * edge);
    for (int i = 0; i < edge; ++i) {
        for (int j = 0; j < edge; ++j) {
            points.push_back(make_point(
                static_cast<float>(i),
                static_cast<float>(j),
                static_cast<float>((i + j) % 7) * 0.25f
            ));
        }
    }
    return points;
}

std::unordered_set<std::uint64_t> key_set(
    const std::vector<gs3d::data::Gs3dPoint>& points
) {
    std::unordered_set<std::uint64_t> keys;
    keys.reserve(points.size() * 2);
    for (const auto& point : points) {
        const auto x = static_cast<std::uint64_t>(std::llround(point.x * 100.0));
        const auto y = static_cast<std::uint64_t>(std::llround(point.y * 100.0));
        const auto z = static_cast<std::uint64_t>(std::llround(point.z * 100.0));
        keys.insert((x << 42) | (y << 21) | z);
    }
    return keys;
}

/// 抖动斜面：模拟真实散乱点云。极值点不必然存活于降采样结果中，
/// 因此“每层各自重算 bbox”的实现会让栅格原点逐层漂移。
std::vector<gs3d::data::Gs3dPoint> make_jittered_surface(
    int edge,
    std::uint32_t seed
) {
    std::vector<gs3d::data::Gs3dPoint> points;
    points.reserve(static_cast<std::size_t>(edge) * edge);
    std::uint32_t state = seed | 1u;
    const auto next = [&state]() {
        state = state * 1664525u + 1013904223u;  // LCG：确定性、无随机库依赖
        return static_cast<float>(state >> 8) / static_cast<float>(1u << 24);
    };
    for (int i = 0; i < edge; ++i) {
        for (int j = 0; j < edge; ++j) {
            const float x = static_cast<float>(i) + 0.8f * next();
            const float y = static_cast<float>(j) + 0.8f * next();
            const float z = 0.35f * (x + y) + 0.5f * next();
            points.push_back(make_point(x, y, z));
        }
    }
    return points;
}

/// 与 LodBuilder 内部同式、但独立的全局栅格下标实现（用于验证分组）。
std::uint64_t grid_index(
    float x,
    float y,
    float z,
    float cell,
    const gs3d::ffi::VoxelGridOrigin& origin
) {
    const auto axis = [cell](float value, float anchor) {
        const double index =
            std::floor((static_cast<double>(value) - anchor) / cell);
        if (!(index > 0.0)) {
            return std::uint64_t{0};
        }
        return static_cast<std::uint64_t>(index);
    };
    return (axis(x, origin.x) << 42) | (axis(y, origin.y) << 21) |
           axis(z, origin.z);
}

/// 剥掉注释后再做静态匹配：守卫判的是代码，不是散文。
/// （第一版因为函数注释里解释了"为什么不用 unordered_map"而自己变红。）
std::string strip_comments(const std::string& src) {
    const char kNl = 10;  // 换行符；用数值常量避开脚本层的二次转义
    std::string out;
    out.reserve(src.size());
    for (std::size_t i = 0; i < src.size();) {
        if (src.compare(i, 2, "//") == 0) {
            const std::size_t nl = src.find(kNl, i);
            if (nl == std::string::npos) {
                break;
            }
            i = nl + 1;
            out += kNl;
        } else if (src.compare(i, 2, "/*") == 0) {
            const std::size_t end = src.find("*/", i + 2);
            if (end == std::string::npos) {
                break;
            }
            i = end + 2;
            out += ' ';
        } else {
            out += src[i++];
        }
    }
    return out;
}


}  // namespace

TEST_CASE("spacing estimation recovers a unit grid spacing") {
    // 平面栅格：最近邻距离恒为 1.0。
    std::vector<gs3d::data::Gs3dPoint> planar;
    planar.reserve(64 * 64);
    for (int i = 0; i < 64; ++i) {
        for (int j = 0; j < 64; ++j) {
            planar.push_back(make_point(
                static_cast<float>(i), static_cast<float>(j), 0.0f
            ));
        }
    }

    const float spacing = gs3d::ffi::LodBuilder::estimate_spacing(planar, 512);
    CHECK(spacing > 0.99f);
    CHECK(spacing < 1.01f);

    // 带高程调制时是三维最近邻（sqrt(1 + dz²)），均值略大于水平间距。
    const auto bumpy = make_grid(64);
    const float bumpy_spacing =
        gs3d::ffi::LodBuilder::estimate_spacing(bumpy, 512);
    CHECK(bumpy_spacing >= spacing);
    CHECK(bumpy_spacing < 1.9f);
}

TEST_CASE("spacing estimation is zero for degenerate inputs") {
    CHECK(gs3d::ffi::LodBuilder::estimate_spacing({}, 128) == 0.0f);

    const std::vector<gs3d::data::Gs3dPoint> single{make_point(1.0f, 2.0f, 3.0f)};
    CHECK(gs3d::ffi::LodBuilder::estimate_spacing(single, 128) == 0.0f);

    // 全部重合：噪声数据不应产生非零间距（否则会误建 LOD 链）。
    std::vector<gs3d::data::Gs3dPoint> coincident(64, make_point(5.0f, 5.0f, 5.0f));
    CHECK(gs3d::ffi::LodBuilder::estimate_spacing(coincident, 64) == 0.0f);
}

TEST_CASE("voxel decimation keeps one point per cell and preserves the bbox") {
    const auto points = make_grid(32);  // 1024 点，间距 1.0

    std::uint64_t cells = 0;
    const auto decimated =
        gs3d::ffi::LodBuilder::decimate_voxel(points, 2.0f, &cells);

    CHECK(cells == decimated.size());
    // 2.0 体素覆盖 32×32 栅格 → 约 16×16 = 256 格（边界格合并有 ±1 容差）。
    CHECK(decimated.size() >= 240);
    CHECK(decimated.size() <= 290);

    float min_x = 1e9f, max_x = -1e9f, min_y = 1e9f, max_y = -1e9f;
    for (const auto& point : decimated) {
        min_x = std::min(min_x, point.x);
        max_x = std::max(max_x, point.x);
        min_y = std::min(min_y, point.y);
        max_y = std::max(max_y, point.y);
    }
    // 取质心后代表点落在单元内部，边界由「命中该单元的输入点」决定，
    // 因此覆盖面允许有不超过一个体素的收缩，但仍须覆盖整个范围。
    CHECK(min_x >= 0.0f);
    CHECK(min_x <= 1.0f);
    CHECK(min_y >= 0.0f);
    CHECK(min_y <= 1.0f);
    CHECK(max_x >= 30.0f);
    CHECK(max_y >= 30.0f);
    CHECK(max_x <= 31.0f);
    CHECK(max_y <= 31.0f);

    // 抗栅格回归：代表点必须落在单元中心附近，而不是全部吸附在整数格点上
    // （旧实现「保留首点」会让 100% 的点停在整数格点，屏幕上就是方格接缝）。
    std::size_t on_integer_grid = 0;
    for (const auto& point : decimated) {
        const float frac_x = point.x - std::floor(point.x);
        const float frac_y = point.y - std::floor(point.y);
        if (std::abs(frac_x) < 1e-4f && std::abs(frac_y) < 1e-4f) {
            ++on_integer_grid;
        }
    }
    CHECK(on_integer_grid * 5 < decimated.size());
}

TEST_CASE("voxel decimation is a no-op for non-positive cells") {
    const auto points = make_grid(8);
    const auto decimated = gs3d::ffi::LodBuilder::decimate_voxel(points, 0.0f);
    CHECK(decimated.size() == points.size());
}

TEST_CASE("voxel decimation honours a caller-supplied grid origin") {
    // 同一个点集，不同锚点必须给出不同的单元划分（这是层间对齐的前提）。
    const std::vector<gs3d::data::Gs3dPoint> points{
        make_point(0.0f, 0.0f, 0.0f),
        make_point(1.0f, 0.0f, 0.0f),
        make_point(1.9f, 0.0f, 0.0f),
    };
    const gs3d::ffi::VoxelGridOrigin at_zero{0.0f, 0.0f, 0.0f};
    const auto anchored =
        gs3d::ffi::LodBuilder::decimate_voxel(points, 1.0f, nullptr, at_zero);

    // 单元 [0,1) 只有 x=0；单元 [1,2) 含 1 与 1.9 → 质心 1.45（不是首点 1.0）。
    REQUIRE(anchored.size() == 2);
    CHECK(anchored[0].x == 0.0f);
    CHECK(std::abs(anchored[1].x - 1.45f) < 1e-5f);

    // 锚点左移 0.5：x=0/1/1.9 分属三个单元，质心即原坐标。
    const gs3d::ffi::VoxelGridOrigin shifted{-0.5f, 0.0f, 0.0f};
    const auto rebased =
        gs3d::ffi::LodBuilder::decimate_voxel(points, 1.0f, nullptr, shifted);
    REQUIRE(rebased.size() == 3);
    CHECK(std::abs(rebased[0].x - 0.0f) < 1e-6f);
    CHECK(std::abs(rebased[1].x - 1.0f) < 1e-6f);
    CHECK(std::abs(rebased[2].x - 1.9f) < 1e-6f);
}

TEST_CASE("lod levels share one dataset-anchored voxel grid") {
    /*
     * 回归：降采样后每层输入范围都会收缩，若每层各自用 bbox 锚定栅格，
     * 原点就会逐层漂移（散乱数据上实测可达半个体素），层间点阵错位、疏密不匀。
     * 该用例断言两件事：
     *   1) 全链锚点 = 数据集 bbox 最小角，且层间体素严格 2 倍；
     *   2) 每层输出点恰好是「该层输入按同一全局栅格分组后每组点的质心」。
     * 断言 2 是可证伪的：旧实现按每层自己的 bbox 分组，分组集合与质心都会不同。
     */
    const auto points = make_jittered_surface(128, 20260912u);  // 16384 点

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 1024;
    config.max_levels = 4;
    const auto chain = gs3d::ffi::LodBuilder::build(points, config);
    REQUIRE(chain.levels.size() >= 2);

    float min_x = 1e9f, min_y = 1e9f, min_z = 1e9f;
    for (const auto& point : points) {
        min_x = std::min(min_x, point.x);
        min_y = std::min(min_y, point.y);
        min_z = std::min(min_z, point.z);
    }
    CHECK(std::abs(chain.grid_origin.x - min_x) < 1e-5f);
    CHECK(std::abs(chain.grid_origin.y - min_y) < 1e-5f);
    CHECK(std::abs(chain.grid_origin.z - min_z) < 1e-5f);

    struct Cell {
        double sx = 0.0;
        double sy = 0.0;
        double sz = 0.0;
        std::size_t count = 0;
    };

    const std::vector<gs3d::data::Gs3dPoint>* input = &points;
    float previous_voxel = 0.0f;
    for (const auto& level : chain.levels) {
        if (previous_voxel > 0.0f) {
            // 层间体素严格 2 倍：粗层单元 = 细层单元的 2^n 并集。
            CHECK(
                std::abs(level.voxel_size - 2.0f * previous_voxel) <
                1e-4f * level.voxel_size
            );
        }
        previous_voxel = level.voxel_size;

        std::unordered_map<std::uint64_t, Cell> cells;
        cells.reserve(level.points.size() * 2);
        for (const auto& point : *input) {
            auto& cell = cells[grid_index(
                point.x, point.y, point.z, level.voxel_size,
                chain.grid_origin
            )];
            cell.sx += point.x;
            cell.sy += point.y;
            cell.sz += point.z;
            ++cell.count;
        }

        // 分组集合必须与输出一一对应（起点漂移会让单元被拆分/合并）。
        // 抽稀会丢弃部分代表点，因此是「输出 ⊆ 分组」，且每条输出仍是其单元的质心。
        REQUIRE(cells.size() >= level.points.size());
        for (const auto& out : level.points) {
            const auto it = cells.find(grid_index(
                out.x, out.y, out.z, level.voxel_size, chain.grid_origin
            ));
            REQUIRE(it != cells.end());
            const double inverse =
                1.0 / static_cast<double>(it->second.count);
            CHECK(
                std::abs(out.x - static_cast<float>(it->second.sx * inverse)) <
                1e-4f
            );
            CHECK(
                std::abs(out.y - static_cast<float>(it->second.sy * inverse)) <
                1e-4f
            );
            CHECK(
                std::abs(out.z - static_cast<float>(it->second.sz * inverse)) <
                1e-4f
            );
        }
        input = &level.points;
    }
}

TEST_CASE("lod chain builds progressively coarser levels") {
    const auto points = make_grid(200);  // 40000 点

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 1000;
    config.max_levels = 6;
    const auto chain = gs3d::ffi::LodBuilder::build(points, config);

    REQUIRE_FALSE(chain.empty());
    CHECK(chain.estimated_spacing > 0.99f);
    CHECK(chain.build_ms >= 0.0);

    std::size_t previous = points.size();
    for (const auto& level : chain.levels) {
        CHECK_FALSE(level.points.empty());
        CHECK(level.source_point_count == previous);
        CHECK(level.points.size() < previous);
        // 体素边长按 2 的幂增长。
        CHECK(level.voxel_size > 0.0f);
        previous = level.points.size();
    }
    // 最后一级必须退化到接近 min_points 的量级（否则预算无法满足）。
    CHECK(chain.levels.back().points.size() <= 40000 / 4);
}

TEST_CASE("lod chain is deterministic and monotone in point count") {
    const auto points = make_grid(96);

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 500;
    const auto first = gs3d::ffi::LodBuilder::build(points, config);
    const auto second = gs3d::ffi::LodBuilder::build(points, config);

    REQUIRE(first.levels.size() == second.levels.size());
    for (std::size_t index = 0; index < first.levels.size(); ++index) {
        CHECK(first.levels[index].points.size() == second.levels[index].points.size());
        CHECK(
            key_set(first.levels[index].points) ==
            key_set(second.levels[index].points)
        );
    }
}

TEST_CASE("lod chain is skipped when decimation cannot reduce") {
    // 稀疏点云：间距远大于体素增长需求时不应反复产出同样的点集。
    std::vector<gs3d::data::Gs3dPoint> sparse;
    for (int i = 0; i < 400; ++i) {
        sparse.push_back(make_point(
            static_cast<float>(i) * 100.0f,
            0.0f,
            0.0f
        ));
    }

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 10;
    config.max_levels = 6;
    const auto chain = gs3d::ffi::LodBuilder::build(sparse, config);

    // 每级至少减半，最终必须收敛；层数不应达到上限。
    CHECK(chain.levels.size() < config.max_levels);
    for (const auto& level : chain.levels) {
        CHECK_FALSE(level.points.empty());
    }
}

TEST_CASE("spacing estimation stays local on large row-major grids") {
    // 回归：等距步长扫描会在行主序栅格上估出人造间距（1M 点被降到 725 点的根因）。
    const auto points = make_grid(300);  // 90000 点，间距 1.0

    const float spacing = gs3d::ffi::LodBuilder::estimate_spacing(points, 1024);

    // 连续块采样必须仍落在同一行/邻行内，得到真实间距量级。
    CHECK(spacing < 3.0f);
    CHECK(spacing > 0.5f);
}

TEST_CASE("lod chain keeps levels near the point budget on a realistic grid") {
    // 10 万点、间距 1.0：链不应从“全量”直接跳到几乎没有点。
    const auto points = make_grid(320);  // 102400 点

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 20000;
    config.max_levels = 6;
    const auto chain = gs3d::ffi::LodBuilder::build(points, config);

    REQUIRE_FALSE(chain.empty());
    // 链必须真的“到顶”：最粗层应落到预算量级，而不是只产出一级就断。
    CHECK(chain.levels.size() >= 2);
    CHECK(chain.levels.back().points.size() <= config.min_points);
    CHECK(chain.levels.back().points.size() >= config.min_points / 4);
    // 每级递减且不塌缩。
    for (const auto& level : chain.levels) {
        CHECK(level.points.size() >= config.min_points / 4);
    }
}

TEST_CASE("lod chain reaches the budget for a million-scale grid") {
    // 回归：曾在真机上只产出“全量 + 一级粗化”（下游 source 指针被 move 掉）。
    const auto points = make_grid(1000);  // 100 万点

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 150000;
    config.max_levels = 8;
    const auto chain = gs3d::ffi::LodBuilder::build(points, config);

    REQUIRE(chain.levels.size() >= 2);
    std::size_t previous = points.size();
    for (const auto& level : chain.levels) {
        CHECK(level.source_point_count == previous);
        previous = level.points.size();
    }
    // 最粗层进入预算区间（15 万以内），运行时可选中它。
    CHECK(chain.levels.back().points.size() <= config.min_points);
}

TEST_CASE("min-distance dedupe keeps a blue-noise subset") {
    /*
     * 该步是 P1.2 的核心：体素质心后，2.5D 曲面被 z 边界切碎的同一列会留下多个
     * 几乎重合的代表点，必须抽稀掉（真机紧邻占比 23% → 1.7%）。
     */
    // 1) 阈值内只留第一个；阈值外全部保留（顺序 = 输入顺序的子序列）。
    const std::vector<gs3d::data::Gs3dPoint> line{
        make_point(0.0f, 0.0f, 0.0f),
        make_point(0.10f, 0.0f, 0.0f),   // < 0.5 → 丢
        make_point(0.20f, 0.0f, 0.0f),   // < 0.5（与 0.0 比）→ 丢
        make_point(0.60f, 0.0f, 0.0f),   // ≥ 0.5 → 留
        make_point(0.80f, 0.0f, 0.0f),   // 与 0.6 距离 0.2 → 丢
        make_point(1.20f, 0.0f, 0.0f),   // 与 0.6 距离 0.6 → 留
    };
    const auto deduped = gs3d::ffi::LodBuilder::dedupe_min_distance(line, 0.5f);
    REQUIRE(deduped.size() == 3);
    CHECK(deduped[0].x == 0.0f);
    CHECK(deduped[1].x == 0.6f);
    CHECK(deduped[2].x == 1.2f);

    // 2) 任意两点距离 ≥ 阈值（此处用规则栅格：间距 1.0，阈值 0.7 < 1.0 → 一点不丢）。
    const auto lattice = make_grid(32);
    const auto untouched = gs3d::ffi::LodBuilder::dedupe_min_distance(
        lattice, 0.7f
    );
    CHECK(untouched.size() == lattice.size());

    // 3) 半径取到「邻点距离量级」就会大量抽稀（所以 factor 必须明显小于 1.0：
    //    真机数据上 1.0× 会把 72569 点砍到 34617，0.7× 只丢 15%）。
    //    平面栅格间距 1.0、半径 1.5 时只能隔行隔列保留。
    std::vector<gs3d::data::Gs3dPoint> planar;
    planar.reserve(32 * 32);
    for (int i = 0; i < 32; ++i) {
        for (int j = 0; j < 32; ++j) {
            planar.push_back(make_point(
                static_cast<float>(i), static_cast<float>(j), 0.0f
            ));
        }
    }
    const auto thinned = gs3d::ffi::LodBuilder::dedupe_min_distance(
        planar, 1.5f
    );
    CHECK(thinned.size() <= planar.size() / 2);

    // 4) 非法阈值 / 少于两点：原样返回（不是空集）。
    CHECK(
        gs3d::ffi::LodBuilder::dedupe_min_distance(lattice, 0.0f).size() ==
        lattice.size()
    );
    std::vector<gs3d::data::Gs3dPoint> single{make_point(0.0f, 0.0f, 0.0f)};
    CHECK(gs3d::ffi::LodBuilder::dedupe_min_distance(single, 1.0f).size() == 1);

    // 5) 确定性：同样输入两次必须逐点一致。
    const auto again = gs3d::ffi::LodBuilder::dedupe_min_distance(line, 0.5f);
    CHECK(key_set(again) == key_set(deduped));

    // 6) 与 decimate_voxel 一致：非有限点不参与输出。
    std::vector<gs3d::data::Gs3dPoint> with_nan{
        make_point(0.0f, 0.0f, 0.0f),
        make_point(std::numeric_limits<float>::quiet_NaN(), 0.0f, 0.0f),
        make_point(2.0f, 0.0f, 0.0f),
    };
    const auto filtered =
        gs3d::ffi::LodBuilder::dedupe_min_distance(with_nan, 0.5f);
    REQUIRE(filtered.size() == 2);
    CHECK(filtered[0].x == 0.0f);
    CHECK(filtered[1].x == 2.0f);
}

TEST_CASE("lod chain applies min-distance dedupe on every level") {
    // 真实地形状数据（斜面 + 抖动）：体素质心会出现同列重复点，抽稀后必须均匀。
    const auto points = make_jittered_surface(128, 20260913u);

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 1024;
    config.max_levels = 4;
    REQUIRE(config.min_distance_factor > 0.0f);
    const auto chain = gs3d::ffi::LodBuilder::build(points, config);
    REQUIRE(chain.levels.size() >= 2);

    for (const auto& level : chain.levels) {
        const float radius = level.voxel_size * config.min_distance_factor;
        // 每层输出必须满足最小距离约束（O(n²) 在此规模可接受：≤ 8192 点）。
        double closest = std::numeric_limits<double>::max();
        for (std::size_t i = 0; i < level.points.size(); ++i) {
            for (std::size_t j = i + 1; j < level.points.size(); ++j) {
                const double dx = static_cast<double>(level.points[i].x) -
                                  level.points[j].x;
                const double dy = static_cast<double>(level.points[i].y) -
                                  level.points[j].y;
                const double dz = static_cast<double>(level.points[i].z) -
                                  level.points[j].z;
                closest = std::min(closest, std::sqrt(dx * dx + dy * dy + dz * dz));
            }
        }
        CHECK(closest >= static_cast<double>(radius) * 0.999);
    }
}

TEST_CASE("small datasets produce no levels") {
    const auto points = make_grid(10);  // 100 点

    gs3d::ffi::LodBuildConfig config;
    config.min_points = 150'000;
    const auto chain = gs3d::ffi::LodBuilder::build(points, config);

    // 100 点已低于最粗层阈值：不建链，kernel 直接用 level 0 绘制。
    CHECK(chain.empty());
}
/*
 * 输出身份指纹（不是"两次相等"那种自反断言）：钉住**绝对**指纹，
 * 让"换实现但结果变了"必须变红。
 *
 * 存在理由：后续优化（例如把 decimate_voxel 的节点式 unordered_map 换成
 * 扁平开放寻址表）声称"只是更快、输出逐位相同"。口头声称不可审计，
 * 这条断言可以：它按 (x,y,z,value) 的位模式做 FNV-1a，逐层累计，
 * 任何一个代表点的坐标、顺序或层数变化都会改变指纹。
 *
 * 指纹取自优化前的现网实现（同一 PRNG 种子，可复现）。
 */
TEST_CASE("lod chain output fingerprint is fixed") {
    struct Expect {
        std::size_t count;
        float voxel;  // 精确相等：整条链是确定性算术，这里就是要钉住每一位
        std::uint64_t fp;
    };
    const Expect expected[] = {
        {20597, 1.80267262f, 9792256046550510046ull},
        {5238, 3.60534525f, 1007984142897203656ull},
        {1346, 7.2106905f, 9261938062399692699ull},
    };

    const auto points = make_jittered_surface(256, 20261027u);  // 65536 点
    gs3d::ffi::LodBuildConfig config;
    config.min_points = 1024;
    config.max_levels = 4;
    const auto chain = gs3d::ffi::LodBuilder::build(points, config);

    REQUIRE(chain.levels.size() == 3);
    for (std::size_t l = 0; l < chain.levels.size(); ++l) {
        const auto& lv = chain.levels[l];
        std::uint64_t h = 1469598103934665603ull;
        for (const auto& pt : lv.points) {
            const float f[4] = {pt.x, pt.y, pt.z, pt.value};
            const auto* bytes = reinterpret_cast<const unsigned char*>(f);
            for (std::size_t b = 0; b < sizeof(f); ++b) {
                h ^= bytes[b];
                h *= 0x100000001B3ull;
            }
        }
        INFO("level " << l);
        CHECK(lv.points.size() == expected[l].count);
        CHECK(lv.voxel_size == expected[l].voxel);
        CHECK(h == expected[l].fp);
    }
}
/*
 * 源码形状守卫：LOD 抽稀的热函数不许退回节点式哈希表（B1 的永久判据）。
 *
 * 为什么不用绝对耗时当判据：时间阈值天生依赖机器，本文件所在的性能卡点
 * 也只敢用「抓数量级回归」的松上限。而这次优化的本质是**数据结构选择**——
 * decimate_voxel 曾经是 std::unordered_map<uint64_t,size_t>，10M 点要分配
 * 上百万节点（实测建链 1273ms / 峰值 621MB；扁平表后 750ms / 449MB，
 * 绝对指纹不变）。谁把它"顺手改回 map"都不会改变正确性测试的结果，
 * 只有这条静态判据会立刻变红，且与 CPU 快慢无关。
 *
 * 允许 unordered_map 出现在别的函数（estimate_spacing 等），只禁 decimate_voxel 体内。
 */
TEST_CASE("decimate_voxel keeps a flat hash table (source shape guard)") {
    namespace std_fs = std::filesystem;
    /*
     * 定位被测源文件：__FILE__ 在不同生成器下可能是绝对或相对路径，
     * 所以从「测试文件自身」与「当前工作目录」两条链逐级向上找，
     * 第一个能让 src/ffi/LodBuilder.cpp 存在的祖先目录就是仓库根。
     */
    const std::string rel = "src/ffi/LodBuilder.cpp";
    std_fs::path impl;
    for (std_fs::path base : {std_fs::path(__FILE__).parent_path(),
                              std_fs::current_path()}) {
        for (int up = 0; up < 8 && base.has_relative_path(); ++up) {
            const std_fs::path candidate = base / rel;
            if (std_fs::exists(candidate)) {
                impl = candidate;
                break;
            }
            if (base == base.parent_path()) {
                break;
            }
            base = base.parent_path();
        }
        if (!impl.empty()) {
            break;
        }
    }
    if (impl.empty()) {
        // 源码树不可见（例如只拷了二进制的运行环境）：明确跳过，不伪装成通过。
        WARN("skip [static guard]: LodBuilder.cpp not found from "
             << std_fs::current_path());
        return;
    }

    const std::string text = [&impl] {
        std::ifstream in(impl);
        return std::string{(std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>()};
    }();

    /*
     * decimate_voxel 有两个重载（薄包装 + 真正实现），所以逐个同名函数体都检查：
     * 任何一个退回节点式容器都要变红；而扁平表的关键件必须至少出现在一处实现里。
     */
    const std::string marker = "LodBuilder::decimate_voxel(";
    int bodies = 0;
    bool has_flat_table = false;
    bool has_slot_hash = false;
    bool found_node_container = false;
    for (std::size_t at = text.find(marker); at != std::string::npos;
         at = text.find(marker, at + 1)) {
        const std::size_t body_open = text.find('{', at);
        if (body_open == std::string::npos) {
            break;
        }
        int depth = 0;
        std::size_t body_end = body_open;
        for (; body_end < text.size(); ++body_end) {
            if (text[body_end] == '{') {
                ++depth;
            } else if (text[body_end] == '}') {
                --depth;
                if (depth == 0) {
                    break;
                }
            }
        }
        const std::string raw_body = text.substr(body_open, body_end - body_open);
        const std::string body = strip_comments(raw_body);
        ++bodies;
        if (body.find("unordered_map") != std::string::npos ||
            body.find("unordered_set") != std::string::npos) {
            found_node_container = true;
        }
        has_flat_table |= body.find("slot_index") != std::string::npos;
        has_slot_hash |= body.find("slot_of(") != std::string::npos;
    }
    INFO("找到的 decimate_voxel 函数体数量=" << bodies);
    CHECK(bodies >= 2);
    CHECK_FALSE(found_node_container);
    CHECK(has_flat_table);
    CHECK(has_slot_hash);
}

TEST_CASE("最小距离抽稀在负坐标、格边界和乱序点上与逐点参考一致", "[lod]") {
    using gs3d::data::Gs3dPoint;
    using gs3d::ffi::LodBuilder;
    std::mt19937 random(721);
    std::vector<Gs3dPoint> points;
    for (int i = -16; i <= 16; ++i) {
        const float x = static_cast<float>(i) * 0.5f;
        for (auto p : {x, std::nextafter(x, -32.0f), std::nextafter(x, 32.0f)}) {
            points.push_back({p, 0, 0, static_cast<float>(points.size())});
        }
    }
    const auto sample = [&]() { return static_cast<float>(random() % 2001) * 0.005f - 5.0f; };
    for (int i = 0; i < 900; ++i) {
        points.push_back({sample(), sample(), sample(), static_cast<float>(points.size())});
    }
    constexpr auto high = std::numeric_limits<float>::max();
    points.push_back({high, -high, 0, -1});
    points.push_back({high, -high, 0, -2});
    points.push_back({-high, high, 0, -3});
    for (float radius : {0.04f, 0.5f, 0.7f, 1.0f, 2.25f}) {
        CAPTURE(radius);
        std::shuffle(points.begin(), points.end(), random);
        std::vector<Gs3dPoint> expected;
        for (const auto& p : points) {
            const auto close = [&](const auto& other) {
                const double x = static_cast<double>(p.x) - other.x;
                const double y = static_cast<double>(p.y) - other.y;
                const double z = static_cast<double>(p.z) - other.z;
                return x*x + y*y + z*z < static_cast<double>(radius) * radius;
            };
            if (std::none_of(expected.begin(), expected.end(), close)) expected.push_back(p);
        }
        const auto actual = LodBuilder::dedupe_min_distance(points, radius);
        REQUIRE(actual.size() == expected.size());
        for (std::size_t i = 0; i < expected.size(); ++i) {
            REQUIRE(actual[i].value == expected[i].value);
        }
    }
    const auto finite = LodBuilder::decimate_voxel(points, 0.5f);
    REQUIRE_FALSE(finite.empty());
    for (const auto& p : finite) CHECK(std::isfinite(p.x));
}

TEST_CASE("层级重试耗尽时记录最后一次实际使用的体素边长", "[lod]") {
    std::vector<gs3d::data::Gs3dPoint> points;
    points.reserve(200000);
    // 八段间距样本各自连续且互不重叠，整条测线存在大量重复观测。
    for (int i = 0; i < 200000; ++i) {
        points.push_back(make_point(static_cast<float>(i % 10240), 0, 0));
    }
    const auto chain = gs3d::ffi::LodBuilder::build(points, {});
    REQUIRE(chain.estimated_spacing == 1.0f);
    REQUIRE(chain.levels.size() == 1);
    CHECK(chain.levels.front().points.size() == 10240);
    CHECK(chain.levels.front().voxel_size == 0.25f);
}

TEST_CASE("体素坐标在单精度跨度溢出前完成分箱", "[lod]") {
    const std::vector<gs3d::data::Gs3dPoint> points{
        make_point(-3e38f, 0, 0), make_point(1e38f, 0, 0), make_point(3e38f, 0, 0)
    };
    const auto result = gs3d::ffi::LodBuilder::decimate_voxel(points, 1e38f);
    REQUIRE(result.size() == points.size());
    for (std::size_t i = 0; i < points.size(); ++i) CHECK(result[i].x == points[i].x);
}

TEST_CASE("规则稀疏点恰好填满初始表时保留点序和去重结果", "[lod]") {
    std::vector<gs3d::data::Gs3dPoint> points;
    constexpr std::size_t n = 512 * 512;
    points.reserve(n);
    for (std::size_t i = 0; i < n; ++i) {
        points.push_back({2.0f * static_cast<float>(i % 512),
                          2.0f * static_cast<float>(i / 512), 0, static_cast<float>(i)});
    }
    // 末尾命中扩容前已写入的链。
    points.back() = points.front();
    const auto result = gs3d::ffi::LodBuilder::dedupe_min_distance(points, 1.0f);
    REQUIRE(result.size() == n - 1);
    for (std::size_t i = 0; i < result.size(); ++i) {
        if (result[i].value != static_cast<float>(i)) FAIL("扩容改变了点序");
    }
}
