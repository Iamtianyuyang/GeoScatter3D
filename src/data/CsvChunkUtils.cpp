#include "data/CsvChunkUtils.hpp"

#include <algorithm>
#include <array>
#include <stdexcept>
#include <string_view>

namespace gs3d::data {
namespace {

std::uint64_t scan_record_end(
    std::ifstream& file,
    std::uint64_t offset,
    std::uint64_t total_size
) {
    file.clear();
    if (!file.seekg(static_cast<std::streamoff>(offset))) {
        throw std::runtime_error("CsvChunkUtils: failed to seek to record");
    }

    // 常规数值行只需很短的预读，长行再分块查找换行符，空间与行长无关。
    std::array<char, 16 * 1024> buffer;
    std::size_t window = 128;
    while (offset < total_size) {
        const auto count = static_cast<std::size_t>(
            std::min<std::uint64_t>(total_size - offset, window));
        if (!file.read(buffer.data(), static_cast<std::streamsize>(count))) {
            throw std::runtime_error("CsvChunkUtils: incomplete record read");
        }
        const auto newline = std::string_view(buffer.data(), count).find('\n');
        if (newline != std::string_view::npos) {
            const auto next = offset + newline + 1;
            // 工具调用方可以从当前流位置继续读取下一行。
            if (newline + 1 != count && !file.seekg(static_cast<std::streamoff>(next))) {
                throw std::runtime_error("CsvChunkUtils: failed to seek past record");
            }
            return next;
        }
        offset += count;
        window = buffer.size();
    }
    return total_size;
}

} // namespace

std::uint64_t file_size(std::ifstream& file) {
    const auto current = file.tellg();
    file.clear();
    file.seekg(0, std::ios::end);
    const auto end = file.tellg();
    file.clear();
    file.seekg(current);
    return end >= 0
        ? static_cast<std::uint64_t>(end)
        : 0;
}

std::uint64_t align_to_next_record_begin(
    std::ifstream& file,
    std::uint64_t offset
) {
    const auto total_size = file_size(file);
    if (offset == 0 || offset >= total_size) {
        return offset;
    }

    // 把前一字节纳入扫描，已在行首的偏移不应再跳过整行。
    return scan_record_end(file, offset - 1, total_size);
}

std::uint64_t extend_to_record_end(
    std::ifstream& file,
    std::uint64_t offset
) {
    const auto total_size = file_size(file);
    if (offset >= total_size) {
        return total_size;
    }

    return scan_record_end(file, offset, total_size);
}

bool read_line_at_current_position(
    std::ifstream& file,
    std::string& line,
    std::uint64_t& line_begin_offset,
    std::uint64_t& line_end_offset
) {
    const auto begin = file.tellg();
    if (begin < 0) {
        return false;
    }

    line_begin_offset = static_cast<std::uint64_t>(begin);

    if (!std::getline(file, line)) {
        return false;
    }

    const auto end = file.tellg();
    if (end >= 0) {
        line_end_offset = static_cast<std::uint64_t>(end);
    } else {
        line_end_offset = file_size(file);
    }

    return true;
}

} // namespace gs3d::data
