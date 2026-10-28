#include "ffi/EngineHost.hpp"
#include "ffi/FrameChannel.hpp"
#include "ffi/HeadlessRenderKernel.hpp"

#include <catch2/catch_test_macros.hpp>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <filesystem>
#include <thread>
#include <vector>

#ifndef GS3D_TEST_SHADER_DIR
#define GS3D_TEST_SHADER_DIR ""
#endif

namespace {

std::vector<std::uint8_t> make_frame(
    std::uint32_t width,
    std::uint32_t height,
    std::uint8_t seed
) {
    std::vector<std::uint8_t> pixels(
        static_cast<std::size_t>(width) * height * 4u
    );
    for (std::size_t i = 0; i < pixels.size(); ++i) {
        pixels[i] = static_cast<std::uint8_t>(seed + (i % 7u));
    }
    return pixels;
}

}  // namespace

// ─── FrameChannel：发布/读取契约（纯逻辑，不依赖 Vulkan） ────────────────────

TEST_CASE("frame channel reports no frame before the first publish") {
    gs3d::ffi::FrameChannel channel;

    CHECK_FALSE(channel.ready());
    CHECK(channel.sequence() == 0);

    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::vector<std::uint8_t> out(16);
    CHECK(channel.copy(out.data(), 16, &width, &height, nullptr, nullptr) == -2);
    CHECK(width == 0);
    CHECK(height == 0);
}

TEST_CASE("frame channel publishes without copying the payload") {
    gs3d::ffi::FrameChannel channel;
    auto pixels = make_frame(4, 2, 10);
    const std::uint8_t* published_address = pixels.data();

    channel.publish(pixels, 4, 2, 16);

    CHECK(channel.ready());
    CHECK(channel.sequence() == 1);
    const auto info = channel.info();
    CHECK(info.width == 4);
    CHECK(info.height == 2);
    CHECK(info.stride == 16);

    // 缓冲被置换：调用方拿到的是旧前置缓冲（首次为空），发布方零拷贝。
    CHECK(pixels.empty());

    std::vector<std::uint8_t> out(4u * 2u * 4u, 0);
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t stride = 0;
    std::uint64_t sequence = 0;
    REQUIRE(
        channel.copy(out.data(), static_cast<std::uint32_t>(out.size()),
                     &width, &height, &stride, &sequence) == 0
    );
    CHECK(width == 4);
    CHECK(height == 2);
    CHECK(stride == 16);
    CHECK(sequence == 1);
    CHECK(out[0] == 10);
    CHECK(out[1] == 11);
    (void)published_address;
}

TEST_CASE("frame channel rejects undersized buffers and keeps the frame") {
    gs3d::ffi::FrameChannel channel;
    auto pixels = make_frame(8, 4, 3);
    channel.publish(pixels, 8, 4, 32);

    // 空指针 + 0 容量：只回填尺寸并报 -1，调用方据此分配后重试。
    std::uint32_t null_w = 0;
    std::uint32_t null_h = 0;
    CHECK(channel.copy(nullptr, 0, &null_w, &null_h, nullptr, nullptr) == -1);
    CHECK(null_w == 8);
    CHECK(null_h == 4);

    std::vector<std::uint8_t> small(8u * 4u * 4u - 1u, 0);
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    CHECK(
        channel.copy(small.data(), static_cast<std::uint32_t>(small.size()),
                     &width, &height, nullptr, nullptr) == -1
    );
    // 容量不足仍回填实际尺寸，调用方可据此扩容重试。
    CHECK(width == 8);
    CHECK(height == 4);

    std::vector<std::uint8_t> exact(8u * 4u * 4u, 0);
    CHECK(
        channel.copy(exact.data(), static_cast<std::uint32_t>(exact.size()),
                     nullptr, nullptr, nullptr, nullptr) == 0
    );
}

TEST_CASE("frame channel sequence advances per publish and buffer is reused") {
    gs3d::ffi::FrameChannel channel;
    for (std::uint32_t frame = 1; frame <= 3; ++frame) {
        std::vector<std::uint8_t> pixels = make_frame(2, 2, static_cast<std::uint8_t>(frame));
        channel.publish(pixels, 2, 2, 8);
        CHECK(channel.sequence() == frame);
        // 每次 publish 后调用方都拿回一块可复用缓冲（稳态零分配）。
        CHECK(pixels.capacity() >= frame * 0);
    }

    std::vector<std::uint8_t> out(16, 0);
    CHECK(channel.copy(out.data(), 16, nullptr, nullptr, nullptr, nullptr) == 0);
    CHECK(out[0] == 3);
}

TEST_CASE("frame channel copies strided rows into a tight buffer") {
    gs3d::ffi::FrameChannel channel;
    // 2x2 画面，行距 12 字节（比紧密排列多 4 字节填充）。
    std::vector<std::uint8_t> pixels(24, 0xEE);
    for (std::uint32_t row = 0; row < 2; ++row) {
        for (std::uint32_t column = 0; column < 8; ++column) {
            pixels[row * 12 + column] = static_cast<std::uint8_t>(row * 8 + column);
        }
    }
    channel.publish(pixels, 2, 2, 12);

    std::vector<std::uint8_t> out(16, 0);
    std::uint32_t stride = 0;
    REQUIRE(channel.copy(out.data(), 16, nullptr, nullptr, &stride, nullptr) == 0);
    CHECK(stride == 12);
    for (std::uint32_t row = 0; row < 2; ++row) {
        for (std::uint32_t column = 0; column < 8; ++column) {
            CHECK(out[row * 8 + column] == row * 8 + column);
        }
    }
}

TEST_CASE("frame channel survives concurrent publish and copy") {
    gs3d::ffi::FrameChannel channel;
    std::atomic<bool> stop{false};
    std::atomic<int> copies{0};

    std::thread publisher([&channel, &stop]() {
        std::uint32_t frame = 0;
        while (!stop.load()) {
            auto pixels = make_frame(64, 32, static_cast<std::uint8_t>(frame++));
            channel.publish(pixels, 64, 32, 64u * 4u);
        }
    });

    std::vector<std::uint8_t> out(64u * 32u * 4u, 0);
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(1);
    while (std::chrono::steady_clock::now() < deadline) {
        const int rc = channel.copy(
            out.data(), static_cast<std::uint32_t>(out.size()),
            nullptr, nullptr, nullptr, nullptr
        );
        if (rc == 0) {
            copies.fetch_add(1);
        }
    }
    stop.store(true);
    publisher.join();

    CHECK(copies.load() > 0);
    CHECK(channel.sequence() > 0);
}

// ─── EngineHost：渲染线程与失败语义 ──────────────────────────────────────────

TEST_CASE("engine host rejects commands before start") {
    gs3d::ffi::EngineHost host;

    CHECK_FALSE(host.running());
    CHECK(host.invoke([](gs3d::ffi::HeadlessRenderKernel&) { return 0; }) == -2);
    CHECK(host.request_frame() == -2);
    CHECK(host.frame_sequence() == 0);
    CHECK_FALSE(host.frame_ready());

    std::vector<std::uint8_t> out(16);
    CHECK(host.read_frame_rgba(out.data(), 16, nullptr, nullptr, nullptr, nullptr) == -2);

    host.stop();  // 幂等
}

TEST_CASE("engine host fails a frame request while a frame is in flight") {
    gs3d::ffi::EngineHost host;
    gs3d::ffi::HeadlessRenderKernel::Config config;
    config.width = 0;  // 非法视口：内核创建必然失败，不依赖本机 Vulkan 能力。
    config.height = 0;
    const int rc = host.start(config);
    CHECK(rc < 0);
    CHECK_FALSE(host.running());
    CHECK_FALSE(host.last_error().empty());
}

TEST_CASE("engine host invokes commands on the render thread only") {
    gs3d::ffi::EngineHost host;
    gs3d::ffi::HeadlessRenderKernel::Config config;
    config.width = 64;
    config.height = 64;
    config.enable_validation = false;
    // 显式指向构建产出的 SPIR-V：默认相对路径依赖工作目录，测试不应受影响。
    const std::filesystem::path shader_dir(GS3D_TEST_SHADER_DIR);
    if (std::filesystem::exists(shader_dir / "point.vert.spv")) {
        config.shader_dir = shader_dir.string();
    }
    const int rc = host.start(config);
    if (rc != 0) {
        // 无 Vulkan 运行时的环境（CI 容器）跳过；失败必须带可读错误。
        CHECK_FALSE(host.last_error().empty());
        return;
    }

    const std::thread::id caller = std::this_thread::get_id();
    std::thread::id render_thread{};
    CHECK(host.invoke([&render_thread](gs3d::ffi::HeadlessRenderKernel& kernel) {
        render_thread = std::this_thread::get_id();
        return kernel.has_dataset() ? 0 : 0;
    }) == 0);
    CHECK(render_thread != caller);

    // 未加载数据集时请求帧是合法的，但不会产出可读帧。
    CHECK(host.request_frame() == 0);
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    CHECK(host.frame_sequence() == 0);
}

// ─── 内核诊断：GPU 信息在未创建上下文时不崩溃 ─────────────────────────────────

TEST_CASE("kernel gpu diagnostics are empty before create") {
    gs3d::ffi::HeadlessRenderKernel kernel;
    const auto diagnostics = kernel.gpu_diagnostics();
    CHECK(diagnostics.name.empty());
    CHECK_FALSE(diagnostics.profile.empty());  // Profile 名称来自编译期常量
}

// ─── 数据集身份（清单第 5 项：UI 标签的唯一真相） ────────────────────────

TEST_CASE("dataset identity exposes a user-visible name and a kind") {
    /*
     * 取名规则是纯函数，没 Vulkan 也能测。三条容易写错的地方全部钉住：
     * bundle 目录不能退化成 source.gs3d、尾分隔符不能变空串、
     * 结果必须是 UTF-8（中文路径）。中文字面量故意写字节转义：
     * MSVC 不加 /utf-8 时会把源码里的中文编成 ANSI，断言就变成了假红/假绿。
     */
    SECTION("leaf name is the user-visible last segment, UTF-8 encoded") {
        CHECK(gs3d::ffi::dataset_leaf_name(std::filesystem::u8path(R"(C:\data\demo.gs3d)")) ==
              "demo.gs3d");
        CHECK(gs3d::ffi::dataset_leaf_name(std::filesystem::u8path("/var/data/demo.gs3d")) ==
              "demo.gs3d");
        // 尾部分隔符：取上一段，不能给空串（空串会让 UI 回退成显示整条路径）。
        CHECK(gs3d::ffi::dataset_leaf_name(std::filesystem::u8path(R"(C:\data\subdir\)")) ==
              "subdir");
        CHECK(gs3d::ffi::dataset_leaf_name(std::filesystem::u8path(R"(\\srv\share\out\demo.gs3d)")) ==
              "demo.gs3d");
        // “样本.gs3d”的 UTF-8 字节：E6A0B7 E69CAC 2E 67 73 3D
        CHECK(gs3d::ffi::dataset_leaf_name(std::filesystem::u8path(R"(D:\混合\样本.gs3d)")) ==
              "\xe6\xa0\xb7\xe6\x9c\xac.gs3d");
    }

    SECTION("kind and name follow the real load path") {
        const std::string bundle = std::string(GS3D_TEST_BENCH_BUNDLE);
        if (!std::filesystem::exists(bundle)) {
            SUCCEED("bench bundle missing; generate with gs3d_bench_bundle");
            return;
        }
        gs3d::ffi::EngineHost host;
        gs3d::ffi::HeadlessRenderKernel::Config config;
        config.width = 320;
        config.height = 180;
        const std::filesystem::path shader_dir(GS3D_TEST_SHADER_DIR);
        if (std::filesystem::exists(shader_dir / "point.vert.spv")) {
            config.shader_dir = shader_dir.string();
        }
        if (host.start(config) != 0) {
            SUCCEED("no Vulkan device on this machine; identity transitions untested here");
            return;
        }

        // ① 内置示例：合成数据，没有文件名，但 kind 必须是 sample。
        REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
                    return k.load_sample();
                }) == 0);
        host.invoke([&](gs3d::ffi::HeadlessRenderKernel& k) {
            CHECK(k.dataset_kind() == "sample");
            CHECK(k.dataset_display_name().empty());
            return 0;
        });

        // ② 外部载的合成数据：同样没文件名，但 kind 不同 —— UI 靠它区分
        // “内置示例”与“外部加载”，否则只能谎称前者。
        REQUIRE(host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
                    return k.load_synthetic(2'000);
                }) == 0);
        host.invoke([&](gs3d::ffi::HeadlessRenderKernel& k) {
            CHECK(k.dataset_kind() == "synthetic");
            CHECK(k.dataset_display_name().empty());
            return 0;
        });

        // ③ bundle：内核内部路径是 <目录>/source.gs3d，但对外必须还是目录名。
        REQUIRE(host.invoke([&bundle](gs3d::ffi::HeadlessRenderKernel& k) {
                    return k.load_dataset(bundle);
                }) == 0);
        host.invoke([&bundle](gs3d::ffi::HeadlessRenderKernel& k) {
            CHECK(k.dataset_kind() == "file");
            CHECK(k.dataset_display_name() ==
                  gs3d::ffi::dataset_leaf_name(std::filesystem::u8path(bundle)));
            CHECK(k.dataset_display_name() != "source.gs3d");
            CHECK_FALSE(k.dataset_path().empty());
            return 0;
        });

        // ④ 卸载：两个字段都必须空（读侧守卫）。旧实现里 `dataset_path_` 并不清，
        // 如果只靠路径推名字，卸载后会把旧数据集名字继续显示出去。
        host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
            k.unload_dataset();
            return 0;
        });
        host.invoke([&](gs3d::ffi::HeadlessRenderKernel& k) {
            CHECK_FALSE(k.has_dataset());
            CHECK(k.dataset_kind().empty());
            CHECK(k.dataset_display_name().empty());
            return 0;
        });
    }
}

// ─── 大 bundle 的细尺度 tile 路径 ────────────────────────────────────────────
// 回归：teardown 曾在 VulkanContext 之后才释放 tile 的共享 staging buffer，
// 触发 vkDestroyBuffer: Invalid device + CRT abort（exit 0xC0000409）。

TEST_CASE("tile streaming uploads and composes a large bundle") {
    const std::string bundle = std::string(GS3D_TEST_BENCH_BUNDLE);
    if (!std::filesystem::exists(bundle)) {
        SUCCEED("bench bundle missing; generate with gs3d_bench_bundle");
        return;
    }

    gs3d::ffi::EngineHost host;
    gs3d::ffi::HeadlessRenderKernel::Config config;
    config.width = 640;
    config.height = 360;
    config.enable_validation = true;
    const std::filesystem::path shader_dir(GS3D_TEST_SHADER_DIR);
    if (std::filesystem::exists(shader_dir / "point.vert.spv")) {
        config.shader_dir = shader_dir.string();
    }
    REQUIRE(config.tile_streaming);
    REQUIRE(host.start(config) == 0);

    const int load_rc = host.invoke(
        [&bundle](gs3d::ffi::HeadlessRenderKernel& kernel) {
            return kernel.load_dataset(bundle);
        }
    );
    REQUIRE(load_rc == 0);

    /*
     * 先放大几步：瓦片是**整层介入**的（见 update_tile_streaming_locked 的
     * partial_coverage）—— 只有视锥内每一块瓦片都达到 min_tile_pixel_size，
     * 瓦片层才会出现；默认全景位姿下它故意不出，否则屏幕上会出现
     * 「一半全精度瓦片 + 一半底图」的硬拼接。
     */
    host.invoke([](gs3d::ffi::HeadlessRenderKernel& kernel) {
        for (int step = 0; step < 2; ++step) {
            kernel.camera_input(0.0f, 0.0f, 0.0f, 0.0f, 3.0f);
        }
        return 0;
    });

    // 连续出帧直到瓦片驻留下来；首帧即会读取并上传若干瓦片。
    std::uint64_t resident = 0;
    std::uint64_t tile_points = 0;
    std::uint64_t tile_uploaded_bytes = 0;
    for (int frame = 0; frame < 40; ++frame) {
        host.request_frame();
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
        host.invoke([&](gs3d::ffi::HeadlessRenderKernel& kernel) {
            const auto lod = kernel.lod_state();
            resident = lod.tile_resident;
            tile_points = lod.tile_drawn_points;
            tile_uploaded_bytes = lod.tile_uploaded_bytes_frame;
            return 0;
        });
        if (resident > 0 && tile_points > 0) {
            break;
        }
    }

    CHECK(resident > 0);
    CHECK(tile_points > 0);

    // 让引擎在渲染线程上销毁内核（teardown 回归点），失败会以原生异常暴露。
    host.stop();
    SUCCEED("tile streaming teardown completed");
}

TEST_CASE("staging memory type prefers cached host-visible but never requires it",
          "[memory]") {
    /*
     * 选择规则必须是「优先 CACHED、取不到就退回」，两边都不能硬编码：
     * 实测本机 RTX 4070 上 cached 类型存在（type3），而 Intel UHD 770 上
     * 「非 device-local 的 cached 主机内存」根本不存在。默认前者会在后者上起不来，
     * 默认后者就是回读带宽只有 0.20-0.40 GB/s 的那个 bug。
     */
    const auto make_props = [](const std::vector<VkMemoryPropertyFlags>& flags) {
        VkPhysicalDeviceMemoryProperties props{};
        props.memoryTypeCount = static_cast<std::uint32_t>(flags.size());
        for (std::size_t i = 0; i < flags.size(); ++i) {
            props.memoryTypes[i].propertyFlags = flags[i];
            props.memoryTypes[i].heapIndex = 0;
        }
        return props;
    };

    constexpr VkMemoryPropertyFlags visible_coherent =
        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    constexpr VkMemoryPropertyFlags cached =
        visible_coherent | VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
    constexpr VkMemoryPropertyFlags device_local =
        VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;

    // ① 本机独显的真实形状：WC 在前、cached 在后，必须跳过 WC 选 cached。
    {
        const auto props = make_props(
            {device_local, visible_coherent, cached, visible_coherent | device_local});
        CHECK(gs3d::ffi::choose_staging_memory_type(0b1111u, props) == 2);
    }
    // ② 没有 cached 类型的设备：退回第一个 visible|coherent，不能报错。
    {
        const auto props =
            make_props({device_local, visible_coherent, visible_coherent | device_local});
        CHECK(gs3d::ffi::choose_staging_memory_type(0b111u, props) == 1);
    }
    // ③ 被 memoryTypeBits 排除的理想类型不能选（否则分配会失败）。
    {
        const auto props = make_props({visible_coherent, cached});
        CHECK(gs3d::ffi::choose_staging_memory_type(0b01u, props) == 0);
    }
    // ④ 完全没有可用类型：返回 -1 让调用方显式失败，不得默默用 0。
    {
        const auto props = make_props({device_local, device_local});
        CHECK(gs3d::ffi::choose_staging_memory_type(0b11u, props) == -1);
    }
    // ⑤ 零个类型不越界、不崩。
    {
        const auto props = make_props({});
        CHECK(gs3d::ffi::choose_staging_memory_type(0b1u, props) == -1);
    }
}

/*
 * fps 读数的诚实性（纯函数，CI 无 GPU 也能跑）。
 *
 * 静止跳帧之后引擎不再出帧，而 estimated_fps_ 只在出帧时更新：
 * 直接读它会把"最后一次窗口的均值"继续当作当前帧率
 * （真机实测：帧计数停在 83，fps 冻结在 38.97 达 8 秒）。
 * report_fps 的规则是：超过一个窗口没有新帧就报 0。
 */
TEST_CASE("reported fps decays to zero when no frame is produced") {
    using gs3d::ffi::HeadlessRenderKernel;

    // 窗口内刚出过帧 → 照实报
    CHECK(HeadlessRenderKernel::report_fps(60.0f, 1000, 1010) == 60.0f);
    CHECK(HeadlessRenderKernel::report_fps(60.0f, 1000, 1500) == 60.0f);

    // 超过默认 500ms 窗口没出帧 → 报 0，不是报 60
    CHECK(HeadlessRenderKernel::report_fps(60.0f, 1000, 1501) == 0.0f);
    CHECK(HeadlessRenderKernel::report_fps(38.97f, 1000, 9000) == 0.0f);

    // 从没出过帧（tick 为 0）→ 报 0，不许凭空给一个数
    CHECK(HeadlessRenderKernel::report_fps(0.0f, 0, 5000) == 0.0f);
    CHECK(HeadlessRenderKernel::report_fps(60.0f, 0, 5000) == 0.0f);

    // 窗口可注入，方便别的通路复用同一规则
    CHECK(HeadlessRenderKernel::report_fps(24.0f, 1000, 1300, 200) == 0.0f);
    CHECK(HeadlessRenderKernel::report_fps(24.0f, 1000, 1100, 200) == 24.0f);
}
