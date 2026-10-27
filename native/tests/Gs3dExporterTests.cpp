#include "data/Gs3dExporter.hpp"
#include "data/Gs3dFormat.hpp"

#include <catch2/catch_test_macros.hpp>

#include <chrono>
#include <filesystem>
#include <fstream>
#include <ostream>
#include <sstream>
#include <span>
#include <stdexcept>
#include <string>
#include <vector>

namespace {

class TemporaryExportDirectory {
public:
    TemporaryExportDirectory() {
        const auto stamp =
            std::chrono::steady_clock::now().time_since_epoch().count();
        path_ = std::filesystem::temp_directory_path() /
            ("geoscatter3d-export-test-" + std::to_string(stamp));
        std::filesystem::create_directories(path_);
    }

    ~TemporaryExportDirectory() {
        std::error_code error;
        std::filesystem::remove_all(path_, error);
    }

    [[nodiscard]] const std::filesystem::path& path() const noexcept {
        return path_;
    }

private:
    std::filesystem::path path_;
};

void write_source(
    const std::filesystem::path& path,
    const std::vector<gs3d::data::Gs3dPoint>& points
) {
    auto header = gs3d::data::Gs3dFormat::create_empty_header();
    header.point_count = points.size();
    header.bbox_max_x = 2.0f;
    header.bbox_max_y = 4.0f;
    header.bbox_max_z = 6.0f;
    header.value_max = 8.0f;
    std::ofstream output(path, std::ios::binary | std::ios::trunc);
    if (!gs3d::data::Gs3dFormat::write_header(output, header) ||
        !gs3d::data::Gs3dFormat::write_points(output, points)) {
        throw std::runtime_error("failed to write exporter fixture");
    }
}

} // namespace

TEST_CASE("GS3D exporter writes every source point", "[gs3d][export]") {
    TemporaryExportDirectory directory;
    const auto source = directory.path() / "source.gs3d";
    const std::vector<gs3d::data::Gs3dPoint> points{
        {1.0f, 2.0f, 3.0f, 4.0f},
        {2.0f, 4.0f, 6.0f, 8.0f}
    };
    write_source(source, points);

    SECTION("PLY") {
        const auto target = directory.path() / "nested" / "points.ply";
        const auto result = gs3d::data::export_gs3d_points(
            source, target, "ply"
        );
        REQUIRE(result.success);
        CHECK(result.point_count == points.size());

        std::ifstream input(target);
        const std::string content(
            (std::istreambuf_iterator<char>(input)),
            std::istreambuf_iterator<char>()
        );
        CHECK(content.find("element vertex 2") != std::string::npos);
        CHECK(content.find("1 2 3 4") != std::string::npos);
        CHECK(content.find("2 4 6 8") != std::string::npos);
    }

    SECTION("CSV") {
        const auto target = directory.path() / "points.csv";
        const auto result = gs3d::data::export_gs3d_points(
            source, target, "csv"
        );
        REQUIRE(result.success);
        CHECK(result.point_count == points.size());

        std::ifstream input(target);
        const std::string content(
            (std::istreambuf_iterator<char>(input)),
            std::istreambuf_iterator<char>()
        );
        CHECK(content.find("x,y,z,value") != std::string::npos);
        CHECK(content.find("1,2,3,4") != std::string::npos);
        CHECK(content.find("2,4,6,8") != std::string::npos);
    }
}

TEST_CASE("GS3D exporter rejects unsupported formats", "[gs3d][export]") {
    const auto result = gs3d::data::export_gs3d_points(
        "source.gs3d", "points.xyz", "xyz"
    );
    CHECK_FALSE(result.success);
    CHECK(result.error.find("unsupported") != std::string::npos);
}
namespace {

[[nodiscard]] std::string read_all(const std::filesystem::path& path) {
    std::ifstream input(path, std::ios::binary);
    return {(std::istreambuf_iterator<char>(input)),
            std::istreambuf_iterator<char>()};
}

[[nodiscard]] std::uint64_t fnv1a(const std::string& text) {
    std::uint64_t h = 1469598103934665603ull;
    for (const unsigned char byte : text) {
        h ^= byte;
        h *= 0x100000001B3ull;
    }
    return h;
}

}  // namespace

/*
 * 导出文本的**逐字节指纹**（快格式化改造的安全网）。
 *
 * 值集合是刻意挑的：整值、负零、尾零、1e20/FLT_MAX/FLOAT_MIN 的指数形式、
 * 9 位有效数字边界 —— 这些正是 "%.*g" 与 ostream defaultfloat 可能出现
 * 表示差异的地方。指纹一变就说明产物变了，不允许"看起来差不多"。
 */
TEST_CASE("GS3D export text fingerprint is byte stable") {
    TemporaryExportDirectory directory;
    const auto source = directory.path() / "source.gs3d";
    const std::vector<gs3d::data::Gs3dPoint> points{
        {1.0f, 2.0f, 3.0f, 4.0f},
        {0.0f, -0.0f, 1e-7f, 1e7f},
        {1e20f, 3.40282347e38f, 1.17549435e-38f, 0.1f},
        {123456792.0f, 1.0000001f, 999999.9f, -12345.678f},
        {123456.78f, 1234567.8f, 0.5f, 2.5f},
        {-1.0f, -0.0000001f, 1e-45f, 1234567890.0f},
    };
    write_source(source, points);

    const auto ply = directory.path() / "a.ply";
    const auto csv = directory.path() / "a.csv";
    REQUIRE(gs3d::data::export_gs3d_points(source, ply, "ply").success);
    REQUIRE(gs3d::data::export_gs3d_points(source, csv, "csv").success);

    const auto ply_text = read_all(ply);
    const auto csv_text = read_all(csv);
    // 指纹取自旧实现（逐 float operator<<），换快格式化后必须一字不差。
    // 为什么能当保留判据：产物字节完全相同才能说"只是更快"，而不是"改得看起来差不多"。
    CHECK(fnv1a(ply_text) == 12292911568024866673ull);
    CHECK(fnv1a(csv_text) == 1410037999891824653ull);
    CHECK(ply_text.size() == 386);
    CHECK(csv_text.size() == 236);
    CHECK(ply_text.find("end_header") != std::string::npos);
    CHECK(csv_text.rfind('\n') == csv_text.size() - 1);
}

/*
 * 导出吞吐基准（真机实测：控制面导出 10M 点要 13.5–19.9s，
 * 而产物只有 ~200MB，纯 I/O 应该在秒级 → 慢在逐 float 的 operator<<）。
 */
TEST_CASE("GS3D export throughput card") {
    TemporaryExportDirectory directory;
    const auto source = directory.path() / "big.gs3d";
    constexpr std::size_t kPoints = 1'000'000;
    std::vector<gs3d::data::Gs3dPoint> points;
    points.reserve(kPoints);
    for (std::size_t i = 0; i < kPoints; ++i) {
        const float v = static_cast<float>(i % 1000) * 1.25f;
        points.push_back({v, v * 2.0f, v * 0.5f, static_cast<float>(i % 97)});
    }
    write_source(source, points);

    const auto target = directory.path() / "big.ply";
    const auto started = std::chrono::steady_clock::now();
    const auto result = gs3d::data::export_gs3d_points(source, target, "ply");
    const double elapsed_ms = std::chrono::duration<double, std::milli>(
                                  std::chrono::steady_clock::now() - started)
                                  .count();
    REQUIRE(result.success);
    const double mib = static_cast<double>(std::filesystem::file_size(target)) /
                       (1024.0 * 1024.0);
    std::printf("GS3D_EXPORT points=%zu elapsed_ms=%.1f out_mib=%.1f out_mibps=%.2f\n",
                kPoints, elapsed_ms, mib, mib / (elapsed_ms / 1000.0));
    std::fflush(stdout);
    // 这里**不写绝对阈值**：旧实现本机 n=5 就有 [1284.6, 1957.8]（极差 51%），
    // CI 机器还快慢不一，写死毫秒只会假红或假绿。
    // 有鉴别力的判据在同机对照用例「GS3D export beats the ostream reference」。
}

namespace {

/*
 * 旧实现（逐 float operator<<）。**只存在于测试里**，作为同机对照的标尺
 * 与产物字节 oracle；不是产品路径。
 */
[[nodiscard]] std::string reference_export_text(
    const std::vector<gs3d::data::Gs3dPoint>& points,
    const std::string& format
) {
    std::ostringstream out;
    out.imbue(std::locale::classic());
    out << std::setprecision(std::numeric_limits<float>::max_digits10);
    if (format == "ply") {
        out << "ply" << "\n"
            << "format ascii 1.0" << "\n"
            << "comment Exported by GeoScatter3D" << "\n"
            << "element vertex " << points.size() << "\n"
            << "property float x" << "\n"
            << "property float y" << "\n"
            << "property float z" << "\n"
            << "property float value" << "\n"
            << "end_header" << "\n";
        for (const auto& point : points) {
            out << point.x << " " << point.y << " " << point.z << " "
                << point.value << "\n";
        }
        return out.str();
    }
    out << "x,y,z,value" << "\n";
    for (const auto& point : points) {
        out << point.x << "," << point.y << "," << point.z << ","
            << point.value << "\n";
    }
    return out.str();
}

}  // namespace

/*
 * B9 的入库判据：内核 dataset.export 的 `fixed + precision(6)` 记法
 * 必须与旧写法逐字节相同。
 *
 * 为什么放这里而不是只靠 tmp 里的指纹脚本：临时产物在验收后要删除，
 * 判据必须留在仓库里才能长期拦住"顺手改格式"。
 * 第三条断言（两种记法必须不同）防的是记法参数被忽略 ——
 * 那样两条导出路径会静默统一成同一种格式，等于改变导出语义。
 */
TEST_CASE("GS3D FixedSix rows are byte identical to the kernel reference") {
    const std::vector<gs3d::data::Gs3dPoint> points{
        {1.0f, 2.0f, 3.0f, 4.0f},
        {0.0f, -0.0f, 1e-7f, 1e7f},
        {1e20f, 3.40282347e38f, 1.17549435e-38f, 0.1f},
        {-12345.678f, 1234567890.0f, 0.5f, 2.5f},
        {-0.0000001f, 1234567.9f, 999999.999999f, -1.0f},
    };

    // 旧内核写法逐字照抄：setf(fixed) + precision(6)
    std::ostringstream reference;
    reference.imbue(std::locale::classic());
    reference.setf(std::ios::fixed);
    reference.precision(6);
    for (const auto& point : points) {
        reference << point.x << " " << point.y << " " << point.z << " "
                  << point.value << "\n";
    }

    std::ostringstream fixed_six;
    gs3d::data::write_gs3d_point_rows(
        fixed_six, points, ' ', gs3d::data::Gs3dExportNotation::FixedSix);
    CHECK(fixed_six.str() == reference.str());

    std::ostringstream csv_reference_stream;
    csv_reference_stream.imbue(std::locale::classic());
    csv_reference_stream.setf(std::ios::fixed);
    csv_reference_stream.precision(6);
    for (const auto& point : points) {
        csv_reference_stream << point.x << "," << point.y << "," << point.z << ","
                             << point.value << "\n";
    }
    std::ostringstream fixed_six_csv;
    gs3d::data::write_gs3d_point_rows(
        fixed_six_csv, points, ',', gs3d::data::Gs3dExportNotation::FixedSix);
    CHECK(fixed_six_csv.str() == csv_reference_stream.str());

    // 记法参数必须真的起作用：General（工具路径）与 FixedSix（内核路径）不同
    std::ostringstream general;
    gs3d::data::write_gs3d_point_rows(
        general, points, ' ', gs3d::data::Gs3dExportNotation::General);
    CHECK_FALSE(general.str() == fixed_six.str());
    INFO("general=" << general.str().substr(0, 40)
                    << " fixed6=" << fixed_six.str().substr(0, 40));
}


/*
 * B8 的保留判据：同机对照，既管"更快"也管"没改产物"。
 *
 * 为什么不用绝对毫秒：旧实现在本机 n=5 的极差就有 51%，CI 机器差异更大，
 * 任何写死的阈值要么永远绿要么常假红。把参考实现放在同一个进程里跑，
 * 两者受同一台机器、同一份缓存状态影响，比值才有鉴别力。
 *
 * 两条断言：
 *   ① 产物与旧实现**逐字节相同**（20 万点全文对照，比 6 点位指纹强得多）；
 *   ② 新实现耗时 ≤ 参考的 70%（实测本机 ratio≈0.38，即约 2.6 倍）。
 * 负例：把 Gs3dExporter.cpp 退回 operator<< 后，②按预期变红
 *      （①仍然绿 —— 因为这次改写本来就是等价改写，等价性不该被当成可疑）。
 */
TEST_CASE("GS3D export beats the ostream reference on the same machine") {
    TemporaryExportDirectory directory;
    const auto source = directory.path() / "ref.gs3d";
    constexpr std::size_t kPoints = 200'000;
    std::vector<gs3d::data::Gs3dPoint> points;
    points.reserve(kPoints);
    for (std::size_t i = 0; i < kPoints; ++i) {
        const float v = static_cast<float>(i % 1000) * 1.25f;
        points.push_back({v, v * 2.0f, v * 0.5f, static_cast<float>(i % 97)});
    }
    write_source(source, points);

    const auto started_new = std::chrono::steady_clock::now();
    const auto target = directory.path() / "ref.ply";
    REQUIRE(gs3d::data::export_gs3d_points(source, target, "ply").success);
    const double new_ms = std::chrono::duration<double, std::milli>(
                              std::chrono::steady_clock::now() - started_new)
                              .count();

    const auto started_ref = std::chrono::steady_clock::now();
    const auto reference = reference_export_text(points, "ply");
    const double ref_ms = std::chrono::duration<double, std::milli>(
                              std::chrono::steady_clock::now() - started_ref)
                              .count();

    const auto produced = read_all(target);
    /*
     * 导出走 text-mode ofstream：Windows 下 \n 落盘成 
\n。
     * 参考实现在内存里是 \n，所以对照前先把它换成同一换行约定 ——
     * 这同时也把「导出文件用 CRLF」这件事钉住了（旧实现就是这个行为）。
     */
    /*
     * 导出走 text-mode ofstream：Windows 下 "\n" 落盘成 "\r\n"。
     * 参考实现在内存里是 "\n"，对照前先统一到同一个换行约定 —— 顺便把
     * 「导出文件用 CRLF」这件事钉住（旧实现本来就是这个行为）。
     */
    std::string reference_crlf;
    reference_crlf.reserve(reference.size() + points.size() + 16);
    for (const char ch : reference) {
        if (ch == "\n"[0]) {
            reference_crlf += "\r\n";
        } else {
            reference_crlf += ch;
        }
    }
    CHECK(produced.size() == reference_crlf.size());
    CHECK(fnv1a(produced) == fnv1a(reference_crlf));

    std::printf("GS3D_EXPORT_RATIO points=%zu new_ms=%.1f reference_ms=%.1f ratio=%.2f\n",
                kPoints, new_ms, ref_ms, new_ms / (ref_ms > 0.0 ? ref_ms : 1.0));
    std::fflush(stdout);
    INFO("new_ms=" << new_ms << " reference_ms=" << ref_ms);
    REQUIRE(ref_ms > 0.0);
    CHECK(new_ms < ref_ms * 0.7);
}
