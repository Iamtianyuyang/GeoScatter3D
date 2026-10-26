/*
 * 无头呈现吞吐卡点（[perf][benchmark]）。
 *
 * 为什么需要它：2026-10-26 那次「回读比渲染还慢」的缺陷（staging 选中了
 * write-combined 主机内存，copy_read 14.6ms > gpu_wait 12.1ms，实测带宽
 * 0.20–0.40 GB/s）在既有测试里完全测不出来——所有正确性用例都只看返回值，
 * 而 fps 又被显示器 vsync 封顶，看不出单帧成本。
 *
 * 不自研计时框架：直接复用引擎自己的读数（EngineHost::last_render_ms 与
 * HeadlessRenderKernel::ViewportState 的 gpu_wait_ms / copy_read_ms /
 * copy_keep_ms / readback_bytes），数据集用内核内置的 load_synthetic，
 * 因此本用例不依赖窗口、不依赖前台、也不依赖外部 profiler。
 *
 * 阈值怎么定的（关键是**不要**拿绝对毫秒当硬指标）：
 *   - 主判据用「CPU 读回读缓冲的有效带宽」。它是**内存性质**的比值，
 *     机器之间差别的只是倍数：WC 实测 0.20–0.40 GB/s，cached 实测 7–22 GB/s。
 *     取下界 2.0 GB/s —— 距 WC 侧 5–10 倍、距 cached 侧 3.5 倍余量，
 *     共享 GPU / 降频 / 后台负载都不至于误报，而 WC 回归必然被抓住。
 *   - 辅判据用一个很松的绝对上限（中位帧耗时 ≤ 60ms）：只用来抓
 *     「挂死级」的性能灾难，不去精确约束帧率，避免在慢机器上假红。
 *
 * 换机器/换驱动后阈值怎么更新：跑一次本用例，读它打印的
 *   GS3D_BENCH frames=… bytes=… median_total_ms=… median_gpu_ms=…
 *   median_read_ms=… median_keep_ms=… read_gbps=…
 * 机器可读行，把新基线写进下面的 kXxx 常量，并在提交信息里说明
 * 测量日期与 GPU 型号；**禁止**为了让失败变绿而放宽容忍（见 AGENTS.md §四.2）。
 *
 * CI 能不能跑：.github/workflows/windows-build.yml 的 runner 没有可用的
 * Vulkan 运行时，本用例会走 start() 失败分支**主动跳过**（打 WARN 后返回），
 * 因此它实际是**本地/自托管 GPU 机器的卡点**；CI 上它恒为通过但不构成性能证据。
 */
#include "ffi/EngineHost.hpp"
#include "ffi/HeadlessRenderKernel.hpp"

#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <cstdint>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <vector>

#ifndef GS3D_TEST_SHADER_DIR
#define GS3D_TEST_SHADER_DIR ""
#endif

namespace {

// ── 基线阈值（见文件头注释的定法与更新方式）────────────────────────────────
// 测量基线：2026-10-26，NVIDIA GeForce RTX 4070，1280×720 离屏 + 20 万点合成数据
//   本用例实测（cached staging，即已修复状态）：
//     median_total_ms 0.192–0.219  gpu 0.094–0.096  read 0.043–0.057
//     keep 0.024–0.029  to_ui 0.032–0.044  read_gbps 14.9–20.0   → 93 断言全通过
//   阴性对照（临时禁用 cached 优先，退回旧选法）：
//     median_total_ms 2.093（慢 10.9×）read 1.854  read_gbps 0.463
//     → 本用例的 read_gbps>=2.0 与 read<=gpu*8 两条断言确实变红，
//       证明阈值有鉴别力，不是"永远绿的装饰"。
//   真机 UI 侧（100 万点、1264×681）历史读数：修复前 read 14.5–15.8ms/0.20–0.40GB/s，
//   修复后 0.15–0.17ms/19–22GB/s。
inline constexpr double kMinReadBandwidthGBPerSec = 2.0;
inline constexpr double kMaxMedianFrameMs = 60.0;
// 每帧自留副本（copy_keep）必须≈ 0：取证走 staging 当前帧，不再每帧多拷一轮。
// 尺寸选 1280x720 是为了让它有鉴别力——回归样本（每帧 assign 一份）在该尺寸下
// keep 约 0.35ms，会被 0.20ms 上限抓住。
inline constexpr double kMaxMedianKeepMs = 0.20;
// 预热帧：第一帧含管线/显存分配一次性开销，不计入中位数
//
// 下面三个量改为“默认值不变 + 环境变量旋钮”。原因：实测发现
// 24 帧的样本下 median_gpu_ms 跳机间极差 38%、median_total_ms 27%，
// 拿它判“≥5% 改善”就是自欺。旋钮让取证能拉到几百帧而不改变
// 默认卡点语义（不设环境变量时与历史完全一致）。
//   GS3D_BENCH_WARMUP / GS3D_BENCH_FRAMES / GS3D_BENCH_POINTS
inline /*constexpr*/ const int kWarmupFrames = [] {
    const char* v = std::getenv("GS3D_BENCH_WARMUP");
    return (v && *v) ? std::atoi(v) : 6;
}();
inline /*constexpr*/ const int kMeasuredFrames = [] {
    const char* v = std::getenv("GS3D_BENCH_FRAMES");
    return (v && *v) ? std::atoi(v) : 24;
}();
inline /*constexpr*/ const std::uint64_t kSyntheticPoints = [] {
    const char* v = std::getenv("GS3D_BENCH_POINTS");
    return (v && *v) ? std::strtoull(v, nullptr, 10) : 200'000ULL;
}();

/// 最小值：延迟类基准的抗噪统计量。跳机/后台任务只会把单帧
/// 抽高不会抽低，所以“最好一帧”比中位数更能反映代码变化。
[[nodiscard]] double min_of(std::vector<double> values) {
    if (values.empty()) return 0.0;
    return *std::min_element(values.begin(), values.end());
}

[[nodiscard]] double median(std::vector<double> values) {
    if (values.empty()) return 0.0;
    std::sort(values.begin(), values.end());
    const std::size_t mid = values.size() / 2;
    return values.size() % 2 == 0
               ? 0.5 * (values[mid - 1] + values[mid])
               : values[mid];
}

}  // namespace

TEST_CASE("headless readback path keeps host memory bandwidth and frame cost bounded",
          "[perf][benchmark]") {
    gs3d::ffi::EngineHost host;
    gs3d::ffi::HeadlessRenderKernel::Config config;
    config.width = 1280;
    config.height = 720;
    config.enable_validation = false;
    const std::filesystem::path shader_dir(GS3D_TEST_SHADER_DIR);
    if (std::filesystem::exists(shader_dir / "point.vert.spv")) {
        config.shader_dir = shader_dir.string();
    }

    /*
     * 启动分解（免费：只多三次 steady_clock）。
     * 真机实测 Popen→控制面可见 ≈1.11s，但 Runner 日志没时间戳，无法归因；
     * 把引擎侧 start/load/首帧 单独量出来，才能判断那 1.1s 里有多少是 Vulkan 初始化。
     */
    const auto t_start0 = std::chrono::steady_clock::now();
    const int start_rc = host.start(config);
    const double start_ms = std::chrono::duration<double, std::milli>(
                                std::chrono::steady_clock::now() - t_start0)
                                .count();
    if (start_rc != 0) {
        // 无 Vulkan 运行时（CI 容器、无 GPU 的机器）：跳过而不是假红。
        // 但跳过必须留下原因，不能让人误以为性能已验证。
        WARN("skip [perf]: no Vulkan runtime on this machine; last_error="
             << host.last_error());
        return;
    }

    const auto t_load0 = std::chrono::steady_clock::now();
    REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
                return kernel.load_synthetic(kSyntheticPoints);
            }) == 0);
    const double load_ms = std::chrono::duration<double, std::milli>(
                               std::chrono::steady_clock::now() - t_load0)
                               .count();

    /*
     * 预算旋钮（GS3D_BENCH_BUDGET）。没它这个基准测不到顶点通路：自动预算 =
     * 像素/6（1280×720 约 153k），实测无论源是 20 万、100 万还是 1000 万点，
     * drawn 都被 LOD 选到 ≤162k，帧成本完全拉不开（0.52–0.60ms）。
     * 想拿“点数敏感度”排序候选，必须能把预算顶上去。
     */
    if (const char* b = std::getenv("GS3D_BENCH_BUDGET"); b && *b) {
        const auto budget = std::strtoull(b, nullptr, 10);
        REQUIRE(host.invoke([budget](gs3d::ffi::HeadlessRenderKernel& k) {
                    k.set_point_budget(budget);
                    return 0;
                }) == 0);
    }

    /*
     * 基准必须显式强制每帧都画：否则静止跳帧会让它“没活干也拿到一串数字”，
     * 而 no_frame 拓不到这种情况（见下面 skip_eligible 探针的注释）。
     * 断言 force_render 下 skip_eligible 必须始终为 0，防止开关失效后失真。
     */
    const bool force_render = true;
    REQUIRE(host.invoke([force_render](gs3d::ffi::HeadlessRenderKernel& kernel) {
                kernel.set_always_render(force_render);
                return 0;
            }) == 0);

    // 回读一帧需要的缓冲：留 4 倍余量，避免 view_scale 之类改动把测试挤爆。
    std::vector<std::uint8_t> buffer(
        static_cast<std::size_t>(config.width) * config.height * 4u * 4u);

    std::vector<double> total_ms;
    std::vector<double> gpu_ms;
    std::vector<double> read_ms;
    std::vector<double> keep_ms;
    std::vector<double> to_ui_ms;
    std::uint64_t readback_bytes = 0;
    std::uint64_t drawn_points = 0;
    int skipped = 0;
    int no_frame = 0;
    int ui_reads = 0;
    int skip_eligible = 0;

    for (int i = 0; i < kWarmupFrames + kMeasuredFrames; ++i) {
        REQUIRE(host.request_frame() == 0);
        /*
         * request_frame 只是往渲染线程投递任务，立即读会什什么也读不到
         * （第一版基准就因为 24 帧全被跳过而 total_ms 为空）。再 invoke 一次
         * 空任务作为屏障：任务队列 FIFO，它返回时这一帧一定已经发布。
         */
        REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel&) { return 0; }) ==
                0);

        std::uint32_t w = 0;
        std::uint32_t h = 0;
        std::uint32_t stride = 0;
        std::uint64_t sequence = 0;
        // read_frame_rgba 走的是前台每帧真正付出的那一跳（channel copy），
        // 所以必须调用它，否则 to_ui_ms 永远是 0、基准只覆盖了一半通路。
        const int copy_rc = host.read_frame_rgba(
            buffer.data(), static_cast<std::uint32_t>(buffer.size()), &w, &h,
            &stride, &sequence);

        if (i < kWarmupFrames) {
            continue;
        }
        // 帧真出了没有，看 host 的计时是否被写过（>0 即本帧真跑过）。
        // 不用 channel 返回值当门：它区分的是「有没有新帧可取」，
        // 而主判据（copy_read 带宽）在 render_rgba 里就已产生，不依赖这一跳。
        const double frame_ms = host.last_render_ms();
        if (frame_ms <= 0.0) {
            ++no_frame;
            continue;
        }
        // FrameChannel::copy 的语义是 0=成功、-1=参数非法、-2=无新帧
        // （见 EngineHostTests 里的现有断言），跟“正数才是成功”相反。
        if (copy_rc == 0) {
            ++ui_reads;
            to_ui_ms.push_back(host.last_to_ui_ms());
        }
        total_ms.push_back(frame_ms);
        /*
         * 跳帧探针（永久字段 skip_eligible）：问内核“画完这一帧后，下一帧可不可跳过”。
         * 为什么需要它：EngineHost 跳过渲染时不会刷新 last_render_ms，
         * 而基准的 no_frame 判据看的是“这一跳耗时>0”——静止跳帧下它会保留
         * 上一帧的正数，于是“根本没画”会被当成“画得很快”悄悄通过。
         */
        skip_eligible += host.invoke([&](gs3d::ffi::HeadlessRenderKernel& kernel) {
                         return kernel.can_skip_frame() ? 1 : 0;
                     }) == 1
                     ? 1
                     : 0;
        REQUIRE(host.invoke([&](gs3d::ffi::HeadlessRenderKernel& kernel) {
                    const auto viewport = kernel.viewport_state();
                    gpu_ms.push_back(viewport.gpu_wait_ms);
                    read_ms.push_back(viewport.copy_read_ms);
                    keep_ms.push_back(viewport.copy_keep_ms);
                    readback_bytes = viewport.readback_bytes;
                    drawn_points = kernel.lod_state().drawn_points;
                    return 0;
                }) == 0);
    }

    REQUIRE_FALSE(total_ms.empty());
    // 屏障后仍一帧都没出，就是通路真的坏了，不能拿部分样本继续算中位数。
    CHECK(no_frame == 0);
    CHECK(ui_reads > 0);
    /*
     * 强制出帧开着时，内核一次都不应该“判定可跳过”。
     * 不为 0 说明 set_always_render 失效——那本用例会开始统计“根本没画”的帧，
     * 读数会好看但毫无意义，所以在这里直接变红。
     */
    CHECK(skip_eligible == 0);
    REQUIRE_FALSE(read_ms.empty());
    REQUIRE(readback_bytes > 0);

    const double med_total = median(total_ms);
    const double med_gpu = median(gpu_ms);
    const double med_read = median(read_ms);
    const double med_keep = median(keep_ms);
    const double med_to_ui = median(to_ui_ms);
    const double read_gbps =
        med_read > 0.0
            ? static_cast<double>(readback_bytes) / (med_read / 1000.0) /
                  (1024.0 * 1024.0 * 1024.0)
            : 0.0;

    // 机器可读基线行：更新阈值就抄这一行。
    // min_* 与 median_* 都给：跨机/跳机比较用 min（抗噪），卡点阀值用 median（保守）。
    std::printf(
        "GS3D_BENCH frames=%zu bytes=%llu drawn=%llu "
        "median_total_ms=%.3f median_gpu_ms=%.3f median_read_ms=%.3f "
        "median_keep_ms=%.3f median_to_ui_ms=%.3f read_gbps=%.3f "
        "min_total_ms=%.3f min_gpu_ms=%.3f min_read_ms=%.3f "
        "start_ms=%.1f load_ms=%.1f first_frame_ms=%.3f "
        "warmup=%d points=%llu budget=%llu "
        "skip_eligible=%d always_render=%d "
        "ui_reads=%d no_frame=%d\n",
        total_ms.size(), static_cast<unsigned long long>(readback_bytes),
        static_cast<unsigned long long>(drawn_points), med_total, med_gpu,
        med_read, med_keep, median(to_ui_ms), read_gbps,
        min_of(total_ms), min_of(gpu_ms), min_of(read_ms),
        start_ms, load_ms, total_ms.empty() ? 0.0 : total_ms.front(), kWarmupFrames,
        static_cast<unsigned long long>(kSyntheticPoints),
        static_cast<unsigned long long>(
            std::getenv("GS3D_BENCH_BUDGET")
                ? std::strtoull(std::getenv("GS3D_BENCH_BUDGET"), nullptr, 10)
                : 0ULL),
        skip_eligible, force_render ? 1 : 0,
        ui_reads, no_frame);
    std::fflush(stdout);
    (void)skipped;

    // 主判据：CPU 读回读缓冲的带宽。write-combined 回归（0.20–0.40 GB/s）
    // 一定低于此值，cached 路径（实测 7–22 GB/s）远高于此值。
    CHECK(read_gbps >= kMinReadBandwidthGBPerSec);
    // 辅判据：只抓挂死级的绝对上限，不做帧率精确约束。
    CHECK(med_total <= kMaxMedianFrameMs);
    // 结构不变量：每帧不应再多拷一份自留副本（见 kMaxMedianKeepMs 注释）。
    CHECK(med_keep <= kMaxMedianKeepMs);
    // 结构不变量：搬运不应远超渲染本身。WC 事故里 read 是 gpu 的 2 倍以上，
    // 这里给到 8 倍容忍（不同驱动下 GPU 时间本身很短，比值会天然放大）。
    if (med_gpu > 0.05) {
        CHECK(med_read <= med_gpu * 8.0);
    }
}

/*
 * 静止跳帧的门控行为（B2 的功能判据，与性能数字分开测）。
 *
 * 要证明的是两件事，缺一都会造成严重故障：
 *   1) 画面没变时确实可以不画（否则 78.7% 空闲 CPU 省不掉）；
 *   2) 任何一次变更都必须立刻取消这个"可以不画"（否则画面冻结 —— 用户表现为
 *      "转不动/调了没反应"，比慢一百倍更糟）。
 * 因此每个会改变输出的入口都要被断言覆盖是不现实的（24 个），
 * 这里挑三类代表：数据集、相机、渲染参数；完整覆盖由
 * EngineHostTests 的静态守卫（每个公开可变方法必须 touch_scene 或显式豁免）兜底。
 */
TEST_CASE("idle frame skip engages when nothing changes and disarms on change") {
    gs3d::ffi::EngineHost host;
    gs3d::ffi::HeadlessRenderKernel::Config config;
    config.width = 320;
    config.height = 200;
    const std::filesystem::path shader_dir(GS3D_TEST_SHADER_DIR);
    if (std::filesystem::exists(shader_dir / "point.vert.spv")) {
        config.shader_dir = shader_dir.string();
    }
    if (host.start(config) != 0) {
        WARN("skip [perf]: no Vulkan runtime on this machine; last_error="
             << host.last_error());
        return;
    }

    const auto frames_rendered = [&host] {
        return host.invoke([&](gs3d::ffi::HeadlessRenderKernel& kernel) {
            return static_cast<int>(kernel.viewport_state().frames_rendered);
        });
    };
    const auto can_skip = [&host] {
        return host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
                   return kernel.can_skip_frame() ? 1 : 0;
               }) == 1;
    };

    // 明确关掉强制出帧：本用例测的就是门控本身。
    REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
                kernel.set_always_render(false);
                return 0;
            }) == 0);
    REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
                return kernel.load_synthetic(2000);
            }) == 0);

    REQUIRE(host.request_frame() == 0);
    REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel&) { return 0; }) == 0);
    const int after_first = frames_rendered();
    CHECK(after_first >= 1);
    CHECK(can_skip());  // 画完且无变更 → 允许跳过

    // 再要一帧：应当被跳过，帧计数不前进。
    REQUIRE(host.request_frame() == 0);
    REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel&) { return 0; }) == 0);
    CHECK(frames_rendered() == after_first);

    /*
     * 三类变更各自都必须立刻取消"可以不画"。
     * 这里刻意不共用一个循环：漏掉任何一类的失效原因都不同
     * （数据集=换内容，相机=换视点，渲染参数=换外观），报错时要能分辨。
     */
    SECTION("dataset change disarms skip") {
        REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
                    return kernel.load_synthetic(4000);
                }) == 0);
    }
    SECTION("camera change disarms skip") {
        REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
                    return kernel.camera_input(3.0f, 0.0f, 0.0f, 0.0f, 0.0f);
                }) == 0);
    }
    SECTION("render parameter change disarms skip") {
        host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
            kernel.set_point_size(3.0f);
            return 0;
        });
    }
    SECTION("background change disarms skip") {
        host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
            kernel.set_background(0.2f, 0.3f, 0.4f, 1.0f);
            return 0;
        });
    }
    CHECK_FALSE(can_skip());

    // 而且"不可跳过"必须真的变成新帧，不只是标志位。
    REQUIRE(host.request_frame() == 0);
    REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel&) { return 0; }) == 0);
    CHECK(frames_rendered() > after_first);
}
