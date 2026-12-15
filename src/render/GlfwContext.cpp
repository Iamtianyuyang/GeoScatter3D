#include "render/VulkanContext.hpp"
#include "platform/Window.hpp"
#include "backends/imgui_impl_vulkan.h"
#include <GLFW/glfw3.h>
#include <stdexcept>

namespace gs3d::render {
namespace {

VulkanContextConfig desktop_config(const platform::Window& window, VulkanContextConfig config) {
    auto& provider = config.surface_provider;
    provider.instance_extensions = glfwGetRequiredInstanceExtensions(&provider.instance_extension_count);
    if (!provider.instance_extensions || !provider.instance_extension_count) {
        throw std::runtime_error("GLFW did not return Vulkan extensions");
    }
    provider.user_data = window.native_handle();
    provider.create_surface = [](void* instance, void* native, std::uint64_t* handle) {
        VkSurfaceKHR surface = VK_NULL_HANDLE;
        const auto result = glfwCreateWindowSurface(
            static_cast<VkInstance>(instance), static_cast<GLFWwindow*>(native), nullptr, &surface);
        if (result == VK_SUCCESS) {
            *handle = reinterpret_cast<std::uint64_t>(surface);
        }
        return static_cast<std::int32_t>(result);
    };
    config.textures.add = [](VkImageView view) {
        return ImGui_ImplVulkan_AddTexture(view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    };
    config.textures.remove = [](VkDescriptorSet set) { ImGui_ImplVulkan_RemoveTexture(set); };
    return config;
}

} // namespace

VulkanContext::VulkanContext(const platform::Window& window, VulkanContextConfig config)
    : VulkanContext(desktop_config(window, std::move(config))) {}

} // namespace gs3d::render
