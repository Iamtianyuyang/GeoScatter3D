#include "data/Gs3dExporter.hpp"

#include "data/Gs3dReader.hpp"
#include "util/ThreadPool.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <charconv>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <future>
#include <locale>
#include <optional>
#include <system_error>
#include <span>
#include <stdexcept>
#include <string>
#include <thread>

namespace gs3d::data {

namespace {

[[nodiscard]] std::string normalized_format(std::string format) {
    std::transform(
        format.begin(), format.end(), format.begin(),
        [](unsigned char character) {
            return static_cast<char>(std::tolower(character));
        }
    );
    return format;
}

// 双精度最短往返记法最多 24 字节，每个字段另留分隔符或换行的位置。
constexpr std::size_t kFieldBytes = 32;
constexpr std::size_t kPointsPerBlock = 8192;
#if defined(__ANDROID__)
constexpr unsigned kMaxBlocks = 3;
#else
constexpr unsigned kMaxBlocks = 4;
#endif

[[nodiscard]] std::streamsize format_rows(char* bytes,
                                          char separator,
                                          const Gs3dHeader& header,
                                          std::span<const Gs3dPoint> points) {
    auto* cursor = bytes;
    auto append = [&](auto value, char suffix) {
        if (!std::isfinite(value)) {
            throw std::runtime_error("源数据包含无效坐标或属性，导出已取消");
        }
        auto [end, error] = std::to_chars(cursor, cursor + kFieldBytes - 1, value);
        if (error != std::errc{}) throw std::runtime_error("点坐标格式化失败");
        *end = suffix;
        cursor = end + 1;
    };
    for (const auto& point : points) {
        append(header.origin_x + point.x, separator);
        append(header.origin_y + point.y, separator);
        append(header.origin_z + point.z, separator);
        append(point.value, '\n');
    }
    return cursor - bytes;
}

void write_rows(std::ostream& output,
                char separator,
                const Gs3dHeader& header,
                std::span<const Gs3dPoint> points) {
    auto slots = points.size() < 8 * kPointsPerBlock
        ? 1u : std::clamp(std::thread::hardware_concurrency(), 1u, kMaxBlocks);
    const auto stride = std::min(points.size(), kPointsPerBlock) * 4 * kFieldBytes;
    // 每槽独占最多 1 MiB。线程池先于缓冲区析构，写出异常时也能等到读写结束。
    std::vector<char> storage(slots * stride);
    std::array<std::future<std::streamsize>, kMaxBlocks> pending;
    std::optional<util::ThreadPool> pool;
    if (slots > 1) {
        // 手机的异步任务可能每块都新建线程，同一次导出只启动一组工作线程。
        try {
            pool.emplace(slots);
        } catch (const std::system_error&) {
            slots = 1;
        }
    }
    const auto blocks = (points.size() + kPointsPerBlock - 1) / kPointsPerBlock;
    // 复用槽位前先顺序写出上一块，最后再轮转一圈写完余下的块。
    for (std::size_t i = 0; i < blocks + slots; ++i) {
        const auto slot = i % slots;
        auto* bytes = storage.data() + slot * stride;
        auto& task = pending[slot];
        if (task.valid()) output.write(bytes, task.get());
        if (points.empty()) continue;

        const auto block = points.first(std::min(points.size(), kPointsPerBlock));
        points = points.subspan(block.size());
        if (slots == 1) {
            output.write(bytes, format_rows(bytes, separator, header, block));
        } else {
            task = pool->submit([bytes, separator, &header, block] {
                return format_rows(bytes, separator, header, block);
            });
        }
    }
}

} // namespace

void save_world_points(const std::filesystem::path& target,
                       const std::string& format,
                       const Gs3dHeader& header,
                       const std::vector<Gs3dPoint>& points) {
    namespace fs = std::filesystem;
    const bool csv = format == "csv";
    if (points.size() != header.point_count || points.empty()) {
        throw std::runtime_error("没有点可导出或点数与源数据不符");
    }
    if ((!csv && format != "ply") || target.filename().empty()) {
        throw std::runtime_error("导出格式或路径无效");
    }
    const auto parent = target.parent_path();
    if (!parent.empty()) fs::create_directories(parent);
    // 独占临时目录，避免并发导出共享临时文件。只清理由本次调用创建的条目。
    const auto token = std::chrono::steady_clock::now().time_since_epoch().count();
    const auto stage = parent / (".gs3d-" + std::to_string(token));
    const auto file = stage / "points";
    if (!fs::create_directory(stage)) throw std::runtime_error("无法创建导出临时目录");
    try {
        std::ofstream output;
        output.exceptions(std::ios::badbit | std::ios::failbit);
        output.open(file, std::ios::binary);
        output.imbue(std::locale::classic());
        if (csv) {
            output << "x,y,z,value\n";
        } else {
            output << "ply\nformat ascii 1.0\nelement vertex " << points.size()
                   << "\nproperty double x\nproperty double y\nproperty double z\n"
                      "property float value\nend_header\n";
        }
        write_rows(output, csv ? ',' : ' ', header, points);
        output.close();
        fs::rename(file, target);
    } catch (...) {
        std::error_code ignored;
        fs::remove(file, ignored);
        fs::remove(stage, ignored);
        throw;
    }
    std::error_code ignored;
    fs::remove(stage, ignored);
}

Gs3dExportResult export_gs3d_points(
    const std::filesystem::path& source_path,
    const std::filesystem::path& target_path,
    const std::string& requested_format
) {
    Gs3dExportResult result;
    const std::string format = normalized_format(requested_format);
    if (format != "ply" && format != "csv") {
        result.error = "unsupported export format: " + requested_format;
        return result;
    }
    if (source_path.empty() || target_path.empty()) {
        result.error = "source and target paths are required";
        return result;
    }

    try {
        if (std::filesystem::exists(target_path) &&
            std::filesystem::equivalent(source_path, target_path)) {
            result.error = "不能覆盖正在读取的源文件";
            return result;
        }
        const auto source = Gs3dReader::read_all(source_path);
        save_world_points(target_path, format, source.header, source.points);
        result.success = true;
        result.point_count = source.header.point_count;
        return result;
    } catch (const std::exception& error) {
        result.error = error.what();
        return result;
    }
}

} // namespace gs3d::data
