#pragma once

#include <filesystem>
#include <string>
#include <string_view>

namespace gs3d::util {

// TOML、ImGui 与 FFI 统一使用 UTF-8，Windows 文件系统路径始终保留原生宽字符。
[[nodiscard]] inline std::filesystem::path path_from_utf8(std::string_view text) {
    return std::filesystem::path(std::u8string(text.begin(), text.end()));
}

[[nodiscard]] inline std::string path_to_utf8(const std::filesystem::path& path) {
    const auto bytes = path.u8string();
    return {bytes.begin(), bytes.end()};
}

} // namespace gs3d::util
