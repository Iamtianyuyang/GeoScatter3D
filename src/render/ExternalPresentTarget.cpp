// VK_USE_PLATFORM_WIN32_KHR 必须在任何 vulkan 头之前定义：vulkan_win32.h 的
// 结构与函数指针对这个宏是条件编译的。
#if defined(_WIN32)
#define VK_USE_PLATFORM_WIN32_KHR 1
#endif

#include "render/ExternalPresentTarget.hpp"
#include "util/Log.hpp"

#if defined(_WIN32)

#include <vulkan/vulkan_win32.h>

#include <cstring>
#include <vector>

namespace gs3d::render {

namespace {

constexpr const char* kD3D11TextureHandleName = "D3D11_TEXTURE_BIT";

using GetMemoryWin32HandleKHR = VkResult (*)(
    VkDevice, const VkMemoryGetWin32HandleInfoKHR*, HANDLE*
);

GetMemoryWin32HandleKHR load_get_handle(VkDevice device) {
    const auto symbol = vkGetDeviceProcAddr(device, "vkGetMemoryWin32HandleKHR");
    return reinterpret_cast<GetMemoryWin32HandleKHR>(symbol);
}

/// 一次性命令缓冲：录制 → 提交 → 等完成。非每帧路径，不必优化。
struct OneShot {
    VkCommandPool pool = VK_NULL_HANDLE;
    VkCommandBuffer buffer = VK_NULL_HANDLE;
    bool open = false;

    bool begin(VkDevice device) {
        VkCommandBufferAllocateInfo alloc{};
        alloc.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
        alloc.commandPool = pool;
        alloc.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        alloc.commandBufferCount = 1;
        if (vkAllocateCommandBuffers(device, &alloc, &buffer) != VK_SUCCESS) {
            return false;
        }
        VkCommandBufferBeginInfo info{};
        info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
        info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        if (vkBeginCommandBuffer(buffer, &info) != VK_SUCCESS) {
            return false;
        }
        open = true;
        return true;
    }

    bool submit_and_wait(const VulkanContext& context) {
        if (!open) return false;
        if (vkEndCommandBuffer(buffer) != VK_SUCCESS) return false;
        VkFenceCreateInfo fence_info{};
        fence_info.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
        VkFence fence = VK_NULL_HANDLE;
        if (vkCreateFence(context.device(), &fence_info, nullptr, &fence) != VK_SUCCESS) {
            return false;
        }
        VkSubmitInfo submit{};
        submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
        submit.commandBufferCount = 1;
        submit.pCommandBuffers = &buffer;
        const bool ok = vkQueueSubmit(context.graphics_queue(), 1, &submit, fence) ==
                VK_SUCCESS &&
            vkWaitForFences(context.device(), 1, &fence, VK_TRUE, UINT64_MAX) ==
                VK_SUCCESS;
        vkDestroyFence(context.device(), fence, nullptr);
        return ok;
    }

    void release(VkDevice device) {
        if (buffer != VK_NULL_HANDLE) {
            vkFreeCommandBuffers(device, pool, 1, &buffer);
            buffer = VK_NULL_HANDLE;
        }
        open = false;
    }
};

}  // namespace

ExternalPresentTarget::~ExternalPresentTarget() {
    destroy();
}

void ExternalPresentTarget::set_error(const char* message) noexcept {
    last_error_ = message;
}

void ExternalPresentTarget::destroy() noexcept {
    /*
     * 先关句柄，再销毁图像：句柄是这块内存的另一个名字，留着它就会在
     * D3D11 侧悬空（NT 句柄的引用计数在 CloseHandle 之后才归零）。
     */
    if (shared_handle_ != nullptr) {
        CloseHandle(static_cast<HANDLE>(shared_handle_));
        shared_handle_ = nullptr;
    }
    if (device_ != VK_NULL_HANDLE) {
        if (image_ != VK_NULL_HANDLE) {
            vkDestroyImage(device_, image_, nullptr);
        }
        if (memory_ != VK_NULL_HANDLE) {
            vkFreeMemory(device_, memory_, nullptr);
        }
    }
    /*
     * 状态一律清空，且顺序无关紧要：valid() 只看 image_，所以哪怕 destroy()
     * 被重复调用（析构 + 显式调用），第二次也是一次空转。
     */
    device_ = VK_NULL_HANDLE;
    image_ = VK_NULL_HANDLE;
    memory_ = VK_NULL_HANDLE;
    extent_ = {};
    format_ = VK_FORMAT_UNDEFINED;
    layout_ = VK_IMAGE_LAYOUT_UNDEFINED;
}

bool ExternalPresentTarget::create(
    const VulkanContext& context,
    std::uint32_t width,
    std::uint32_t height,
    VkFormat format
) {
    if (width == 0 || height == 0) {
        set_error("external present: zero extent");
        return false;
    }
    /*
     * 幂等早退必须带上设备身份：attach_surface / detach_surface 会重建
     * VulkanContext，若只看 extent/format，这里会返回上一个设备上的陈旧
     * VkImage 与已失效的 NT 句柄 —— 错误会在很远的地方以「注册失败 / 花屏」
     * 出现，没人能把它和 context 重建联系起来。
     */
    if (valid() && device_ == context.device() &&
        extent_.width == width && extent_.height == height && format_ == format) {
        return true;  // 尺寸、格式与设备都没变
    }
    destroy();

    const VkDevice device = context.device();
    const auto get_handle = load_get_handle(device);
    if (get_handle == nullptr) {
        // 设备创建时没申请 VK_KHR_external_memory_win32。
        set_error("external present: vkGetMemoryWin32HandleKHR unavailable");
        return false;
    }

    VkExternalMemoryImageCreateInfo external{};
    external.sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO;
    external.handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT;

    /*
     * 先问驱动“这个组合到底能不能导出”，而不是等校验层或消费侧来告诉我们。
     * 注意：NVIDIA 驱动对 D3D11 NT 句柄会报告 EXPORTABLE 缺失，但实际导出可用
     * （probe 的逐字节回读即为证），所以这里只记录、不据此拒绝——真正的判据
     * 是句柄能不能拿到、消费侧能不能打开。
     */
    constexpr VkImageUsageFlags kExternalUsage =
        VK_IMAGE_USAGE_TRANSFER_DST_BIT |
        VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
    {
        VkPhysicalDeviceExternalImageFormatInfo external_format{};
        external_format.sType =
            VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO;
        external_format.handleType =
            VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT;

        VkPhysicalDeviceImageFormatInfo2 format_info{};
        format_info.sType =
            VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2;
        format_info.format = format;
        format_info.type = VK_IMAGE_TYPE_2D;
        format_info.tiling = VK_IMAGE_TILING_OPTIMAL;
        format_info.usage = kExternalUsage;
        format_info.pNext = &external_format;

        VkExternalImageFormatProperties external_props{};
        external_props.sType =
            VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES;
        VkImageFormatProperties2 format_props{};
        format_props.sType = VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2;
        format_props.pNext = &external_props;

        const VkResult query = vkGetPhysicalDeviceImageFormatProperties2(
            context.physical_device(), &format_info, &format_props);
        if (query == VK_SUCCESS) {
            const VkExternalMemoryFeatureFlags features =
                external_props.externalMemoryProperties.externalMemoryFeatures;
            gs3d::util::log::info()
                << "[EXTERNAL] format=" << static_cast<int>(format)
                << " exportable="
                << ((features & VK_EXTERNAL_MEMORY_FEATURE_EXPORTABLE_BIT) != 0)
                << " dedicated_only="
                << ((features & VK_EXTERNAL_MEMORY_FEATURE_DEDICATED_ONLY_BIT) != 0)
                << " importable="
                << ((features & VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT) != 0)
                << '\n';
        } else {
            gs3d::util::log::info()
                << "[EXTERNAL] image format query failed: " << static_cast<int>(query)
                << '\n';
        }
    }

    VkImageCreateInfo image_info{};
    image_info.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    image_info.pNext = &external;
    image_info.imageType = VK_IMAGE_TYPE_2D;
    image_info.format = format;
    image_info.extent = {width, height, 1};
    image_info.mipLevels = 1;
    image_info.arrayLayers = 1;
    image_info.samples = VK_SAMPLE_COUNT_1_BIT;
    // D3D11 互操作要求 OPTIMAL tiling；线性布局不被接受。
    image_info.tiling = VK_IMAGE_TILING_OPTIMAL;
    image_info.usage = kExternalUsage;
    image_info.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    image_info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;

    VkImage image = VK_NULL_HANDLE;
    if (vkCreateImage(device, &image_info, nullptr, &image) != VK_SUCCESS) {
        set_error("external present: vkCreateImage failed");
        return false;
    }

    VkMemoryRequirements requirements{};
    vkGetImageMemoryRequirements(device, image, &requirements);

    VkPhysicalDeviceMemoryProperties properties{};
    vkGetPhysicalDeviceMemoryProperties(context.physical_device(), &properties);
    const auto memory_type = [&requirements, &properties]() -> std::int32_t {
        for (std::uint32_t i = 0; i < properties.memoryTypeCount; ++i) {
            const bool supported = (requirements.memoryTypeBits & (1u << i)) != 0;
            const bool device_local = (properties.memoryTypes[i].propertyFlags &
                                       VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT) != 0;
            if (supported && device_local) return static_cast<std::int32_t>(i);
        }
        return -1;
    }();
    if (memory_type < 0) {
        vkDestroyImage(device, image, nullptr);
        set_error("external present: no device-local memory type");
        return false;
    }

    VkMemoryDedicatedAllocateInfo dedicated{};
    dedicated.sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO;
    dedicated.image = image;
    VkExportMemoryAllocateInfo export_info{};
    export_info.sType = VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO;
    export_info.pNext = &dedicated;
    export_info.handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT;

    VkMemoryAllocateInfo allocate{};
    allocate.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    allocate.pNext = &export_info;
    allocate.allocationSize = requirements.size;
    allocate.memoryTypeIndex = static_cast<std::uint32_t>(memory_type);

    VkDeviceMemory memory = VK_NULL_HANDLE;
    if (vkAllocateMemory(device, &allocate, nullptr, &memory) != VK_SUCCESS) {
        vkDestroyImage(device, image, nullptr);
        set_error("external present: vkAllocateMemory (exportable) failed");
        return false;
    }
    if (vkBindImageMemory(device, image, memory, 0) != VK_SUCCESS) {
        vkFreeMemory(device, memory, nullptr);
        vkDestroyImage(device, image, nullptr);
        set_error("external present: vkBindImageMemory failed");
        return false;
    }

    VkMemoryGetWin32HandleInfoKHR handle_info{};
    handle_info.sType = VK_STRUCTURE_TYPE_MEMORY_GET_WIN32_HANDLE_INFO_KHR;
    handle_info.memory = memory;
    handle_info.handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT;
    HANDLE handle = nullptr;
    if (get_handle(device, &handle_info, &handle) != VK_SUCCESS ||
        handle == nullptr) {
        vkFreeMemory(device, memory, nullptr);
        vkDestroyImage(device, image, nullptr);
        set_error("external present: vkGetMemoryWin32HandleKHR failed");
        return false;
    }

    device_ = device;
    image_ = image;
    memory_ = memory;
    extent_ = {width, height};
    format_ = format;
    shared_handle_ = static_cast<void*>(handle);
    layout_ = VK_IMAGE_LAYOUT_UNDEFINED;
    last_error_ = "";
    return true;
}

bool ExternalPresentTarget::copy_from(
    const VulkanContext& context,
    VkCommandPool command_pool,
    VkImage source,
    VkExtent2D source_extent
) {
    if (!valid() || source == VK_NULL_HANDLE) {
        set_error("external present: copy_from without valid images");
        return false;
    }
    if (source_extent.width != extent_.width ||
        source_extent.height != extent_.height) {
        set_error("external present: extent mismatch");
        return false;
    }

    OneShot oneshot{};
    oneshot.pool = command_pool;
    if (!oneshot.begin(context.device())) {
        oneshot.release(context.device());
        set_error("external present: command buffer begin failed");
        return false;
    }

    // 源：只读 → TRANSFER_SRC。调用方保证源已是 SHADER_READ_ONLY（离屏通道的
    // 输出布局），如果布局不同，这里会由 Vulkan 校验层报出来而不是静默画错。
    VkImageMemoryBarrier to_source{};
    to_source.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    to_source.srcAccessMask = VK_ACCESS_SHADER_READ_BIT;
    to_source.dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
    to_source.oldLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    to_source.newLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    to_source.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    to_source.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    to_source.image = source;
    to_source.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};

    VkImageMemoryBarrier to_destination = to_source;
    to_destination.image = image_;
    to_destination.oldLayout = layout_;
    to_destination.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    to_destination.srcAccessMask =
        layout_ == VK_IMAGE_LAYOUT_UNDEFINED ? 0 : VK_ACCESS_TRANSFER_WRITE_BIT;
    to_destination.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;

    const VkImageMemoryBarrier barriers[2] = {to_source, to_destination};
    vkCmdPipelineBarrier(
        oneshot.buffer, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
        0, 0, nullptr, 0, nullptr, 2, barriers
    );

    VkImageCopy region{};
    region.srcSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    region.dstSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    region.extent = {extent_.width, extent_.height, 1};
    vkCmdCopyImage(
        oneshot.buffer, source, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, image_,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region
    );

    const bool ok = oneshot.submit_and_wait(context);
    oneshot.release(context.device());
    if (!ok) {
        set_error("external present: copy submit failed");
        return false;
    }
    layout_ = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    return true;
}

void ExternalPresentTarget::prepare_destination(
    VkCommandBuffer command,
    VkPipelineStageFlags source_stage
) noexcept {
    if (!valid() || command == VK_NULL_HANDLE) {
        return;
    }
    // 已经是 TRANSFER_DST 就不必重复屏障：连续两帧之间布局不会凭空变化。
    if (layout_ == VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL) {
        return;
    }
    VkImageMemoryBarrier barrier{};
    barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    barrier.srcAccessMask =
        layout_ == VK_IMAGE_LAYOUT_UNDEFINED ? 0 : VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.oldLayout = layout_;
    barrier.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.image = image_;
    barrier.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    vkCmdPipelineBarrier(
        command, source_stage, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nullptr, 0,
        nullptr, 1, &barrier
    );
    layout_ = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
}
bool ExternalPresentTarget::read_back(
    const VulkanContext& context,
    VkCommandPool command_pool,
    std::uint8_t* out_rgba,
    std::size_t out_bytes
) {
    if (!valid() || out_rgba == nullptr) {
        set_error("external present: read_back without valid image");
        return false;
    }
    const std::size_t bytes =
        static_cast<std::size_t>(extent_.width) * extent_.height * 4u;
    if (out_bytes < bytes) {
        set_error("external present: read_back buffer too small");
        return false;
    }

    VkBufferCreateInfo buffer_info{};
    buffer_info.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
    buffer_info.size = bytes;
    buffer_info.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    buffer_info.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    VkBuffer buffer = VK_NULL_HANDLE;
    if (vkCreateBuffer(context.device(), &buffer_info, nullptr, &buffer) != VK_SUCCESS) {
        set_error("external present: staging buffer create failed");
        return false;
    }
    VkMemoryRequirements requirements{};
    vkGetBufferMemoryRequirements(context.device(), buffer, &requirements);
    VkPhysicalDeviceMemoryProperties properties{};
    vkGetPhysicalDeviceMemoryProperties(context.physical_device(), &properties);
    std::int32_t type = -1;
    for (std::uint32_t i = 0; i < properties.memoryTypeCount; ++i) {
        const bool supported = (requirements.memoryTypeBits & (1u << i)) != 0;
        const auto flags = properties.memoryTypes[i].propertyFlags;
        if (supported &&
            (flags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) != 0 &&
            (flags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) != 0) {
            // 优先 cached：写回合并内存的 CPU 读只有 0.2–0.4 GB/s。
            if ((flags & VK_MEMORY_PROPERTY_HOST_CACHED_BIT) != 0) {
                type = static_cast<std::int32_t>(i);
                break;
            }
            if (type < 0) type = static_cast<std::int32_t>(i);
        }
    }
    if (type < 0) {
        vkDestroyBuffer(context.device(), buffer, nullptr);
        set_error("external present: no host-visible memory type");
        return false;
    }
    VkMemoryAllocateInfo allocate{};
    allocate.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    allocate.allocationSize = requirements.size;
    allocate.memoryTypeIndex = static_cast<std::uint32_t>(type);
    VkDeviceMemory staging = VK_NULL_HANDLE;
    if (vkAllocateMemory(context.device(), &allocate, nullptr, &staging) != VK_SUCCESS ||
        vkBindBufferMemory(context.device(), buffer, staging, 0) != VK_SUCCESS) {
        if (staging != VK_NULL_HANDLE) vkFreeMemory(context.device(), staging, nullptr);
        vkDestroyBuffer(context.device(), buffer, nullptr);
        set_error("external present: staging memory failed");
        return false;
    }

    OneShot oneshot{};
    oneshot.pool = command_pool;
    bool ok = oneshot.begin(context.device());
    if (ok) {
        VkImageMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        barrier.dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
        barrier.oldLayout = layout_;
        barrier.newLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        barrier.image = image_;
        barrier.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
        vkCmdPipelineBarrier(
            oneshot.buffer, VK_PIPELINE_STAGE_TRANSFER_BIT,
            VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nullptr, 0, nullptr, 1, &barrier
        );

        VkBufferImageCopy region{};
        region.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
        region.imageExtent = {extent_.width, extent_.height, 1};
        vkCmdCopyImageToBuffer(
            oneshot.buffer, image_, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer, 1,
            &region
        );
        ok = oneshot.submit_and_wait(context);
        layout_ = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    }
    oneshot.release(context.device());

    if (ok) {
        void* mapped = nullptr;
        if (vkMapMemory(context.device(), staging, 0, bytes, 0, &mapped) == VK_SUCCESS) {
            std::memcpy(out_rgba, mapped, bytes);
            vkUnmapMemory(context.device(), staging);
        } else {
            ok = false;
            set_error("external present: vkMapMemory failed");
        }
    }
    vkFreeMemory(context.device(), staging, nullptr);
    vkDestroyBuffer(context.device(), buffer, nullptr);
    return ok;
}

}  // namespace gs3d::render

#else  // !_WIN32

namespace gs3d::render {

ExternalPresentTarget::~ExternalPresentTarget() = default;

void ExternalPresentTarget::destroy() noexcept {}

bool ExternalPresentTarget::create(
    const VulkanContext&, std::uint32_t, std::uint32_t, VkFormat
) {
    set_error("external present: Windows only");
    return false;
}

void ExternalPresentTarget::prepare_destination(
    VkCommandBuffer, VkPipelineStageFlags
) noexcept {}

bool ExternalPresentTarget::copy_from(
    const VulkanContext&, VkCommandPool, VkImage, VkExtent2D
) {
    return false;
}


bool ExternalPresentTarget::read_back(
    const VulkanContext&, VkCommandPool, std::uint8_t*, std::size_t
) {
    return false;
}

}  // namespace gs3d::render

#endif
