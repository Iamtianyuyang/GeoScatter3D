#include "data/Gs3dExporter.hpp"
#include "data/Gs3dFormat.hpp"

#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <limits>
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

} // namespace

TEST_CASE("CSV and PLY keep the double origin even for sub-unit features", "[gs3d][export]") {
    TemporaryExportDirectory dir;
    auto header = gs3d::data::Gs3dFormat::create_empty_header();
    header.origin_x = 12345678.125;
    header.origin_y = -23000000.375;
    header.origin_z = 999.125;
    header.point_count = 1;
    const std::vector<gs3d::data::Gs3dPoint> points{{0.25f, -0.5f, 0.125f, 9.25f}};
    const auto csv = dir.path() / "nested" / "point.csv";
    gs3d::data::save_world_points(csv, "csv", header, points);
    CHECK(read_all(csv) == "x,y,z,value\n12345678.375,-23000000.875,999.25,9.25\n");

    const auto ply = dir.path() / "point.ply";
    gs3d::data::save_world_points(ply, "ply", header, points);
    const auto text = read_all(ply);
    CHECK(text.find("element vertex 1\nproperty double x\nproperty double y\nproperty double z\n"
                    "property float value\nend_header\n") != std::string::npos);
    CHECK(text.ends_with("12345678.375 -23000000.875 999.25 9.25\n"));
}

TEST_CASE("CSV and PLY preserve row order across complete and partial blocks", "[gs3d][export]") {
    TemporaryExportDirectory dir;
    auto header = gs3d::data::Gs3dFormat::create_empty_header();
    header.origin_x = 0.125;
    std::vector<gs3d::data::Gs3dPoint> points(9 * 8192 + 1);
    header.point_count = points.size();
    std::string rows;
    for (std::size_t i = 0; i < points.size(); ++i) {
        points[i] = {static_cast<float>(i), 1.0f, -2.5f, 0.1f};
        rows += std::to_string(i) + ".125,1,-2.5,0.1\n";
    }

    const auto csv = dir.path() / u8"实测 点.csv";
    gs3d::data::save_world_points(csv, "csv", header, points);
    CHECK((read_all(csv) == "x,y,z,value\n" + rows));

    const auto ply = dir.path() / u8"实测 点.ply";
    gs3d::data::save_world_points(ply, "ply", header, points);
    std::replace(rows.begin(), rows.end(), ',', ' ');
    const auto ply_header = "ply\nformat ascii 1.0\nelement vertex " + std::to_string(points.size()) +
        "\nproperty double x\nproperty double y\nproperty double z\nproperty float value\nend_header\n";
    CHECK((read_all(ply) == ply_header + rows));
}

TEST_CASE("Export preserves shortest round-trip text for extreme fields", "[gs3d][export]") {
    TemporaryExportDirectory dir;
    auto header = gs3d::data::Gs3dFormat::create_empty_header();
    header.origin_x = std::numeric_limits<double>::lowest();
    header.origin_y = std::numeric_limits<double>::denorm_min();
    header.origin_z = -0.0;
    const auto tiny = std::numeric_limits<float>::denorm_min();
    const auto large = std::numeric_limits<float>::max();
    const std::vector<gs3d::data::Gs3dPoint> points{
        {0.0f, 0.0f, -0.0f, -0.0f},
        {0.0f, 0.0f, -large, large},
        {0.0f, 0.0f, tiny, tiny}
    };
    header.point_count = points.size();
    const auto output = dir.path() / "extreme.csv";
    gs3d::data::save_world_points(output, "csv", header, points);
    CHECK(read_all(output) ==
          "x,y,z,value\n"
          "-1.7976931348623157e+308,5e-324,-0,-0\n"
          "-1.7976931348623157e+308,5e-324,-3.4028234663852886e+38,3.4028235e+38\n"
          "-1.7976931348623157e+308,5e-324,1.401298464324817e-45,1e-45\n");
}

TEST_CASE("Invalid coordinates discard staged output while later blocks are pending", "[gs3d][export]") {
    TemporaryExportDirectory dir;
    auto header = gs3d::data::Gs3dFormat::create_empty_header();
    std::vector<gs3d::data::Gs3dPoint> points(8 * 8192, {1.0f, 2.0f, 3.0f, 4.0f});
    header.point_count = points.size();
    points[8192].y = std::numeric_limits<float>::infinity();
    const auto target = dir.path() / "invalid.ply";
    REQUIRE_THROWS_AS(gs3d::data::save_world_points(target, "ply", header, points), std::runtime_error);
    CHECK(std::filesystem::is_empty(dir.path()));
}

TEST_CASE("Export commits all rows together, keeps previous files on failure", "[gs3d][export]") {
    TemporaryExportDirectory dir;
    const auto output = dir.path() / "result.csv";
    auto header = gs3d::data::Gs3dFormat::create_empty_header();
    std::vector<gs3d::data::Gs3dPoint> points(150000, {1.0f, 2.0f, 3.0f, 4.0f});
    header.point_count = points.size();
    std::ofstream(output, std::ios::binary) << "previous";
    points.back().value = std::numeric_limits<float>::quiet_NaN();
    REQUIRE_THROWS(gs3d::data::save_world_points(output, "csv", header, points));
    CHECK(read_all(output) == "previous");
    points.back().value = 9.125f;
    header.point_count--;
    REQUIRE_THROWS(gs3d::data::save_world_points(output, "csv", header, points));
    CHECK(read_all(output) == "previous");
    header.point_count++;
    gs3d::data::save_world_points(output, "csv", header, points);
    const auto text = read_all(output);
    CHECK(std::count(text.begin(), text.end(), '\n') == 150001);
    CHECK(text.ends_with("1,2,3,9.125\n"));
    for (const auto& entry : std::filesystem::directory_iterator(dir.path())) {
        CHECK(entry.path() == output);
    }
}

TEST_CASE("GS3D exporter refuses to truncate its own source", "[gs3d][export]") {
    TemporaryExportDirectory dir;
    const auto source = dir.path() / "source.gs3d";
    write_source(source, {{1.0f, 2.0f, 3.0f, 4.0f}});
    const auto original = read_all(source);
    CHECK_FALSE(gs3d::data::export_gs3d_points(source, dir.path() / "." / "source.gs3d", "csv").success);
    CHECK(read_all(source) == original);
}
