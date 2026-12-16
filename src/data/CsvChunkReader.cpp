#include "CsvNumber.hpp"
#include "data/CsvChunkReader.hpp"

#include "data/Delimiter.hpp"
#include "data/DataSchema.hpp"

#include <algorithm>
#include <cctype>
#include <fstream>
#include <limits>
#include <stdexcept>
#include <string_view>
#include <utility>
#include <vector>

namespace gs3d::data {
namespace {

// 每块只分配一次列视图。分隔符模式只扫描到最后一个需要校验的列，
// 数字解析时统一去掉两端空白，保留制表符分隔记录中的空列。
class ChunkRowParser {
public:
    explicit ChunkRowParser(const CsvSniffResult& sniff)
        : schema_(sniff.resolved_schema)
        , separator_(sniff.delimiter_mode == DelimiterMode::Comma ? ',' :
                     sniff.delimiter_mode == DelimiterMode::Tab ? '\t' : '\0')
    {
        auto last = std::max({schema_.x_col, schema_.y_col, schema_.z_col,
                              schema_.primary_value_col});
        for (const auto col : schema_.extra_attribute_cols) {
            last = std::max(last, col);
        }
        if (last >= fields_.max_size()) {
            throw std::runtime_error("CsvChunkReader: column index out of range");
        }
        fields_.resize(last + 1);
    }

    bool parse(std::string_view line, CsvRawPoint& point, CsvParseErrorCode& error) {
        if (!split(line)) {
            error = CsvParseErrorCode::TooFewFields;
            return false;
        }

        error = CsvParseErrorCode::InvalidFloat;
        if (!parse_csv_number(fields_[schema_.x_col], point.x) ||
            !parse_csv_number(fields_[schema_.y_col], point.y) ||
            !parse_csv_number(fields_[schema_.z_col], point.z) ||
            !parse_csv_number(fields_[schema_.primary_value_col], point.value)) {
            return false;
        }
        // GS3D 不保存附加属性，但仍需和流式读取一样拒绝缺失或非法的附加值。
        for (const auto col : schema_.extra_attribute_cols) {
            float value;
            if (!parse_csv_number(fields_[col], value)) {
                return false;
            }
        }
        return true;
    }

private:
    static bool is_space(unsigned char c) {
        // 数字占 DAT 绝大多数字节，避免逐个调用运行库的区域设置判定。
        if (c >= '0' && c <= '9') return false;
        return c == ' ' || std::isspace(c) != 0;
    }

    bool split(std::string_view line) {
        if (!separator_) {
            std::size_t i = 0;
            for (auto& field : fields_) {
                while (i < line.size() && is_space(line[i])) ++i;
                const auto start = i;
                while (i < line.size() && !is_space(line[i])) ++i;
                if (i == start) return false;
                field = line.substr(start, i - start);
            }
            return true;
        }

        for (std::size_t i = 0; i < fields_.size(); ++i) {
            const auto end = line.find(separator_);
            fields_[i] = line.substr(0, end);
            if (end == std::string_view::npos) {
                return i + 1 == fields_.size();
            }
            line.remove_prefix(end + 1);
        }
        return true;
    }

    const ResolvedDataSchema& schema_;
    char separator_;
    std::vector<std::string_view> fields_;
};

void update_chunk_bounds(
    CsvChunkStatsResult& result,
    const CsvRawPoint& record
) {
    const double x = record.x;
    const double y = record.y;
    const double z = record.z;
    const float value = record.value;

    if (result.empty) {
        result.xmin = x;
        result.xmax = x;
        result.ymin = y;
        result.ymax = y;
        result.zmin = z;
        result.zmax = z;
        result.value_min = value;
        result.value_max = value;
        result.empty = false;
        return;
    }

    result.xmin = std::min(result.xmin, x);
    result.xmax = std::max(result.xmax, x);
    result.ymin = std::min(result.ymin, y);
    result.ymax = std::max(result.ymax, y);
    result.zmin = std::min(result.zmin, z);
    result.zmax = std::max(result.zmax, z);
    result.value_min = std::min(result.value_min, value);
    result.value_max = std::max(result.value_max, value);
}

// 规划块只规定字节范围。每个线程循环使用小读缓冲，只有跨边界的行需要复制。
template <typename RowCallback>
void for_each_chunk_line(
    const std::filesystem::path& path,
    const CsvByteChunk& chunk,
    const RowCallback& callback
) {
    if (chunk.aligned_end <= chunk.aligned_begin) {
        return;
    }

    /*
     * 读法：256 KiB 块循环 + 跨块残行。
     *
     * 试过改成 MemoryMappedFile 整块扫描（隔离基准里 2.9 GB/s vs 1.9 GB/s），
     * 但端到端没有变化：文件在 sniff/plan 阶段就已经进了页缓存，省下的那次
     * 拷贝被「每块一个映射」的系统调用吃回去了（单线程全解析 269.4 → 268.3 ms，
     * 噪声内）。不引入平台依赖。
     */
    std::ifstream file(path, std::ios::binary);
    if (!file.is_open()) {
        throw std::runtime_error("CsvChunkReader: failed to open file: " + path.string());
    }
    if (chunk.aligned_begin > static_cast<std::uint64_t>(
            std::numeric_limits<std::streamoff>::max()) ||
        !file.seekg(static_cast<std::streamoff>(chunk.aligned_begin))) {
        throw std::runtime_error("CsvChunkReader: failed to seek to chunk");
    }

    constexpr std::size_t kReadBytes = 256 * 1024;
    auto remaining = chunk.aligned_end - chunk.aligned_begin;
    std::vector<char> buffer(static_cast<std::size_t>(
        std::min<std::uint64_t>(remaining, kReadBytes)));
    std::string pending;
    auto line_offset = chunk.aligned_begin;
    while (remaining > 0) {
        const auto count = static_cast<std::streamsize>(
            std::min<std::uint64_t>(remaining, buffer.size()));
        if (!file.read(buffer.data(), count)) {
            throw std::runtime_error("CsvChunkReader: incomplete chunk read");
        }
        remaining -= static_cast<std::uint64_t>(count);
        std::string_view bytes(buffer.data(), static_cast<std::size_t>(count));
        while (!bytes.empty()) {
            const auto end = bytes.find('\n');
            if (end == std::string_view::npos && remaining != 0) {
                pending.append(bytes);
                break;
            }

            auto line = bytes.substr(0, end);
            if (!pending.empty()) {
                pending.append(line);
                line = pending;
            }
            const auto line_bytes = line.size();
            if (!line.empty() && line.back() == '\r') {
                line.remove_suffix(1);
            }
            callback(line, line_offset);
            pending.clear();
            if (end == std::string_view::npos) {
                break;
            }
            line_offset += line_bytes + 1;
            bytes.remove_prefix(end + 1);
        }
    }
}

struct LineCounts {
    std::uint64_t total = 0;
    std::uint64_t data = 0;
};

std::size_t initial_capacity(const CsvByteChunk& chunk) {
    if (chunk.aligned_begin >= chunk.aligned_end) return 0;
    const auto bytes = chunk.aligned_end - chunk.aligned_begin;
    return static_cast<std::size_t>(std::min<std::uint64_t>(bytes / 50 + 1, 65536));
}

template <typename Result, typename RecordCallback>
LineCounts scan_records(
    const std::filesystem::path& path,
    const CsvSniffResult& sniff,
    const CsvByteChunk& chunk,
    const CsvReadConfig& config,
    std::size_t max_errors,
    Result& result,
    const RecordCallback& consume
) {
    result.chunk_id = chunk.chunk_id;
    ChunkRowParser parser(sniff);
    LineCounts lines;
    for_each_chunk_line(path, chunk, [&](std::string_view line, std::uint64_t offset) {
        ++lines.total;
        const auto trimmed = Delimiter::trim_view(line);
        if ((config.skip_empty_lines && trimmed.empty()) ||
            (config.allow_comment_lines && !trimmed.empty() &&
             trimmed.front() == config.comment_char)) {
            return;
        }
        ++lines.data;

        CsvRawPoint point;
        CsvParseErrorCode error;
        if (parser.parse(line, point, error)) {
            consume(point);
            ++result.valid_records;
            return;
        }

        ++result.invalid_records;
        if (result.errors.size() < max_errors) {
            result.errors.push_back({
                .chunk_id = chunk.chunk_id,
                .byte_offset = offset,
                .line_number = lines.total,
                .code = error,
                .line_preview = std::string(trimmed.substr(0, 120))
            });
        }
    });
    return lines;
}

} // namespace

Gs3dPoint CsvRawPoint::rebased(const StatisticsResult& statistics) const {
    const auto local = [](double delta) {
        constexpr double limit = std::numeric_limits<float>::max();
        if (!(delta >= -limit && delta <= limit)) {
            throw std::runtime_error("CSV 坐标跨度超出 GS3D 可表示范围");
        }
        return static_cast<float>(delta);
    };
    return {
        local(x - statistics.origin_x),
        local(y - statistics.origin_y),
        local(z - statistics.origin_z),
        value
    };
}

CsvChunkReader::CsvChunkReader(
    CsvReadConfig read_config,
    CsvChunkReaderConfig chunk_config
)
    : read_config_(std::move(read_config))
    , chunk_config_(std::move(chunk_config))
{
}

CsvChunkStatsResult CsvChunkReader::parse_chunk_for_stats(
    const std::filesystem::path& path,
    const CsvSniffResult& sniff,
    const CsvByteChunk& chunk
) const {
    return parse_chunk_buffered_points(path, sniff, chunk, 0);
}

CsvChunkPointResult CsvChunkReader::parse_chunk_for_points(
    const std::filesystem::path& path,
    const CsvSniffResult& sniff,
    const CsvByteChunk& chunk,
    const StatisticsResult& statistics
) const {
    CsvChunkPointResult result;
    result.points.reserve(initial_capacity(chunk));
    scan_records(path, sniff, chunk, read_config_, chunk_config_.max_error_records,
                 result, [&](const CsvRawPoint& point) {
        result.points.push_back(point.rebased(statistics));
    });
    return result;
}

CsvChunkPointWriteResult CsvChunkReader::parse_chunk_into_points(
    const std::filesystem::path& path,
    const CsvSniffResult& sniff,
    const CsvByteChunk& chunk,
    const StatisticsResult& statistics,
    std::span<Gs3dPoint> output_points
) const {
    CsvChunkPointWriteResult result;
    scan_records(path, sniff, chunk, read_config_, chunk_config_.max_error_records,
                 result, [&](const CsvRawPoint& point) {
        if (result.valid_records >= output_points.size()) {
            throw std::runtime_error(
                "CsvChunkReader: input gained valid records between conversion passes"
            );
        }
        output_points[static_cast<std::size_t>(result.valid_records)] =
            point.rebased(statistics);
    });
    return result;
}

CsvChunkBufferedPointResult CsvChunkReader::parse_chunk_buffered_points(
    const std::filesystem::path& path,
    const CsvSniffResult& sniff,
    const CsvByteChunk& chunk,
    std::size_t max_points
) const {
    CsvChunkBufferedPointResult result;
    result.points.reserve(std::min(initial_capacity(chunk), max_points));
    const auto counts = scan_records(
        path, sniff, chunk, read_config_, chunk_config_.max_error_records,
        result, [&](const CsvRawPoint& point) {
            update_chunk_bounds(result, point);
            if (result.valid_records < max_points) {
                if (result.points.size() == result.points.capacity() &&
                    result.points.size() > max_points / 2) {
                    result.points.reserve(max_points);
                }
                result.points.push_back(point);
            } else if (!result.points.empty()) {
                std::vector<CsvRawPoint>().swap(result.points);
            }
        }
    );
    result.total_lines = counts.total;
    result.data_lines = counts.data;
    return result;
}

} // namespace gs3d::data
