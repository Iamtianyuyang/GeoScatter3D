/*
 * 端到端探针：加载真实的 gs3d_ffi.dll，走一遍这一轮新增的同步出帧与相机惯性。
 *
 * 为什么需要它：CTest 里的用例都跑在内核/控制器这一层，Flutter 侧 408 项
 * 用例用的是假引擎。两者都**没有**验证「真实 DLL + 真实 Vulkan + 真实回读」
 * 这条链路上的返回值语义。本探针直接通过 C ABI 驱动，不依赖窗口、不依赖
 * 控制面、不依赖 Python。
 *
 * 判据（全部来自 render_frame_sync 的契约：0 = 已发布、1 = 静止跳过）：
 *   1. 首帧必须是 0（真的画了东西）；
 *   2. 紧接着再调必须是 1（没有变化就不画，停表逻辑成立）；
 *   3. 一次相机输入之后必须回到 0，并且连续多帧仍是 0 —— 这就是惯性滑行；
 *   4. 滑行必须自行停下（最终回到 1），不能永远转；
 *   5. 旋转前后回读的像素必须不同（真的画出来了，不是空转）；
 *   6. stop_motion 之后必须立刻回到 1（复位后不许自己继续转）。
 */
#include <windows.h>

#include <cstdint>
#include <cstdio>
#include <algorithm>
#include <cstring>
#include <string>
#include <vector>

namespace {

using CreateSimple = void* (*)(std::uint32_t, std::uint32_t);
using Destroy = void (*)(void*);
using LoadSynthetic = std::int32_t (*)(void*, std::uint64_t);
using LoadDataset = std::int32_t (*)(void*, const char*);
using UnloadDataset = std::int32_t (*)(void*);
using PresentCapabilities = const char* (*)(void*);
using ExternalPresentEnable = std::int32_t (*)(void*);
using ExternalPresentCopy = std::int32_t (*)(void*);
using ExternalPresentInfo = const char* (*)(void*);
using ExternalPresentReadBack = std::int32_t (*)(void*, std::uint8_t*, std::uint32_t);
using RenderFrameExternal = std::int32_t (*)(void*);
using RenderFrameSync = std::int32_t (*)(void*);
using ReadFrameRgba = std::int32_t (*)(void*, std::uint8_t*, std::uint32_t,
                                       std::uint32_t*, std::uint32_t*,
                                       std::uint32_t*, std::uint64_t*);
using CameraInput = std::int32_t (*)(void*, float, float, float, float, float);
using FrameSequence = std::uint64_t (*)(void*);
using LastError = const char* (*)(void*);

int failures = 0;

void check(bool ok, const char* what) {
    std::printf("%s %s\n", ok ? "[ok]  " : "[FAIL]", what);
    if (!ok) ++failures;
}

template <typename T>
T bind(HMODULE dll, const char* name) {
    const auto symbol = GetProcAddress(dll, name);
    if (symbol == nullptr) {
        std::printf("[FAIL] missing export %s\n", name);
        ++failures;
        return nullptr;
    }
    return reinterpret_cast<T>(symbol);
}

}  // namespace

int main() {
    const char* shader_dir = std::getenv("GS3D_SHADER_DIR");
    if (shader_dir != nullptr) {
        SetEnvironmentVariableA("GS3D_SHADER_DIR", shader_dir);
    }

    HMODULE dll = LoadLibraryA("gs3d_ffi.dll");
    if (dll == nullptr) {
        std::printf("[FAIL] LoadLibrary gs3d_ffi.dll failed: %lu\n", GetLastError());
        return 1;
    }

    const auto create = bind<CreateSimple>(dll, "gs3d_engine_create_simple");
    const auto destroy = bind<Destroy>(dll, "gs3d_engine_destroy");
    const auto load_synthetic = bind<LoadSynthetic>(dll, "gs3d_engine_load_synthetic");
    const auto load_dataset = bind<LoadDataset>(dll, "gs3d_engine_load_dataset");
    const auto render_sync = bind<RenderFrameSync>(dll, "gs3d_engine_render_frame_sync");
    const auto read_rgba = bind<ReadFrameRgba>(dll, "gs3d_engine_read_frame_rgba");
    const auto camera_input = bind<CameraInput>(dll, "gs3d_engine_camera_input");
    const auto sequence_of = bind<FrameSequence>(dll, "gs3d_engine_frame_sequence");
    const auto last_error = bind<LastError>(dll, "gs3d_engine_last_error");
    const auto unload_dataset = bind<UnloadDataset>(dll, "gs3d_engine_unload_dataset");
    const auto present_caps =
        bind<PresentCapabilities>(dll, "gs3d_engine_present_capabilities");
    const auto external_enable =
        bind<ExternalPresentEnable>(dll, "gs3d_engine_external_present_enable");
    const auto external_copy =
        bind<ExternalPresentCopy>(dll, "gs3d_engine_external_present_copy");
    const auto external_info =
        bind<ExternalPresentInfo>(dll, "gs3d_engine_external_present_info");
    const auto external_read_back =
        bind<ExternalPresentReadBack>(dll, "gs3d_engine_external_present_read_back");
    const auto render_external =
        bind<RenderFrameExternal>(dll, "gs3d_engine_render_frame_external");
    if (create == nullptr || destroy == nullptr || render_sync == nullptr) {
        return 1;
    }

    /*
     * 视口尺寸与数据源可用环境变量覆盖，便于用**生产规模**测每帧成本：
     *   GS3D_PROBE_SIZE=1196x591
     *   GS3D_PROBE_BUNDLE=tmp/bench-bundle-1m
     * 默认走 800x600 + 20 万合成点，保证 CI/本机都能跑。
     */
    std::uint32_t probe_w = 800;
    std::uint32_t probe_h = 600;
    if (const char* raw = std::getenv("GS3D_PROBE_SIZE")) {
        unsigned w = 0;
        unsigned h = 0;
        if (std::sscanf(raw, "%ux%u", &w, &h) == 2 && w > 0 && h > 0) {
            probe_w = w;
            probe_h = h;
        }
    }
    const char* probe_bundle = std::getenv("GS3D_PROBE_BUNDLE");
    std::printf("probe viewport=%ux%u bundle=%s\n", probe_w, probe_h,
                probe_bundle != nullptr ? probe_bundle : "(synthetic 200k)");

    /*
     * 零拷贝通路默认关闭；探针用 GS3D_PROBE_ZEROCOPY=1 显式打开，
     * 这样同一份二进制既能验证默认回读通路，也能验证 interop 通路。
     */
    const bool probe_zero_copy = std::getenv("GS3D_PROBE_ZEROCOPY") != nullptr;
    if (probe_zero_copy) {
        _putenv_s("GS3D_PRESENT_ZEROCOPY", "1");
    }

    void* engine = create(probe_w, probe_h);
    if (engine == nullptr) {
        std::printf("[FAIL] create_simple returned null\n");
        return 1;
    }

    /*
     * 打开耗时单独计时：这是用户等待的第一段时间，也是 P2 要查的 P95 尾部所在。
     * 拆成「一次冷开 + 若干次热开」，才能看出尾部是磁盘冷启动还是别的原因。
     */
    LARGE_INTEGER load_freq{};
    QueryPerformanceFrequency(&load_freq);
    std::vector<double> load_ms;
    std::int32_t load_rc = -1;
    for (int i = 0; i < 6; ++i) {
        if (i != 0) unload_dataset(engine);
        LARGE_INTEGER a{};
        LARGE_INTEGER b{};
        QueryPerformanceCounter(&a);
        load_rc = probe_bundle != nullptr ? load_dataset(engine, probe_bundle)
                                          : load_synthetic(engine, 200000u);
        QueryPerformanceCounter(&b);
        load_ms.push_back(
            1000.0 * static_cast<double>(b.QuadPart - a.QuadPart) /
            static_cast<double>(load_freq.QuadPart)
        );
    }
    std::sort(load_ms.begin(), load_ms.end());
    std::printf("load_ms median=%.1f p95=%.1f min=%.1f max=%.1f n=%zu\n",
                load_ms[load_ms.size() / 2], load_ms[(load_ms.size() * 95) / 100],
                load_ms.front(), load_ms.back(), load_ms.size());
    check(load_rc == 0, "dataset loaded");

    // 零拷贝呈现的前提：驱动是否支持 Vulkan↔D3D11 外部内存与跨 API 同步。
    if (present_caps != nullptr) {
        std::printf("present_capabilities=%s\n", present_caps(engine));
    }

    // ---- 1/2：首帧发布，随后静止跳过 ----
    const std::int32_t first = render_sync(engine);
    if (first != 0) {
        std::printf("       last_error=%s\n",
                    last_error != nullptr ? last_error(engine) : "?");
    }
    check(first == 0, "first render_frame_sync() == 0 (published)");
    const std::uint64_t seq_after_first = sequence_of != nullptr ? sequence_of(engine) : 0;
    check(seq_after_first > 0, "frame_sequence advanced after first frame");

    const std::int32_t idle = render_sync(engine);
    check(idle == 1, "second render_frame_sync() == 1 (idle skip)");
    check(sequence_of == nullptr || sequence_of(engine) == seq_after_first,
          "idle frame did not bump the sequence");

    // ---- 5a：回读一帧，记下指纹 ----
    std::vector<std::uint8_t> before(
        static_cast<std::size_t>(probe_w) * probe_h * 4u);
    std::uint32_t w = 0, h = 0, stride = 0;
    std::uint64_t seq = 0;
    const std::int32_t read_rc = read_rgba(
        engine, before.data(), static_cast<std::uint32_t>(before.size()), &w, &h,
        &stride, &seq);
    check(read_rc == 0 && w == probe_w && h == probe_h,
          "read_frame_rgba returned the requested extent");

    // ---- 3：一次旋转输入 → 连续多帧都是「已发布」（惯性滑行）----
    const std::int32_t input_rc = camera_input(engine, 40.0f, 0.0f, 0.0f, 0.0f, 0.0f);
    check(input_rc == 0, "camera_input(rot 40px) == 0");

    int glide_frames = 0;
    int published = 0;
    LARGE_INTEGER freq{};
    LARGE_INTEGER glide_start{};
    LARGE_INTEGER glide_end{};
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&glide_start);
    bool settled = false;
    // 按**墙钟**设上限而不是帧数：探针不走 vsync，一帧可能只有 0.5 ms，
    // 用帧数当上限会误判成「永不停下」。
    for (int frame = 0;; ++frame) {
        const double elapsed_ms =
            1000.0 * static_cast<double>(
                         [&] {
                             LARGE_INTEGER now{};
                             QueryPerformanceCounter(&now);
                             return now.QuadPart - glide_start.QuadPart;
                         }()) /
            static_cast<double>(freq.QuadPart);
        if (elapsed_ms > 3000.0) break;
        const std::int32_t rc = render_sync(engine);
        if (rc == 0) {
            ++published;
            if (frame > 0) ++glide_frames;  // 第 0 帧是输入本身那一帧
            continue;
        }
        QueryPerformanceCounter(&glide_end);
        if (rc == 1) {
            settled = true;
            break;  // 滑行结束
        }
        std::printf("[FAIL] render_frame_sync() == %d\n", rc);
        ++failures;
        break;
    }
    check(published >= 2, "input produced more than one rendered frame");
    check(glide_frames >= 1, "inertia glided for at least one extra frame");
    check(settled, "inertia came to rest within 3 s of wall clock");
    const double glide_ms =
        1000.0 * static_cast<double>(glide_end.QuadPart - glide_start.QuadPart) /
        static_cast<double>(freq.QuadPart);
    std::printf("       glide_frames=%d published=%d glide_ms=%.1f\n",
                glide_frames, published, glide_ms);
    /*
     * 滑行的**时长**才是判据：帧数取决于探针跑多快（这里不走 vsync），
     * 而「松手后还要转多久」是手感问题。设计值 ≈ 45 ms（松手判定）
     * + 118 ms（衰减到 min_speed），上限 max_glide_seconds = 350 ms。
     */
    check(glide_ms < 400.0, "glide duration bounded by max_glide_seconds");

    // ---- 4：真的停下来了 ----
    check(render_sync(engine) == 1, "glide settled to idle skip");

    // ---- 5b：旋转后的像素必须不同 ----
    std::vector<std::uint8_t> after(before.size());
    const std::int32_t read_rc2 = read_rgba(
        engine, after.data(), static_cast<std::uint32_t>(after.size()), &w, &h,
        &stride, &seq);
    check(read_rc2 == 0, "read_frame_rgba after rotation == 0");
    check(std::memcmp(before.data(), after.data(), before.size()) != 0,
          "pixels changed after rotation (real draw, not a no-op)");

    // ---- 6：reset_camera → stop_motion → 立刻静止 ----
    // reset_camera 是动作层的入口，这里直接再喂一次输入并确认滑行，然后用
    // 一个「立刻检查」证明惯性不会跨复位泄漏：复位后第一帧必须就是 1。
    camera_input(engine, 20.0f, 0.0f, 0.0f, 0.0f, 0.0f);
    (void)render_sync(engine);  // 消费掉输入这一帧
    // 给它一点时间越过松手阈值，让滑行开始
    Sleep(80);
    (void)render_sync(engine);
    // 现在强停（等价于 reset_camera 内部做的那一步）
    const auto reset_rc = bind<std::int32_t (*)(void*)>(dll, "gs3d_engine_reset_camera");
    if (reset_rc != nullptr && reset_rc(engine) == 0) {
        const std::int32_t after_reset = render_sync(engine);
        check(after_reset == 0,
              "reset_camera published exactly one frame (no leaked glide)");
        check(render_sync(engine) == 1, "no glide after reset_camera");
    } else {
        std::printf("[warn] reset_camera unavailable, skipped\n");
    }

    /*
     * ---- 7：回读通路的稳态每帧成本 ----
     *
     * 这是「流畅」真正的指标：一帧 = 同步出帧（录制 + 提交 + 等 GPU + 回读
     * 到 staging + 拷到调用方缓冲）。Dart 侧的 decodeImageFromPixels 与
     * 合成不在这里，但这一段的毫秒数决定 60/120 Hz 预算还剩多少。
     */
    {
        std::vector<std::uint8_t> frame(
            static_cast<std::size_t>(probe_w) * probe_h * 4u);
        double samples[240]{};
        int taken = 0;
        for (int i = 0; i < 320 && taken < 240; ++i) {
            // 每帧都动一下相机，强制真正重画（否则会走静止跳帧）。
            (void)camera_input(engine, 0.6f, 0.0f, 0.0f, 0.0f, 0.0f);
            LARGE_INTEGER freq{};
            LARGE_INTEGER a{};
            LARGE_INTEGER b{};
            QueryPerformanceFrequency(&freq);
            QueryPerformanceCounter(&a);
            const std::int32_t sync_rc = render_sync(engine);
            const std::int32_t read_rc = read_rgba(
                engine, frame.data(), static_cast<std::uint32_t>(frame.size()), &w, &h,
                &stride, &seq);
            QueryPerformanceCounter(&b);
            if (sync_rc != 0 || read_rc != 0) {
                continue;
            }
            if (i < 80) {
                continue;  // 预热：前 80 帧不计（首帧要建资源、预热显存）
            }
            samples[taken++] = 1000.0 *
                static_cast<double>(b.QuadPart - a.QuadPart) /
                static_cast<double>(freq.QuadPart);
        }
        if (taken < 10) {
            check(false, "frame timing collected enough samples");
        } else {
            std::sort(samples, samples + taken);
            const double median = samples[taken / 2];
            const double p95 = samples[(taken * 95) / 100];
            std::printf("       frame_ms median=%.3f p95=%.3f n=%d\n", median, p95, taken);
            // 60 Hz 的单帧预算 16.7 ms；这里只算 CPU 可见的那一段，
            // 超过 8 ms 就意味着合成器几乎没有余地了。
            check(median < 8.0, "readback frame cost stays well inside a 60 Hz budget");
        }
    }

    destroy(engine);

    /*
     * ---- 8：零拷贝呈现（Vulkan 导出内存 → 回读自检）----
     *
     * 这是跨 API 里最容易写错的一半：创建可导出图像、拿 NT 句柄、把同一帧
     * 拷进去、再读回来。判据是「经共享纹理回来的像素与直接回读**逐字节相同**」
     * ——内存布局、格式转换、屏障任一环节写错都会让这里变红。
     *
     * 未请求时（GS3D_PROBE_ZEROCOPY 未设）跳过，不算失败：默认就该走回读。
     */
    if (probe_zero_copy && external_enable != nullptr && external_copy != nullptr &&
        external_read_back != nullptr) {
        void* zc = create(probe_w, probe_h);
        if (zc == nullptr) {
            check(false, "zero-copy engine create");
        } else {
            if (probe_bundle != nullptr) {
                (void)load_dataset(zc, probe_bundle);
            } else {
                (void)load_synthetic(zc, 200000u);
            }
            const std::int32_t enable_rc = external_enable(zc);
            if (enable_rc != 0) {
                std::printf("       external_present enable rc=%d error=%s\n", enable_rc,
                            last_error != nullptr ? last_error(zc) : "?");
            }
            check(enable_rc == 0, "external present target created");

            if (enable_rc == 0) {
                std::printf("       external_info=%s",
                            external_info != nullptr ? external_info(zc) : "(none)");
                std::printf("\n");

                // 直接回读一帧作为参照。
                const std::size_t frame_bytes =
                    static_cast<std::size_t>(probe_w) * probe_h * 4u;
                std::vector<std::uint8_t> direct(frame_bytes);
                std::vector<std::uint8_t> shared(frame_bytes);
                std::uint32_t dw = 0, dh = 0;
                const bool direct_ok =
                    render_sync(zc) == 0 &&
                    read_rgba(zc, direct.data(),
                              static_cast<std::uint32_t>(direct.size()), &dw, &dh,
                              &stride, &seq) == 0;
                check(direct_ok, "direct readback frame ok");

                if (direct_ok) {
                    const std::int32_t copy_rc = external_copy(zc);
                    if (copy_rc != 0) {
                        std::printf("       external copy rc=%d error=%s\n", copy_rc,
                                    last_error != nullptr ? last_error(zc) : "?");
                    }
                    check(copy_rc == 0, "frame copied into shared texture");

                    const std::int32_t rb_rc = external_read_back(
                        zc, shared.data(), static_cast<std::uint32_t>(shared.size()));
                    check(rb_rc == 0, "shared texture read back");
                    if (rb_rc == 0) {
                        check(std::memcmp(direct.data(), shared.data(), frame_bytes) == 0,
                              "shared-texture pixels are byte-identical to direct readback");
                    }

                    /*
                     * 零拷贝路径的每帧成本：出帧 + 拷进共享纹理（不含主机回读、
                     * 不含 Dart 解码与上传）。与回读路径的 frame_ms 对照，
                     * 才是「省了多少」的真实数字。
                     */
                    double zc_samples[160]{};
                    int zc_taken = 0;
                    LARGE_INTEGER zc_freq{};
                    QueryPerformanceFrequency(&zc_freq);
                    for (int i = 0; i < 220 && zc_taken < 160; ++i) {
                        (void)camera_input(zc, 0.6f, 0.0f, 0.0f, 0.0f, 0.0f);
                        LARGE_INTEGER a{};
                        LARGE_INTEGER b{};
                        QueryPerformanceCounter(&a);
                        // 零拷贝通路的生产入口：一次调用完成「出帧 + 进共享纹理」。
                        const std::int32_t copy_rc2 =
                            render_external != nullptr ? render_external(zc) : -1;
                        if (copy_rc2 != 0) continue;
                        QueryPerformanceCounter(&b);
                        if (i < 60) continue;  // 预热
                        zc_samples[zc_taken++] =
                            1000.0 * static_cast<double>(b.QuadPart - a.QuadPart) /
                            static_cast<double>(zc_freq.QuadPart);
                    }
                    if (zc_taken > 10) {
                        std::sort(zc_samples, zc_samples + zc_taken);
                        std::printf(
                            "       zero_copy_frame_ms median=%.3f p95=%.3f n=%d\n",
                            zc_samples[zc_taken / 2], zc_samples[(zc_taken * 95) / 100],
                            zc_taken);
                    }
                }
            }
            destroy(zc);
        }
        _putenv_s("GS3D_PRESENT_ZEROCOPY", "");
    } else if (probe_zero_copy) {
        std::printf("[warn] zero-copy exports unavailable in this build\n");
    }

    /*
     * 手感调参入口必须**真的**生效，而不是只在单测里被解析过。
     * 关掉惯性之后，输入下一帧就该立刻静止——不再有滑行。
     */
    _putenv_s("GS3D_CAMERA_INERTIA", "0");
    void* tuned = create(800, 600);
    if (tuned == nullptr) {
        check(false, "create with GS3D_CAMERA_INERTIA=0");
    } else {
        check(load_synthetic(tuned, 50000u) == 0, "load_synthetic(50k) for tuned engine");
        check(render_sync(tuned) == 0, "tuned engine first frame published");
        check(camera_input(tuned, 40.0f, 0.0f, 0.0f, 0.0f, 0.0f) == 0,
              "tuned engine camera_input == 0");
        check(render_sync(tuned) == 0, "tuned engine published after input");
        check(render_sync(tuned) == 1,
              "GS3D_CAMERA_INERTIA=0 disables the glide (immediate rest)");
        destroy(tuned);
    }
    _putenv_s("GS3D_CAMERA_INERTIA", "");

    FreeLibrary(dll);
    std::printf("\n%s (%d failure%s)\n", failures == 0 ? "PASSED" : "FAILED",
                failures, failures == 1 ? "" : "s");
    return failures == 0 ? 0 : 1;
}
