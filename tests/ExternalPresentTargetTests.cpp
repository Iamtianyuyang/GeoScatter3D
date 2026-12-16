// 零拷贝呈现的**资源生命周期**用例。
//
// 为什么这几条必须存在：外部图像是整条通路里唯一跨 API、跨设备、还带内核
// 句柄的资源。它的失败形态全是「静默」的——泄漏一个 NT 句柄、在 context 重建
// 之后继续拿上一个设备的 VkImage、或者在已销毁的设备上 vkDestroyImage。
// GUI 上看不出差别，只有句柄计数和下一帧的注册失败会露馅。
//
// 本文件同时覆盖：
//   D14  destroy_gpu_resources() 必须在 context_.reset() 之前释放外部目标
//   D15  create() 的幂等早退必须比对设备身份，不能只看 extent/format

#include "ffi/HeadlessRenderKernel.hpp"
#include "render/ExternalPresentTarget.hpp"
#include "render/VulkanContext.hpp"

#include <catch2/catch_test_macros.hpp>

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <vulkan/vulkan.h>

#include <cstdlib>
#include <filesystem>
#include <memory>
#include <string>

namespace {

/*
 * VulkanContext 只在 GS3D_PRESENT_ZEROCOPY=1 时申请外部内存扩展，
 * 所以用例必须临时打开这个开关，并在析构时还原（不污染同进程的其它用例）。
 */
class ZeroCopyEnvGuard {
public:
    ZeroCopyEnvGuard() {
        if (const char* previous = std::getenv("GS3D_PRESENT_ZEROCOPY")) {
            had_previous_ = true;
            previous_ = previous;
        }
        _putenv_s("GS3D_PRESENT_ZEROCOPY", "1");
    }

    ~ZeroCopyEnvGuard() {
        // 空串 = 删除该环境变量。
        _putenv_s(
            "GS3D_PRESENT_ZEROCOPY", had_previous_ ? previous_.c_str() : ""
        );
    }

    ZeroCopyEnvGuard(const ZeroCopyEnvGuard&) = delete;
    ZeroCopyEnvGuard& operator=(const ZeroCopyEnvGuard&) = delete;

private:
    bool had_previous_ = false;
    std::string previous_;
};

gs3d::render::VulkanContextConfig context_config() {
    gs3d::render::VulkanContextConfig config{};
    config.headless = true;
    config.enable_validation_layers = false;
    config.application_name = "GeoScatter3D.ExternalPresentTarget.Tests";
    return config;
}

}  // namespace

TEST_CASE(
    "external present target: device identity participates in the idempotent "
    "create"
) {
    ZeroCopyEnvGuard env;

    /*
     * CI 的 windows-latest 只有 Vulkan loader、没有 ICD：构造会抛异常。
     * 这是“环境没有 Vulkan”，不是用例失败——与 RenderThroughputTests /
     * PresentSurfaceTests 的约定一致，跳过而不是把门禁打红。
     */
    std::unique_ptr<gs3d::render::VulkanContext> first;
    std::unique_ptr<gs3d::render::VulkanContext> second;
    try {
        first = std::make_unique<gs3d::render::VulkanContext>(context_config());
        second = std::make_unique<gs3d::render::VulkanContext>(context_config());
    } catch (const std::exception& ex) {
        SUCCEED(std::string("没有可用的 Vulkan 运行时: ") + ex.what());
        return;
    }
    REQUIRE(first->device() != VK_NULL_HANDLE);
    REQUIRE(second->device() != VK_NULL_HANDLE);
    if (first->device() == second->device()) {
        SUCCEED("只有一个可用 Vulkan 设备，跳过我需要的双设备场景");
        return;
    }

    gs3d::render::ExternalPresentTarget target;
    if (!target.create(*first, 64, 48, VK_FORMAT_R8G8B8A8_UNORM)) {
        // 驱动不支持外部内存时这条通路本来就该安静地退回回读。
        SUCCEED(std::string("外部呈现不可用: ") + target.last_error());
        return;
    }
    REQUIRE(target.valid());
    REQUIRE(target.device() == first->device());
    REQUIRE(target.shared_handle() != nullptr);

    const void* handle_on_first = target.shared_handle();

    SECTION("同设备同尺寸是幂等的，不重建") {
        REQUIRE(target.create(*first, 64, 48, VK_FORMAT_R8G8B8A8_UNORM));
        REQUIRE(target.device() == first->device());
        REQUIRE(target.shared_handle() == handle_on_first);
    }

    SECTION("设备不同即使尺寸格式相同也必须重建") {
        /*
         * 这是 attach_surface / detach_surface 的真实路径：它们会重建
         * VulkanContext，而 extent/format 往往一模一样。旧实现只比这两项，
         * 于是返回上一个设备上的陈旧 VkImage 与已失效句柄。
         */
        REQUIRE(target.create(*second, 64, 48, VK_FORMAT_R8G8B8A8_UNORM));
        REQUIRE(target.device() == second->device());
        REQUIRE(target.valid());
        REQUIRE(target.shared_handle() != nullptr);
    }

    SECTION("destroy() 清空全部状态，且可以重复调用") {
        target.destroy();
        REQUIRE_FALSE(target.valid());
        REQUIRE(target.device() == VK_NULL_HANDLE);
        REQUIRE(target.shared_handle() == nullptr);
        REQUIRE(target.image() == VK_NULL_HANDLE);
        REQUIRE(target.layout() == VK_IMAGE_LAYOUT_UNDEFINED);

        // 析构里还会再调一次 destroy()：第二次必须是空转。
        target.destroy();
        REQUIRE_FALSE(target.valid());
    }

    target.destroy();
    REQUIRE_FALSE(target.valid());
}

TEST_CASE(
    "headless kernel releases the external target before the Vulkan context"
) {
    ZeroCopyEnvGuard env;

    const std::filesystem::path shader_dir(GS3D_TEST_SHADER_DIR);
    if (!std::filesystem::exists(shader_dir / "point.vert.spv")) {
        SUCCEED("SPIR-V 未构建，跳过内核生命周期用例");
        return;
    }

    gs3d::ffi::HeadlessRenderKernel::Config config{};
    config.width = 64;
    config.height = 48;
    config.shader_dir = shader_dir.string();
    config.enable_validation = false;

    gs3d::ffi::HeadlessRenderKernel kernel;
    const int create_rc = kernel.create(config);
    if (create_rc != 0) {
        // -3 = 本机没有 Vulkan 运行时（CI 的 windows-latest 就是这种）。
        SUCCEED(std::string("Vulkan 不可用: ") + kernel.last_error());
        return;
    }
    REQUIRE(kernel.load_synthetic(256) == 0);

    const int enable_rc = kernel.ensure_external_present_target();
    if (enable_rc == -3) {
        SUCCEED(std::string("外部呈现不可用: ") + kernel.last_error());
        kernel.destroy();
        return;
    }
    // -1（未请求）与 -2（前置缺失）都不是“驱动不支持”，必须显式失败：
    // 否则环境变量没生效也能伪装成跳过。
    REQUIRE(enable_rc == 0);
    REQUIRE(kernel.external_present_image() != VK_NULL_HANDLE);

    /*
     * destroy() 走 destroy_gpu_resources()，它必须在 context_.reset() 之前
     * 释放外部目标。旧实现完全没这一步：image_ 与 NT 句柄活过整个 context，
     * 而且 valid() 仍为 true。
     */
    kernel.destroy();
    REQUIRE(kernel.external_present_image() == VK_NULL_HANDLE);

    /*
     * 再建一次：新设备 + 相同尺寸/格式。create() 的设备比对必须让这里重新
     * vkCreateImage，而不是拿上一个设备的旧图像。
     */
    REQUIRE(kernel.create(config) == 0);
    REQUIRE(kernel.load_synthetic(256) == 0);
    REQUIRE(kernel.ensure_external_present_target() == 0);
    REQUIRE(kernel.external_present_image() != VK_NULL_HANDLE);

    kernel.destroy();
    REQUIRE(kernel.external_present_image() == VK_NULL_HANDLE);
}

TEST_CASE(
    "the first zero-copy frame creates its own command buffer and fence"
) {
    ZeroCopyEnvGuard env;

    const std::filesystem::path shader_dir(GS3D_TEST_SHADER_DIR);
    if (!std::filesystem::exists(shader_dir / "point.vert.spv")) {
        SUCCEED("SPIR-V 未构建，跳过首帧用例");
        return;
    }

    gs3d::ffi::HeadlessRenderKernel::Config config{};
    config.width = 64;
    config.height = 48;
    config.shader_dir = shader_dir.string();
    config.enable_validation = false;

    gs3d::ffi::HeadlessRenderKernel kernel;
    const int create_rc = kernel.create(config);
    if (create_rc != 0) {
        SUCCEED(std::string("Vulkan 不可用: ") + kernel.last_error());
        return;
    }
    REQUIRE(kernel.load_synthetic(256) == 0);

    const int enable_rc = kernel.ensure_external_present_target();
    if (enable_rc == -3) {
        SUCCEED(std::string("外部呈现不可用: ") + kernel.last_error());
        kernel.destroy();
        return;
    }
    REQUIRE(enable_rc == 0);
    const VkImage target = kernel.external_present_image();
    REQUIRE(target != VK_NULL_HANDLE);

    /*
     * 关键点：这里**没有**先调用 render_frame_sync / render_rgba 回读。
     * 帧命令缓冲与栅栏只在回读分支里申请时，这一帧会拿 VK_NULL_HANDLE 进
     * vkBeginCommandBuffer —— 在 loader 里是空指针解引用，不是可返回的错误。
     * 生产上 fresh engine 直接 attach 零拷贝就走这条路径；现有探针与 Dart
     * 流程都先请求过一帧回读，所以两边都测不到。
     */
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    REQUIRE(kernel.render_rgba(nullptr, 0, &width, &height, target) == 0);
    REQUIRE(width == config.width);
    REQUIRE(height == config.height);

    /*
     * 第二帧：prepare_destination 在 layout_ 已是 TRANSFER_DST 时走 early-return，
     * 与首帧的「从 UNDEFINED 过渡」是两条不同分支，必须都覆盖。
     */
    REQUIRE(kernel.render_rgba(nullptr, 0, &width, &height, target) == 0);

    kernel.destroy();
}

#else  // !_WIN32

TEST_CASE("external present target lifecycle is Windows-only") {
    SUCCEED("外部呈现仅 Windows 提供（VK_KHR_external_memory_win32）");
}

#endif
