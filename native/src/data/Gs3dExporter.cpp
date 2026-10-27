#include "data/Gs3dExporter.hpp"

#include "data/Gs3dReader.hpp"

#include "util/ThreadPool.hpp"
#include <future>
#include <thread>
#include <algorithm>
#include <cctype>
#include <filesystem>
#include <cstdio>
#include <fstream>
#include <iomanip>
#include <locale>
#include <limits>
#include <stdexcept>
#include <string>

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

/*
 * 快格式化（B8）。
 *
 * 为什么要换掉逐 float 的 `operator<<`：导出 100 万点旧实现中位 1321.9ms
 * （n=5，[1284.6, 1957.8]），产物只有 21.4MiB —— 约 16 MiB/s。
 * 慢在 iostream 的 num_put：每个数都要构造 sentry、查 locale、再走一次
 * 通用数值转换。导出是用户点一下就要等的操作，不是后台任务。
 *
 * 为什么允许换：`%.*g` 与 `defaultfloat` 在同一 precision 下表示规则一致，
 * 两侧都跟随 classic locale 的小数点。产物是否逐字节相同**不靠我论证**：
 * Gs3dExporterTests「GS3D export text fingerprint is byte stable」对一组
 * 刻意挑的值（整值、负零、1e20、FLT_MAX、FLT_MIN、9 位有效边界）算文件
 * FNV-1a 指纹，指纹一变就变红。
 */
constexpr int kFloatPrecision = std::numeric_limits<float>::max_digits10;
constexpr std::size_t kFlushThreshold = 1u << 20;  // 1 MiB：不拼整串也不每行一次调用
constexpr std::size_t kParallelThresholdPoints = 64'000;
constexpr std::size_t kMaxExportWorkers = 8;  // 再多就被写盘与内存带宽卡住

void append_float(std::string& out, float value,
                  Gs3dExportNotation notation) {
    // 两条导出路径历史上用不同记法，产物字节也不同：
    //   General  → %.*g + max_digits10（工具路径）
    //   FixedSix → %.6f（内核 dataset.export 路径，fixed + precision(6)）
    // 合并的是“怎么写得快”，不是“写成什么样”。
    // 缓冲区 64：fixed6 碰上 1e38 这种量级会长达 46 字符，48 会截断。
    char buffer[64];
    const int written =
        notation == Gs3dExportNotation::FixedSix
            ? std::snprintf(buffer, sizeof(buffer), "%.6f",
                            static_cast<double>(value))
            : std::snprintf(buffer, sizeof(buffer), "%.*g", kFloatPrecision,
                            static_cast<double>(value));
    if (written > 0) {
        out.append(buffer, static_cast<std::size_t>(written));
    }
}

void append_point(std::string& out, const Gs3dPoint& point, char separator,
                  Gs3dExportNotation notation) {
    append_float(out, point.x, notation);
    out += separator;
    append_float(out, point.y, notation);
    out += separator;
    append_float(out, point.z, notation);
    out += separator;
    append_float(out, point.value, notation);
    out += "\n";
}

void write_points(
    std::ostream& output,
    const std::vector<Gs3dPoint>& points,
    const std::string& format
) {
    output.imbue(std::locale::classic());
    const bool ply = (format == "ply");

    std::string buffer;
    buffer.reserve(kFlushThreshold + 128);
    if (ply) {
        buffer += "ply\n"
                  "format ascii 1.0\n"
                  "comment Exported by GeoScatter3D\n"
                  "element vertex ";
        buffer += std::to_string(points.size());
        buffer += "\n"
                  "property float x\n"
                  "property float y\n"
                  "property float z\n"
                  "property float value\n"
                  "end_header\n";
    } else {
        buffer += "x,y,z,value\n";
    }

    const char separator = ply ? ' ' : ',';
    // 先把表头落下去，行交给共享写入器（内核的 dataset.export 复用同一个）。 
    if (!buffer.empty()) {
        output.write(
            buffer.data(), static_cast<std::streamsize>(buffer.size()));
        buffer.clear();
    }
    write_gs3d_point_rows(
        output, points, separator, Gs3dExportNotation::General);
}


} // namespace

void write_gs3d_point_rows(
    std::ostream& output,
    const std::vector<Gs3dPoint>& points,
    char separator,
    Gs3dExportNotation notation
) {
    /*
     * 只共享“行怎么写”，不共享表头：两条导出路径的表头历史上就不同
     *（工具带 `comment Exported by GeoScatter3D` 行、内核不带；工具 text 模式得
     * CRLF、内核 binary 模式得 LF），归一它们等于改导出格式，
     * 不属于性能改动范围。该事实已记入台账，留给用户决定是否归一。
     */
    if (points.empty()) {
        return;
    }

    /*
     * 并行分块（B10）。
     *
     * 为什么可以并行还不改字节：每行的文本只依赖那一个点（不依赖前一行的状态），
     * 而结果按**下标顺序**拼接，所以分块方式不影响产物 —— 与"贪心顺序相关"的
     * dedupe 不同，那里并行会真的改变输出，所以没并。
     * 阈值 64k：以下任务数太少、池的唤醒成本超过收益（本机实测 200k 点并行约 1.9×）。
     */
    const unsigned hardware = std::thread::hardware_concurrency();
    std::size_t workers = 0;
    if (points.size() >= kParallelThresholdPoints && hardware > 1) {
        workers = std::min<std::size_t>(hardware, kMaxExportWorkers);
    }
    if (workers <= 1) {
        std::string buffer;
        buffer.reserve(kFlushThreshold + 128);
        for (const auto& point : points) {
            append_point(buffer, point, separator, notation);
            if (buffer.size() >= kFlushThreshold) {
                output.write(
                    buffer.data(), static_cast<std::streamsize>(buffer.size()));
                buffer.clear();
            }
        }
        if (!buffer.empty()) {
            output.write(
                buffer.data(), static_cast<std::streamsize>(buffer.size()));
        }
        return;
    }

    const std::size_t chunk =
        (points.size() + workers - 1) / workers;
    gs3d::util::ThreadPool pool(workers);
    std::vector<std::future<std::string>> parts;
    parts.reserve((points.size() + chunk - 1) / chunk);
    for (std::size_t begin = 0; begin < points.size(); begin += chunk) {
        const std::size_t end = std::min(points.size(), begin + chunk);
        parts.push_back(pool.submit(
            [begin, end, &points, separator, notation]() -> std::string {
                // 预留按"每点最长约 40 字节"估一次，避免边拼边扩容。
                std::string local;
                local.reserve((end - begin) * 40);
                for (std::size_t i = begin; i < end; ++i) {
                    append_point(local, points[i], separator, notation);
                }
                return local;
            }));
    }
    for (auto& part : parts) {
        const std::string text = part.get();
        output.write(text.data(), static_cast<std::streamsize>(text.size()));
    }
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
        const auto source = Gs3dReader::read_all(source_path);
        if (source.points.size() != source.header.point_count) {
            result.error = "source point count does not match GS3D header";
            return result;
        }

        const auto parent = target_path.parent_path();
        if (!parent.empty()) {
            std::error_code error;
            std::filesystem::create_directories(parent, error);
            if (error) {
                result.error = "cannot create output directory: " +
                    error.message();
                return result;
            }
        }

        std::ofstream output(target_path, std::ios::out | std::ios::trunc);
        if (!output.is_open()) {
            result.error = "cannot open export target";
            return result;
        }
        write_points(output, source.points, format);
        output.flush();
        if (!output) {
            result.error = "failed while writing export target";
            return result;
        }

        result.success = true;
        result.point_count = source.header.point_count;
        return result;
    } catch (const std::exception& error) {
        result.error = error.what();
        return result;
    }
}

} // namespace gs3d::data
