#include "data/CsvChunkPlanner.hpp"
#include "data/CsvChunkUtils.hpp"

#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>

namespace {

struct PlanInput {
    std::filesystem::path path = std::filesystem::temp_directory_path() /
        ("gs3d-csv-plan-" + std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count()) + ".csv");

    ~PlanInput() {
        std::error_code ec;
        std::filesystem::remove(path, ec);
    }

    void write(std::string_view bytes) const {
        std::ofstream out(path, std::ios::binary | std::ios::trunc);
        out.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
        out.close();
        REQUIRE(out);
    }
};

auto plan(const PlanInput& input, std::uint64_t header_bytes, std::uint64_t chunk_bytes) {
    gs3d::data::CsvSniffResult sniff;
    sniff.header_end_offset = header_bytes;
    return gs3d::data::CsvChunkPlanner::plan(input.path, sniff, {
        .target_chunk_bytes = chunk_bytes,
        .num_threads = 2,
        .min_parallel_file_bytes = 0
    });
}

} // namespace

TEST_CASE("CSV planning skips nominal chunks covered by a long record", "[csv][plan]")
{
    PlanInput input;
    const std::string header = "h\r\n";
    const std::string long_line = std::string(256 * 1024 + 3, 'a') + "\r\n";
    input.write(header + long_line + "b\r\nxyz");
    const auto chunks = plan(input, header.size(), 4);

    REQUIRE(chunks.size() == 3);
    const auto next = header.size() + long_line.size();
    CHECK(chunks[0].chunk_id == 0);
    CHECK(chunks[0].nominal_end == header.size() + 4);
    CHECK(chunks[0].aligned_begin == header.size());
    CHECK(chunks[0].aligned_end == next);
    CHECK(chunks[1].chunk_id == 65537);
    CHECK(chunks[1].nominal_begin == next - 1);
    CHECK(chunks[1].nominal_end == next + 3);
    CHECK(chunks[1].aligned_begin == next);
    CHECK(chunks[1].aligned_end == next + 3);
    CHECK(chunks[2].chunk_id == 65538);
    CHECK(chunks[2].aligned_begin == next + 3);
    CHECK(chunks[2].aligned_end == next + 6);

    input.write(header + std::string(256 * 1024, 'x'));
    const auto final_record = plan(input, header.size(), 1);
    REQUIRE(final_record.size() == 1);
    CHECK(final_record.front().nominal_end == header.size() + 1);
    CHECK(final_record.front().aligned_end == std::filesystem::file_size(input.path));
}

TEST_CASE("CSV sparse plans match independently aligned nominal intervals", "[csv][plan]")
{
    PlanInput input;
    constexpr std::string_view header = "header\r\n";
    constexpr std::string_view bytes = "header\r\n\n1\r\n23456789\n\nab\r\nlast";
    input.write(bytes);
    const auto align = [&](std::size_t offset) {
        if (offset == header.size()) return offset;
        const auto pos = bytes.find('\n', offset - 1);
        return pos == std::string_view::npos ? bytes.size() : pos + 1;
    };
    for (std::size_t target = 0; target <= bytes.size(); ++target) {
        CAPTURE(target);
        const auto chunks = plan(input, header.size(), target);
        const auto stride = std::max<std::size_t>(target, 1);
        std::size_t i = 0;
        for (auto begin = header.size(); begin < bytes.size(); begin += stride) {
            const auto end = std::min(bytes.size(), begin + stride);
            if (align(begin) == align(end)) continue;
            REQUIRE(i < chunks.size());
            const auto& chunk = chunks[i++];
            CHECK(chunk.chunk_id == (begin - header.size()) / stride);
            CHECK(chunk.nominal_begin == begin);
            CHECK(chunk.nominal_end == end);
            CHECK(chunk.aligned_begin == align(begin));
            CHECK(chunk.aligned_end == align(end));
        }
        CHECK(i == chunks.size());
    }
}

TEST_CASE("CSV boundary scans leave the stream at the following record", "[csv][plan]")
{
    PlanInput input;
    constexpr std::string_view bytes = "aaa\r\nbb\nc";
    input.write(bytes);
    std::ifstream file(input.path, std::ios::binary);
    REQUIRE(file);
    CHECK(gs3d::data::align_to_next_record_begin(file, 0) == 0);
    CHECK(gs3d::data::align_to_next_record_begin(file, 4) == 5);
    CHECK(gs3d::data::align_to_next_record_begin(file, 5) == 5);
    std::string line;
    std::uint64_t begin = 0;
    std::uint64_t end = 0;
    REQUIRE(gs3d::data::read_line_at_current_position(file, line, begin, end));
    CHECK(line == "bb");
    CHECK(begin == 5);
    CHECK(end == 8);
    CHECK(gs3d::data::extend_to_record_end(file, 5) == 8);
    CHECK(file.tellg() == std::streampos(8));
    CHECK(gs3d::data::extend_to_record_end(file, 8) == bytes.size());
    CHECK(gs3d::data::extend_to_record_end(file, bytes.size() + 1) == bytes.size());
    CHECK(gs3d::data::align_to_next_record_begin(file, bytes.size() + 1) == bytes.size() + 1);
}
