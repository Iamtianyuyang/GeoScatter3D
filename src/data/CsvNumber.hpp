#pragma once

#include "data/Delimiter.hpp"

#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <string_view>
#include <type_traits>

namespace gs3d::data {

namespace csv_number_detail {

/*
 * 10 的整数次幂，0…22 全部可被 double 精确表示
 * （10²² = 2²²·5²²，而 5²² < 2⁵³），这是下面快速路径正确性的前提。
 */
inline constexpr double kPow10[] = {
    1e0,  1e1,  1e2,  1e3,  1e4,  1e5,  1e6,  1e7,
    1e8,  1e9,  1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
    1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
};

inline constexpr int kMaxFastSignificantDigits = 15;
inline constexpr int kMaxFastExponent = 22;

/*
 * Clinger 快速路径：只接受 `[-]digits[.digits]` 这种最朴素的十进制写法。
 *
 * 正确性（为什么结果与 strtod / from_chars 逐位相同）：
 *   - 有效数字 ≤ 15 位 ⇒ 尾数 ≤ 10¹⁵ < 2⁵³，可被 double 精确表示；
 *   - |指数| ≤ 22 ⇒ 10^|指数| 可被 double 精确表示；
 *   - 于是「尾数 × 10^k」或「尾数 / 10^k」只发生**一次**舍入，
 *     而 IEEE 754 规定正确舍入的结果唯一，必然与标准库一致。
 *   这是 Clinger 的经典结论，不是近似——判据之外的输入一律返回 false，
 *   由调用方退回 from_chars。
 *
 * 为什么值得：MSVC 的 from_chars 解析 double 约 47 ns/个，百万点 CSV
 * 每点 4 个数就是 187 ms（单线程），占整份文件解析时间的 57%。
 *
 * 刻意不接受的写法（全部退回 from_chars）：指数记法（1e5）、`+` 前缀、
 * inf/nan、十六进制、空串、有效数字超过 15 位（尾数会丢精度）。
 */
inline bool parse_plain_decimal(std::string_view text, double& value) {
    if (text.empty()) {
        return false;
    }
    std::size_t i = 0;
    const bool negative = text.front() == '-';
    if (negative) {
        ++i;
    }

    std::uint64_t mantissa = 0;
    int significant = 0;
    int fractional_digits = 0;
    bool seen_dot = false;
    bool seen_digit = false;

    for (; i < text.size(); ++i) {
        const char ch = text[i];
        if (ch == '.') {
            if (seen_dot) {
                return false;
            }
            seen_dot = true;
            continue;
        }
        if (ch < '0' || ch > '9') {
            return false;
        }
        seen_digit = true;
        if (seen_dot) {
            ++fractional_digits;
        }
        // 前导零不计入有效数字（但小数位要计，否则 0.001 的指数会错）。
        if (significant == 0 && ch == '0') {
            continue;
        }
        if (++significant > kMaxFastSignificantDigits) {
            return false;
        }
        mantissa = mantissa * 10u + static_cast<std::uint64_t>(ch - '0');
    }

    if (!seen_digit) {
        return false;
    }
    const int exponent = -fractional_digits;
    if (exponent < -kMaxFastExponent) {
        return false;
    }

    // 指数为负时用除法而不是「乘 10^-k」：10^-k 不可精确表示，乘法会引入
    // 第二次舍入。除法只有一次舍入。
    const double magnitude = exponent >= 0
        ? static_cast<double>(mantissa) * kPow10[exponent]
        : static_cast<double>(mantissa) / kPow10[-exponent];
    value = negative ? -magnitude : magnitude;
    return true;
}

}  // namespace csv_number_detail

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
    /*
     * 快速路径只用于 double。float 退回 from_chars：先算 double 再转 float
     * 是两次舍入，在极端值上与直接按 float 解析（一次舍入）不一致。
     * 附加属性列是 float，但数量极少，不构成成本。
     */
    if constexpr (std::is_same_v<T, double>) {
        if (csv_number_detail::parse_plain_decimal(text, value)) {
            return std::isfinite(value);
        }
    }
    const auto end = text.data() + text.size();
    const auto result = std::from_chars(text.data(), end, value);
    return result.ec == std::errc{} && result.ptr == end && std::isfinite(value);
#endif
}

} // namespace gs3d::data
