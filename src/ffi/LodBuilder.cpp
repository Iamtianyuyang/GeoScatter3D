#include "ffi/LodBuilder.hpp"

#include "util/Log.hpp"

#include <algorithm>
#include <bit>
#include <cstdlib>
#include <chrono>
#include <cmath>
#include <limits>
#include <stdexcept>

namespace gs3d::ffi {

namespace {

constexpr float kMinVoxelSize = 1e-6f;

struct Bounds {
    float min_x = std::numeric_limits<float>::max();
    float min_y = std::numeric_limits<float>::max();
    float min_z = std::numeric_limits<float>::max();
    float max_x = std::numeric_limits<float>::lowest();
    float max_y = std::numeric_limits<float>::lowest();
    float max_z = std::numeric_limits<float>::lowest();
    bool valid = false;
};

Bounds compute_bounds(const std::vector<gs3d::data::Gs3dPoint>& points) {
    Bounds bounds;
    for (const auto& point : points) {
        if (!std::isfinite(point.x) || !std::isfinite(point.y) ||
            !std::isfinite(point.z)) {
            continue;
        }
        bounds.min_x = std::min(bounds.min_x, point.x);
        bounds.min_y = std::min(bounds.min_y, point.y);
        bounds.min_z = std::min(bounds.min_z, point.z);
        bounds.max_x = std::max(bounds.max_x, point.x);
        bounds.max_y = std::max(bounds.max_y, point.y);
        bounds.max_z = std::max(bounds.max_z, point.z);
        bounds.valid = true;
    }
    return bounds;
}

/*
 * 体素键：以给定锚点为原点，按体素边长量化到 21 位/轴并打包。
 * 21 位 = 每轴 209 万格，远超单机数据规模；越界时夹取，避免键碰撞引发的
 * 不均匀降采样（宁可合并到边界格，也不产生错误的空间分布）。
 *
 * 锚点由调用方固定传入（而不是每次重算 bbox），是层间点阵对齐的前提。
 */
inline std::uint64_t voxel_axis(float value, float anchor, float cell) {
    constexpr std::uint64_t mask = (1ull << 21) - 1;
    // 常规跨度沿用原来的单精度舍入；两端异号且跨度超过 float 时保留双精度。
    const double span = static_cast<double>(value) - anchor;
    const double delta = std::abs(span) <= std::numeric_limits<float>::max()
        ? static_cast<double>(static_cast<float>(span)) : span;
    const double index = delta / static_cast<double>(cell);
    // 在转整数之前限幅，正区间截断与向下取整一致。
    if (!(index > 0.0)) return 0;
    if (index >= static_cast<double>(mask)) return mask;
    return static_cast<std::uint64_t>(index);
}

// 同一锚点下，所有代表点都在源点包围盒内。每轴最多 2^21 格，乘积不会溢出。
std::uint64_t max_voxel_count(const Bounds& b, float cell) {
    return (voxel_axis(b.max_x, b.min_x, cell) + 1) *
           (voxel_axis(b.max_y, b.min_y, cell) + 1) *
           (voxel_axis(b.max_z, b.min_z, cell) + 1);
}

inline std::uint64_t voxel_key(
    float x, float y, float z,
    float cell,
    const VoxelGridOrigin& origin
) {
    const auto ix = voxel_axis(x, origin.x, cell);
    const auto iy = voxel_axis(y, origin.y, cell);
    const auto iz = voxel_axis(z, origin.z, cell);
    return (ix << 42) | (iy << 21) | iz;
}

// 取乘法散列的高位，使只分布在少数 Z 层上的曲面也能均匀利用槽位。
constexpr std::uint64_t kGoldenRatio64 = 0x9E3779B97F4A7C15ull;

inline std::size_t slot_of(std::uint64_t key, int slot_bits) {
    return static_cast<std::size_t>((key * kGoldenRatio64) >> (64 - slot_bits));
}

// 开放寻址数组只迁移键和源下标，点序、同格链与累加顺序保持不变。
void grow_cell_table(std::vector<std::uint64_t>& keys, std::vector<std::uint32_t>& indices,
                     int& slot_bits) {
    constexpr auto empty = std::numeric_limits<std::uint32_t>::max();
    if (keys.size() > keys.max_size() / 2) {
        throw std::length_error("体素索引超过可寻址内存");
    }
    const auto size = keys.size() * 2;
    std::vector<std::uint64_t> new_keys(size);
    std::vector<std::uint32_t> new_indices(size, empty);
    ++slot_bits;
    for (std::size_t i = 0; i < keys.size(); ++i) {
        if (indices[i] == empty) continue;
        auto pos = slot_of(keys[i], slot_bits);
        while (new_indices[pos] != empty) pos = (pos + 1) & (size - 1);
        new_keys[pos] = keys[i];
        new_indices[pos] = indices[i];
    }
    keys.swap(new_keys);
    indices.swap(new_indices);
}

}  // namespace

std::vector<gs3d::data::Gs3dPoint> LodBuilder::dedupe_min_distance(
    const std::vector<gs3d::data::Gs3dPoint>& points,
    float min_distance
) {
    if (points.size() < 2 || !(min_distance > kMinVoxelSize)) {
        return points;
    }

    const double radius = static_cast<double>(min_distance);
    const double radius_sq = radius * radius;

    // 扁平空间哈希与同格链。槽数至少为点数，插入最后一个点前始终有空槽。
    if (points.size() > std::numeric_limits<std::uint32_t>::max()) return points;
    std::size_t table_size = 1;
    int slot_bits = 0;
    while (table_size < points.size()) {
        table_size <<= 1;
        ++slot_bits;
    }
    std::size_t table_mask = table_size - 1;
    std::size_t occupied = 0;
    // 坐标 → 格下标用乘法（每点 3 次）而不是除法：2.5M 代表点上差别可观。
    const double inverse_radius = 1.0 / radius;
    constexpr std::uint32_t kNoPoint = 0xFFFFFFFFu;
    // 低 21 位相同的远处单元共享链，最终仍以双精度距离判定。
    const auto cell_key = [](std::int64_t ix, std::int64_t iy, std::int64_t iz) {
        constexpr std::uint64_t mask = (1ull << 21) - 1;
        return ((static_cast<std::uint64_t>(ix) & mask) << 42) |
               ((static_cast<std::uint64_t>(iy) & mask) << 21) |
               (static_cast<std::uint64_t>(iz) & mask);
    };
    const auto cell_of = [inverse_radius](float value) {
        const auto index = static_cast<double>(value) * inverse_radius;
        // 极端跨度下相邻可表示浮点值已相距远大于半径，只有同值才可能相邻。
        // 使用其位模式分组，避免将超出 int64 范围的浮点值直接转换为整数。
        if (std::abs(index) >= 0x1p60) {
            return static_cast<std::int64_t>(std::bit_cast<std::uint32_t>(value)) * 2;
        }
        return static_cast<std::int64_t>(std::floor(index));
    };

    std::vector<std::uint64_t> slot_key(table_size, 0);
    std::vector<std::uint32_t> slot_head(table_size, kNoPoint);
    std::vector<std::uint32_t> next_of;
    next_of.reserve(points.size());
    std::vector<gs3d::data::Gs3dPoint> kept;
    kept.reserve(points.size());

    for (const auto& point : points) {
        if (!std::isfinite(point.x) || !std::isfinite(point.y) ||
            !std::isfinite(point.z)) {
            continue;
        }
        const std::int64_t ix = cell_of(point.x);
        const std::int64_t iy = cell_of(point.y);
        const std::int64_t iz = cell_of(point.z);

        // 半径为 r 时，可能命中的细格仅有 i-1、i、i+1。相邻两格合为一格后，
        // 每轴只需查 (i-1) / 2 向下取整及其后一格，将 27 次查表减至 8 次。
        // C++20 有符号右移向负无穷取整，负坐标与零点两侧遵循相同规则。
        const auto x0 = (ix - 1) >> 1;
        const auto y0 = (iy - 1) >> 1;
        const auto z0 = (iz - 1) >> 1;
        bool too_close = false;
        for (auto x = x0; x <= x0 + 1 && !too_close; ++x) {
            for (auto y = y0; y <= y0 + 1 && !too_close; ++y) {
                for (auto z = z0; z <= z0 + 1 && !too_close; ++z) {
                    const std::uint64_t key = cell_key(x, y, z);
                    std::size_t slot = slot_of(key, slot_bits);
                    while (slot_head[slot] != kNoPoint) {
                        if (slot_key[slot] == key) {
                            for (std::uint32_t index = slot_head[slot];
                                 index != kNoPoint;
                                 index = next_of[index]) {
                                const gs3d::data::Gs3dPoint& other =
                                    kept[index];
                                const double ddx =
                                    static_cast<double>(point.x) - other.x;
                                const double ddy =
                                    static_cast<double>(point.y) - other.y;
                                const double ddz =
                                    static_cast<double>(point.z) - other.z;
                                if (ddx * ddx + ddy * ddy + ddz * ddz <
                                    radius_sq) {
                                    too_close = true;
                                    break;
                                }
                            }
                            break;  // 该格已处理（未命中则继续探测）
                        }
                        slot = (slot + 1) & table_mask;
                    }
                }
            }
        }
        if (too_close) {
            continue;
        }
        const std::uint64_t key = cell_key(ix >> 1, iy >> 1, iz >> 1);
        std::size_t slot = slot_of(key, slot_bits);
        while (slot_head[slot] != kNoPoint && slot_key[slot] != key) {
            slot = (slot + 1) & table_mask;
        }
        if (slot_head[slot] == kNoPoint) ++occupied;
        slot_key[slot] = key;
        // 单层代表点规模在百万量级（10M 源数据 4:1 后 ≈ 250 万），uint32 足够。
        next_of.push_back(slot_head[slot]);
        slot_head[slot] = static_cast<std::uint32_t>(kept.size());
        kept.push_back(point);
        // 规则稀疏输入可能每格都只有一个点，接近满表时探测成本会急剧上升。
        if (occupied * 5ull > table_size * 4ull && kept.size() < points.size()) {
            grow_cell_table(slot_key, slot_head, slot_bits);
            table_size = slot_key.size();
            table_mask = table_size - 1;
        }
    }
    return kept;
}

float LodBuilder::estimate_spacing(
    const std::vector<gs3d::data::Gs3dPoint>& points,
    std::size_t sample_size
) {
    if (points.size() < 2 || sample_size < 2) {
        return 0.0f;
    }

    /*
     * 采样必须保持「空间局部性」，不能用等距步长扫描：
     * 规则栅格按行主序存储时，每隔 k 个取一个点会得到一个人造稀疏格点
     * （相邻采样点在空间上相距 k 倍间距），估出的间距会偏大几个数量级，
     * 直接导致降采样过度（真机实测 100 万点被降到 725 点）。
     * 因此改为取若干段连续块：栅格数据块内相邻点即真实邻点；
     * 乱序数据下连续块仍代表局部密度量级。
     */
    constexpr std::size_t kBlocks = 8;
    const std::size_t per_block = std::max<std::size_t>(2, sample_size / kBlocks);
    const std::size_t block_stride =
        std::max<std::size_t>(per_block, points.size() / kBlocks);

    std::vector<const gs3d::data::Gs3dPoint*> sample;
    sample.reserve(per_block * kBlocks);
    for (std::size_t block = 0; block < kBlocks; ++block) {
        const std::size_t begin = std::min(
            points.size() - 1,
            block * block_stride
        );
        const std::size_t end = std::min(points.size(), begin + per_block);
        for (std::size_t i = begin; i < end; ++i) {
            sample.push_back(&points[i]);
        }
    }
    if (sample.size() < 2) {
        return 0.0f;
    }

    double total = 0.0;
    std::size_t counted = 0;
    for (const auto* a : sample) {
        double best = std::numeric_limits<double>::max();
        for (const auto* b : sample) {
            if (a == b) {
                continue;
            }
            const double dx = static_cast<double>(a->x) - b->x;
            const double dy = static_cast<double>(a->y) - b->y;
            const double dz = static_cast<double>(a->z) - b->z;
            const double squared = dx * dx + dy * dy + dz * dz;
            best = std::min(best, squared);
        }
        if (best < std::numeric_limits<double>::max() && best > 0.0) {
            total += std::sqrt(best);
            ++counted;
        }
    }
    if (counted == 0) {
        return 0.0f;
    }
    return static_cast<float>(total / static_cast<double>(counted));
}

std::vector<gs3d::data::Gs3dPoint> LodBuilder::decimate_voxel(
    const std::vector<gs3d::data::Gs3dPoint>& points,
    float voxel_size,
    std::uint64_t* occupied_cells
) {
    if (occupied_cells != nullptr) {
        *occupied_cells = 0;
    }
    if (points.empty() || !(voxel_size > kMinVoxelSize)) {
        return points;
    }
    const Bounds bounds = compute_bounds(points);
    if (!bounds.valid) {
        return points;
    }
    const VoxelGridOrigin origin{bounds.min_x, bounds.min_y, bounds.min_z};
    return decimate_voxel(points, voxel_size, occupied_cells, origin);
}

std::vector<gs3d::data::Gs3dPoint> LodBuilder::decimate_voxel(
    const std::vector<gs3d::data::Gs3dPoint>& points,
    float voxel_size,
    std::uint64_t* occupied_cells,
    const VoxelGridOrigin& origin
) {
    if (occupied_cells != nullptr) {
        *occupied_cells = 0;
    }
    if (points.empty() || !(voxel_size > kMinVoxelSize)) {
        return points;
    }

    /*
     * 体素内取质心，而不是「保留第一个点」。
     *
     * 保留首点会把点吸附到体素栅格的单元角落上：在斜面/曲面上，代表点会聚成
     * 规整的栅格点阵，屏幕上就是一块块的方格（真机 LOD 模式可见的接缝感）。
     * 质心化后点落回单元中心，各层都是同一套栅格、只有疏密差异，表面恢复平滑。
     * 其余属性（颜色等）沿用该单元遇到的第一个点。
     *
     * 单元划分只用调用方给的 origin（不重算 bbox）：同一条 LOD 链的所有层共用
     * 同一锚点，层内单元边界落在 origin + k × voxel 上，层间才能对齐。
     *
     * 用与输入顺序一致的下标分配保持输出顺序可复现（扁平表同样满足：
     * 首次出现的键按输入顺序领号，表内部布局不参与输出顺序），
     * 避免直接遍历 unordered_map 带来的不确定顺序。
     */
    /*
     * 扁平开放寻址表替代节点式 unordered_map。
     *
     * 动机（不是风格偏好）：本层入口在 10M 点时要产生上百万个唯一体素，
     * 节点式表意味着上百万次分配 + 指针追逐；同一个事实已在下面
     * dedupe_min_distance 的注释里量过一次（“真机 10M 数据上这一步要 5.0s”），
     * 但当时只改了 dedupe，没改同样热的 decimate。
     *
     * 为什么输出逐位不变：语义与 try_emplace(key, output.size()) 完全一致——
     * 键首次出现时按输入顺序领取 output 下标，累加顺序仍是输入顺序，
     * 最后质心归约只遍历 output，与表的内部布局无关。
     * 判据：LodBuilderTests「lod chain output fingerprint is fixed」钉住绝对指纹。
     */
    constexpr std::uint32_t kNoIndex = 0xFFFFFFFFu;
    int slot_bits = 4;  // 至少 16 槽
    while ((std::uint64_t{1} << slot_bits) < points.size() / 2 + 16) {
        ++slot_bits;
    }
    std::size_t table_size = std::size_t{1} << slot_bits;
    std::vector<std::uint64_t> slot_key(table_size, 0);
    std::vector<std::uint32_t> slot_index(table_size, kNoIndex);

    struct Accumulator {
        double sx = 0.0;
        double sy = 0.0;
        double sz = 0.0;
        std::uint64_t count = 0;
    };

    std::vector<gs3d::data::Gs3dPoint> output;
    std::vector<Accumulator> accumulators;
    output.reserve(points.size() / 2 + 16);
    accumulators.reserve(points.size() / 2 + 16);

    /*
     * 表满到 70% 就加倍重建。实际数据里很少触发（体素收敛使唯一体素
     * 远少于点数，10M 合成栅格只占 24%），但不触发不能靠运气：
     * 线性探测在负载 1.0 时会死循环。
     */
    for (const auto& point : points) {
        if (!std::isfinite(point.x) || !std::isfinite(point.y) ||
            !std::isfinite(point.z)) {
            continue;
        }
        const std::uint64_t key =
            voxel_key(point.x, point.y, point.z, voxel_size, origin);

        std::size_t pos = slot_of(key, slot_bits);
        while (true) {
            const std::uint32_t found = slot_index[pos];
            if (found == kNoIndex) {
                if (output.size() >= std::size_t{kNoIndex}) {
                    // > 42 亿个唯一体素 = 单份数据 68GB 以上，不可能到这里；
                    // 真到的时候宁可不开启降采样，也不能静默截断下标。
                    return points;
                }
                const auto index = static_cast<std::uint32_t>(output.size());
                slot_key[pos] = key;
                slot_index[pos] = index;
                output.push_back(point);
                accumulators.push_back(Accumulator{});
                Accumulator& fresh = accumulators[index];
                fresh.sx = static_cast<double>(point.x);
                fresh.sy = static_cast<double>(point.y);
                fresh.sz = static_cast<double>(point.z);
                fresh.count = 1;
                if ((output.size() * 10ull) >= (table_size * 7ull)) {
                    grow_cell_table(slot_key, slot_index, slot_bits);
                    table_size = slot_key.size();
                }
                break;
            }
            if (slot_key[pos] == key) {
                Accumulator& accumulator = accumulators[found];
                accumulator.sx += static_cast<double>(point.x);
                accumulator.sy += static_cast<double>(point.y);
                accumulator.sz += static_cast<double>(point.z);
                ++accumulator.count;
                break;
            }
            pos = (pos + 1) & (table_size - 1);
        }
    }

    for (std::size_t index = 0; index < output.size(); ++index) {
        const Accumulator& accumulator = accumulators[index];
        if (accumulator.count <= 1) {
            continue;
        }
        const double inverse = 1.0 / static_cast<double>(accumulator.count);
        output[index].x = static_cast<float>(accumulator.sx * inverse);
        output[index].y = static_cast<float>(accumulator.sy * inverse);
        output[index].z = static_cast<float>(accumulator.sz * inverse);
    }

    if (output.empty()) {
        // 所有点都非有限：不做降采样（与单层入口一致），而不是产出一个空层。
        return points;
    }

    if (occupied_cells != nullptr) {
        *occupied_cells = output.size();
    }
    return output;
}

LodChain LodBuilder::build(
    const std::vector<gs3d::data::Gs3dPoint>& points,
    const LodBuildConfig& config
) {
    const auto started = std::chrono::steady_clock::now();
    LodChain chain;
    if (points.size() < 2) {
        return chain;
    }

    const auto spacing_started = std::chrono::steady_clock::now();
    chain.estimated_spacing = estimate_spacing(points, config.spacing_sample);
    const double trace_spacing_ms = std::chrono::duration<double, std::milli>(
                                        std::chrono::steady_clock::now() - spacing_started
                                    ).count();
    if (!(chain.estimated_spacing > kMinVoxelSize)) {
        // 点重合或退化：不做降采样（画面上本来就只有一个点）。
        return chain;
    }
    const float spacing = chain.estimated_spacing;
    float effective_spacing = spacing;

    // 栅格锚点全局唯一：取首层（即源数据）的 bbox 最小角，所有层共用。
    // 若每层各自重算 bbox，降采样后的范围收缩会让原点逐层漂移，层间错位。
    const Bounds global_bounds = compute_bounds(points);
    chain.grid_origin = VoxelGridOrigin{
        global_bounds.min_x, global_bounds.min_y, global_bounds.min_z
    };

    const std::vector<gs3d::data::Gs3dPoint>* source = &points;
    /*
     * 临时取证用（GS3D_LOD_TRACE=1 才打印）：建链 1.1s 到底花在 decimate 还是
     * dedupe、每层重试了几次。不开关时只多几个累加器，不改变任何输出。
     */
    int trace_levels = 0;
    int trace_attempts = 0;
    double trace_decimate_ms = 0.0;
    double trace_dedupe_ms = 0.0;
    const bool trace = std::getenv("GS3D_LOD_TRACE") != nullptr;
    for (std::size_t level = 0; level < config.max_levels; ++level) {
        if (source->size() <= config.min_points) {
            break;
        }
        // 体素边长按 2 的幂增长：level1=2×间距, level2=4×间距 …
        // 自纠正分支会用 voxel/=2 反推 effective_spacing，故层间比值恒为 2。
        const auto scale = std::ldexp(1.0f, static_cast<int>(level + 1));
        float voxel = effective_spacing * scale;
        const auto floor_points = std::max<std::uint64_t>(config.min_points / 4, 1000);
        std::vector<gs3d::data::Gs3dPoint> decimated;
        constexpr int max_attempts = 4;
        for (int attempt = 0; attempt < max_attempts; ++attempt) {
            // 即便每个格子都有点也达不到下限时，直接重试下一档。最后一次始终实算。
            const bool can_retry = attempt + 1 < max_attempts && voxel > effective_spacing;
            if (can_retry && max_voxel_count(global_bounds, voxel) < floor_points) {
                voxel *= 0.5f;
                effective_spacing = voxel / scale;
                continue;
            }
            const auto t_dec0 = std::chrono::steady_clock::now();
            decimated = decimate_voxel(
                *source, voxel, nullptr, chain.grid_origin
            );
            if (trace) {
                trace_attempts += 1;
                trace_decimate_ms += std::chrono::duration<double, std::milli>(
                                         std::chrono::steady_clock::now() -
                                         t_dec0)
                                         .count();
            }
            /*
             * 体素质心之后再抽稀一次（见 min_distance_factor）：
             * 2.5D 曲面被 z 边界切碎的同一列会吐出多个靠得很近的代表点，
             * 屏幕上就是 1-2-1-2 的疏密交替。必须放在下面的预算/自纠正判断
             * 之前 —— floor 检查认的是最终点数。
             *
             * 永远不会被绘制的层跳过抽稀（见 min_distance_max_points）。
             */
            if ((!can_retry || decimated.size() >= floor_points) &&
                config.min_distance_factor > 0.0f &&
                (config.min_distance_max_points == 0 ||
                 static_cast<std::uint64_t>(decimated.size()) <=
                     config.min_distance_max_points)) {
                const auto t_dd0 = std::chrono::steady_clock::now();
                decimated = dedupe_min_distance(
                    decimated, voxel * config.min_distance_factor
                );
                if (trace) {
                    trace_dedupe_ms +=
                        std::chrono::duration<double, std::milli>(
                            std::chrono::steady_clock::now() - t_dd0)
                            .count();
                }
            }
            /*
             * 自纠正：若一次降到远低于预算的量级（典型原因：间距估计偏大，
             * 或数据分布不均匀），逐步减半体素边长重试，而不是直接把
             * 可用层跳过——否则链会断在“全量”与“几乎没有点”之间。
             */
            // 保留最后一次实际构建的边长，不能在退出重试时再减半。
            if (decimated.size() >= floor_points || !can_retry) {
                break;
            }
            voxel *= 0.5f;
            // 用纠正后的体素反推更可信的间距，保持后续层等比。
            effective_spacing = voxel / scale;
        }
        if (decimated.empty()) {
            break;
        }
        if (static_cast<double>(decimated.size()) >
            static_cast<double>(source->size()) * config.min_reduction) {
            // 降采样失效（数据在该分辨率下已无冗余）：停止建链。
            break;
        }

        LodLevel lod_level;
        lod_level.voxel_size = voxel;
        if (trace) {
            trace_levels += 1;
        }
        lod_level.source_point_count =
            static_cast<std::uint64_t>(source->size());
        lod_level.points = std::move(decimated);
        chain.levels.push_back(std::move(lod_level));
        // 必须在 push_back 之后取元素地址：先前写法指向被 move 的局部对象，
        // 下一级会把空集当成输入，链在第一级就断掉（真机表现为只有 2 层）。
        source = &chain.levels.back().points;
    }

    if (trace) {
        gs3d::util::log::info()
            << "[LOD-TRACE] spacing_ms=" << trace_spacing_ms
            << " levels=" << trace_levels
            << " attempts=" << trace_attempts
            << " decimate_ms=" << trace_decimate_ms
            << " dedupe_ms=" << trace_dedupe_ms << "\n";
    }

    chain.build_ms = std::chrono::duration<double, std::milli>(
                         std::chrono::steady_clock::now() - started
                     ).count();
    return chain;
}

}  // namespace gs3d::ffi
