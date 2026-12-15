#pragma once

#include "data/Delimiter.hpp"

#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstdlib>
#include <string>
#include <string_view>
#include <type_traits>

namespace gs3d::data {

// 串行和分块路径保持相同的有效数值判据。NDK 的浮点 from_chars 不可用。
template <typename T>
bool parse_csv_number(std::string_view field, T& value) {
    const auto text = Delimiter::trim_view(field);
    if (text.empty()) return false;
#if defined(__ANDROID__)
    if (text.front() == '+' || text.find_first_of("xX") != std::string_view::npos) {
        return false;
    }
    const std::string token(text);
    char* end = nullptr;
    errno = 0;
    if constexpr (std::is_same_v<T, float>) {
        value = std::strtof(token.c_str(), &end);
    } else {
        value = std::strtod(token.c_str(), &end);
    }
    return end == token.c_str() + token.size() && std::isfinite(value) &&
           !(errno == ERANGE && value == 0);
#else
    const auto end = text.data() + text.size();
    const auto result = std::from_chars(text.data(), end, value);
    return result.ec == std::errc{} && result.ptr == end && std::isfinite(value);
#endif
}

} // namespace gs3d::data
