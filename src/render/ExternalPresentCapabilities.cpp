#include "render/ExternalPresentCapabilities.hpp"

#include <cstring>
#include <sstream>
#include <utility>
#include <vector>

namespace gs3d::render {

namespace {

/*
 * 探测的扩展名。写成字面量而不是 VK_*_EXTENSION_NAME 宏：
 * Win32 那几个宏只在 VK_USE_PLATFORM_WIN32_KHR 下存在，而本文件要能在
 * Android 与无平台宏的构建里通过编译。这些字符串由 Vulkan 规范钉死。
 */
struct Probe {
    const char* key;
    const char* name;
};

constexpr Probe kProbes[] = {
    {"external_memory", "VK_KHR_external_memory"},
    {"external_memory_win32", "VK_KHR_external_memory_win32"},
    {"external_semaphore", "VK_KHR_external_semaphore"},
    {"external_semaphore_win32", "VK_KHR_external_semaphore_win32"},
    {"external_fence_win32", "VK_KHR_external_fence_win32"},
    {"win32_keyed_mutex", "VK_KHR_win32_keyed_mutex"},
    {"dedicated_allocation", "VK_KHR_dedicated_allocation"},
    {"get_memory_requirements2", "VK_KHR_get_memory_requirements2"},
};

}  // namespace

std::string probe_external_present_capabilities(VkPhysicalDevice physical_device) {
    if (physical_device == VK_NULL_HANDLE) {
        return R"({"ok":false,"error":"no physical device"})";
    }

    std::uint32_t count = 0;
    if (vkEnumerateDeviceExtensionProperties(
            physical_device, nullptr, &count, nullptr) != VK_SUCCESS ||
        count == 0) {
        return R"({"ok":false,"error":"enumerate device extensions failed"})";
    }
    std::vector<VkExtensionProperties> available(count);
    if (vkEnumerateDeviceExtensionProperties(
            physical_device, nullptr, &count, available.data()) != VK_SUCCESS) {
        return R"({"ok":false,"error":"enumerate device extensions failed"})";
    }
    const auto supported = [&available](const char* name) {
        for (const auto& props : available) {
            if (std::strcmp(props.extensionName, name) == 0) return true;
        }
        return false;
    };

    std::ostringstream json;
    json << R"({"ok":true)";
    bool importable = true;
    for (const auto& probe : kProbes) {
        const bool ok = supported(probe.name);
        json << ",\"" << probe.key << "\":" << (ok ? "true" : "false");
    }
    /*
     * D3D11 共享纹理导入的完整条件：
     *   1) 外部内存 + Win32 句柄类型（把 DXGI 共享句柄变成 VkImage）；
     *   2) 关键互斥量（Flutter 用 IDXGIKeyedMutex 与生产者同步）；
     *   3) 外部信号量（跨 API 的「画完了」通知）。
     * 缺任何一条就只能继续走回读通路。
     */
    for (const char* required : {"VK_KHR_external_memory",
                                 "VK_KHR_external_memory_win32",
                                 "VK_KHR_win32_keyed_mutex",
                                 "VK_KHR_external_semaphore",
                                 "VK_KHR_external_semaphore_win32"}) {
        if (!supported(required)) importable = false;
    }
    json << ",\"d3d11_import_supported\":" << (importable ? "true" : "false") << '}';
    return json.str();
}

}  // namespace gs3d::render
