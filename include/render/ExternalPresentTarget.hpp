#pragma once

#include "render/VulkanContext.hpp"

#include <vulkan/vulkan.h>

#include <cstdint>

namespace gs3d::render {

/*
 * 可导出的 Vulkan 图像：把渲染结果留在显存里，用 NT 句柄交给 D3D11 / Flutter。
 *
 * 为什么需要它：Windows 桌面的回读通路每帧要「GPU 渲染 → 拷到主机 → 拷进
 * Dart → 再上传成纹理」，整条链路两次整帧拷贝加一次全设备同步。零拷贝通路
 * 让 Vulkan 直接画进一块 D3D11 能打开的共享纹理，Flutter 把它当普通纹理合成。
 *
 * 本类只负责「创建 + 导出」这一半（也是跨 API 里最容易写错的一半）：
 *   - 图像以 VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT 导出；
 *   - 内存走 dedicated 分配（外部内存的硬性要求，见 Vulkan 规范）；
 *   - 通过 vkGetMemoryWin32HandleKHR 拿到 NT 句柄，交给 Flutter
 *     TextureRegistrar 用 kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle 打开。
 *
 * 同步语义：句柄交出后**内容归消费者**。生产方在导出前必须已经 vkWaitForFences
 * 等 GPU 完成（本类不替调用方做这件事），否则 Flutter 会读到半帧。
 *
 * 平台：仅 Windows（VK_KHR_external_memory_win32）。其他平台 create() 返回
 * false，调用方应继续走回读通路。
 */
class ExternalPresentTarget {
public:
    ExternalPresentTarget() = default;
    ~ExternalPresentTarget();

    ExternalPresentTarget(const ExternalPresentTarget&) = delete;
    ExternalPresentTarget& operator=(const ExternalPresentTarget&) = delete;

    /*
     * 创建（或按新尺寸重建）可导出图像。
     *
     * 返回 false 表示「本机做不了零拷贝」，调用方必须退回回读通路，
     * 不得把它当成致命错误——这是可选优化路径。
     *
     * 幂等：尺寸、格式**与创建设备**都没变时直接返回 true。设备身份必须参与
     * 比较：attach_surface / detach_surface 会重建 VulkanContext，只看
     * extent/format 会返回上一个设备上的陈旧 VkImage 与失效句柄。
     *
     * 失败原因放在 last_error()。
     */
    [[nodiscard]] bool create(
        const VulkanContext& context,
        std::uint32_t width,
        std::uint32_t height,
        VkFormat format
    );

    /*
     * 释放图像、内存与 NT 句柄。幂等，可重复调用。
     *
     * **必须在 VulkanContext 析构之前调用**。本类只在创建时记下 VkDevice，
     * 不再回头读 VulkanContext；但 vkDestroyImage / vkFreeMemory 仍然要求
     * 设备还活着。内核的 destroy_gpu_resources() 已经保证了这个顺序。
     */
    void destroy() noexcept;

    [[nodiscard]] bool valid() const noexcept {
        return image_ != VK_NULL_HANDLE;
    }

    [[nodiscard]] VkImage image() const noexcept {
        return image_;
    }

    [[nodiscard]] VkExtent2D extent() const noexcept {
        return extent_;
    }

    [[nodiscard]] VkFormat format() const noexcept {
        return format_;
    }

    /// 创建时记下的设备；`valid() == false` 时为 VK_NULL_HANDLE。
    /// 诊断与生命周期测试用：设备变了就必须重建，不能只看尺寸 / 格式。
    [[nodiscard]] VkDevice device() const noexcept {
        return device_;
    }

    /// 交给 Flutter 的 NT 句柄；未创建时为 nullptr。所有权仍在本对象。
    [[nodiscard]] void* shared_handle() const noexcept {
        return shared_handle_;
    }

    [[nodiscard]] const char* last_error() const noexcept {
        return last_error_;
    }

    /*
     * 把一块已有图像（例如离屏 framebuffer 的颜色附件）拷进导出图像。
     *
     * 用途有两个：正常出帧时把渲染结果搬进共享纹理；自检时用它验证
     * 「导出 → 回读」的像素与直接回读逐字节一致。
     *
     * 内部会提交并等待完成（一次性、非每帧路径）。
     */
    [[nodiscard]] bool copy_from(
        const VulkanContext& context,
        VkCommandPool command_pool,
        VkImage source,
        VkExtent2D source_extent
    );

    /*
     * 在调用方的命令缓冲里把本图像转成 TRANSFER_DST 布局，供随后的
     * vkCmdCopyImage 直接写入。
     *
     * 为什么不在 copy_from 里做：生产路径要把「渲染 + 拷贝」录进**同一条**
     * 命令缓冲，只提交一次、只等一次栅栏；分开录制就等于每帧两次全设备同步。
     * copy_from 是自检路径（自带提交），本方法给生产路径复用同一套布局记账。
     */
    void prepare_destination(
        VkCommandBuffer command,
        VkPipelineStageFlags source_stage
    ) noexcept;

    [[nodiscard]] VkImageLayout layout() const noexcept {
        return layout_;
    }
    /// 把导出图像回读到主机缓冲（自检 / 截图用）。
    [[nodiscard]] bool read_back(
        const VulkanContext& context,
        VkCommandPool command_pool,
        std::uint8_t* out_rgba,
        std::size_t out_bytes
    );

private:
    void set_error(const char* message) noexcept;

    /*
     * 创建时记下的设备，用于释放。不再保存 VulkanContext 指针：那是借用
     * 引用，context 重建后就成了悬垂指针（见 destroy() 的注释）。
     */
    VkDevice device_ = VK_NULL_HANDLE;
    VkImage image_ = VK_NULL_HANDLE;
    VkDeviceMemory memory_ = VK_NULL_HANDLE;
    VkExtent2D extent_{};
    VkFormat format_ = VK_FORMAT_UNDEFINED;
    void* shared_handle_ = nullptr;
    /// 导出图像当前是否处于 TRANSFER_DST 布局（避免重复屏障）。
    VkImageLayout layout_ = VK_IMAGE_LAYOUT_UNDEFINED;
    const char* last_error_ = "";
};

}  // namespace gs3d::render
