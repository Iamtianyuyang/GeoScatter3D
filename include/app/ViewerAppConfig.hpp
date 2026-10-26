#pragma once

/*
 * viewer.toml 的配置投影（[input] [window] [graphics] [camera] [controller]
 * [lod] [tile] [benchmark] [pick_debug]）。
 *
 * 为什么单独成一个头：这些结构体现在是**活代码**（AppConfig 解析、控制面反射、
 * Flutter 读主题/布局默认值都用它），而旧的 `class ViewerApp` 外壳已随前端全量
 * 迁移到 Flutter 删除。以前它们和那个类的声明混在 `ViewerApp.hpp` 里，导致
 * `AppConfig.hpp` 为了拿配置结构体被迫包含一个"有声明、无实现"的类头。
 */

#include <array>
#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace gs3d::app {

enum class InteractiveDisplayMode {
    KeepStableHighQuality,
    AllowCoarseLOD,
    FreezeLastFrameTexture
};



struct ViewerInputConfig {
    // The configured input path is resolved by AppConfigLoader. Leaving this
    // empty keeps a default-constructed config portable instead of smuggling
    // one developer machine's filesystem into every executable.
    std::filesystem::path gs3d_path;

    // Source-field labels for the physical Value and Z channels.
    std::string primary_value_field_name = "fold";
    std::string z_field_name = "elevation";

    // Empty when not in bundle mode (raw .gs3d / .csv / .dat input).
    std::filesystem::path bundle_dir;
};

struct ViewerWindowConfig {
    unsigned int width = 1280;
    unsigned int height = 720;

    std::string title = "GeoScatter3D 三维散点查看器";
    bool resizable = true;

    float ui_scale_multiplier = 1.15f;
    std::string theme = "carbon-blue";
    // 顶层布局："workbench"（方案 A）、"floating-dock"（方案 B）
    // 或 "analysis-rail"（方案 C）。运行时仍可在界面里切换。
    std::string layout = "workbench";

    // --headless 时窗口不显示（无可见 UI、无交互），渲染/交换链/截图
    // 路径与 GUI 模式完全一致。
    bool visible = true;

    // Number of 3D views visible at startup. More can be opened up to 4.
    int viewport_count = 1;
};

struct ViewerGraphicsConfig {
    std::filesystem::path vertex_shader_path;
    std::filesystem::path fragment_shader_path;
    bool enable_validation_layers = true;
    std::string preferred_gpu = "auto";
    std::array<float, 4> clear_color{
        0.118f,
        0.133f,
        0.165f,
        1.0f
    };
    float initial_point_size = 1.5f;
};

struct ViewerCameraConfig {
    std::string mode = "fit";
    std::array<float, 3> position{
        0.0f,
        -14000.0f,
        6000.0f
    };
    std::array<float, 3> target{
        0.0f,
        0.0f,
        0.0f
    };
    std::array<float, 3> up{
        0.0f,
        0.0f,
        1.0f
    };
    float fov_y = 45.0f;
    float near_plane = 1.0f;
    float far_plane = 100000.0f;
};

struct ViewerControllerConfig {
    float rotate_speed = 1.0f;
    float pan_speed = 1.0f;
    float zoom_speed = 1.0f;
    bool invert_rotate_x = false;
    bool invert_rotate_y = false;
    bool invert_pan_x = false;
    bool invert_pan_y = true;
};

struct ViewerLodConfig {
    bool enabled = false;
    bool keep_full_buffer = false;
    std::filesystem::path sidecar_path = "data/test.gs3dlod";
    bool auto_load_sidecar = true;
    std::uint64_t finest_target_points = 2'000'000ull;
    float growth_factor = 1.414f;
    std::uint64_t min_points_per_level = 100'000ull;
    std::string voxel_mode = "XY";
    float voxel_scale = 1.0f;
    double medium_delay_seconds = 0.20;
    double high_delay_seconds = 0.80;
    bool use_lowest_while_interacting = true;
    bool adaptive_interacting_level = false;
    double frame_time_budget_ms = 14.0;
    InteractiveDisplayMode interactive_display_mode =
        InteractiveDisplayMode::KeepStableHighQuality;
    bool verbose = true;
};

struct ViewerTileConfig {
    bool enabled = false;
    std::filesystem::path index_path = "data/test.gs3dtiles.index";
    std::filesystem::path data_path = "data/test.gs3dtiles";
    float min_pixel_size = 50.0f;
    std::uint32_t max_visible_tiles = 0;
    bool use_full_z_range = true;
    bool verbose = true;
    std::uint32_t gpu_cache_max_tiles = 256;
    std::uint64_t gpu_upload_budget_bytes = 32ull * 1024ull * 1024ull;
    std::uint64_t cpu_cache_max_bytes = 512ull * 1024ull * 1024ull;
    bool preload_all = true;
    std::uint64_t preload_max_bytes = 1536ull * 1024ull * 1024ull;
    std::uint64_t preload_upload_budget_bytes = 64ull * 1024ull * 1024ull;
};

struct ViewerBenchmarkConfig {
    bool enabled = false;
    std::uint32_t frame_count = 600;
    std::string present_mode = "auto";
    std::filesystem::path pick_script_path;
    std::filesystem::path pick_result_path;
};

struct ViewerPickDebugConfig {
    bool dump_enabled = false;
    std::filesystem::path dump_dir = "bench/.pick_debug";
    bool dump_once_on_hover = true;
};

struct ViewerAppConfig {
    ViewerInputConfig input;
    ViewerWindowConfig window;
    ViewerGraphicsConfig graphics;
    ViewerCameraConfig camera;
    ViewerControllerConfig controller;
    ViewerLodConfig lod;
    ViewerTileConfig tile;
    ViewerBenchmarkConfig benchmark;
    ViewerPickDebugConfig pick_debug;
};

}  // namespace gs3d::app
