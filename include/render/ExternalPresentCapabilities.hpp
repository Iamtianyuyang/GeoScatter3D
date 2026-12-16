#pragma once

#include <vulkan/vulkan.h>

#include <string>

namespace gs3d::render {

/*
 * 探测「零拷贝呈现」所需的外部内存 / 跨 API 同步扩展在本机是否可用。
 *
 * 为什么单独放一个头：这些扩展名属于平台层（Win32 / D3D11 互操作），内核
 * 只负责把 JSON 转给前端。把探测放在这里，内核既不用定义
 * VK_USE_PLATFORM_WIN32_KHR，也不会把平台细节扩散到渲染主路径。
 *
 * 返回 JSON 文本：
 *   {"ok":true,"external_memory":true,"external_memory_win32":true,
 *    "external_semaphore":true,"external_semaphore_win32":true,
 *    "external_fence_win32":true,"win32_keyed_mutex":true,
 *    "d3d11_import_supported":true,"enabled":[...]}
 *
 * `d3d11_import_supported` 只是「驱动支持」，不代表当前 VkDevice 已经申请了
 * 这些扩展——`enabled` 里列出设备创建时真正启用的名字。两者都看才不会被
 * 「驱动有」误读成「现在能用」。
 *
 * physical_device 为 VK_NULL_HANDLE 时返回 {"ok":false,"error":...}。
 */
[[nodiscard]] std::string probe_external_present_capabilities(
    VkPhysicalDevice physical_device
);

}  // namespace gs3d::render
