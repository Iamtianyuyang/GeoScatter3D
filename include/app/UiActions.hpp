#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace gs3d::app {

struct ViewportFrameCmd {
    int           index = 0;
    int           workspace_id = 0;
    bool          hovered = false;
    bool          active = false;
    std::uint32_t width = 0;
    std::uint32_t height = 0;

    float mouse_delta_x = 0.0f;
    float mouse_delta_y = 0.0f;
    float mouse_wheel = 0.0f;

    // Mouse position in viewport-local pixels (origin top-left), valid
    // only when `mouse_on_image` is true. These coordinates are in the
    // framebuffer/image space consumed by MouseRay::from_screen.
    float mouse_local_x = 0.0f;
    float mouse_local_y = 0.0f;
    bool mouse_on_image = false;

    bool rotate = false;
    bool pan = false;
    bool point_double_clicked = false;
    bool measure_pick_requested = false;

    /*
     * Ctrl+左键拖框完成时为 true，框选矩形以视口本地像素坐标给出
     * （原点在视口左上角，与 MouseRay::from_screen 的 mouse_x/mouse_y
     * 约定一致）。只在松开鼠标的那一帧为 true，下一帧自动复位。
     */
    bool  box_select_completed = false;
    float box_select_min_x = 0.0f;
    float box_select_min_y = 0.0f;
    float box_select_max_x = 0.0f;
    float box_select_max_y = 0.0f;

    /*
     * Shift+左键拖框统计完成时为 true（测量模式下）。
     * 坐标约定同 box_select_completed。
     */
    bool  stats_select_completed = false;
    float stats_select_min_x = 0.0f;
    float stats_select_min_y = 0.0f;
    float stats_select_max_x = 0.0f;
    float stats_select_max_y = 0.0f;

    [[nodiscard]]
    bool interacting() const noexcept {
        return
            (rotate &&
             (mouse_delta_x != 0.0f || mouse_delta_y != 0.0f)) ||
            (pan &&
             (mouse_delta_x != 0.0f || mouse_delta_y != 0.0f)) ||
            mouse_wheel != 0.0f;
    }
};

struct RenderSettingsCommand {
    bool has_viewport_scope = false;
    std::vector<int> viewport_indices;

    bool  point_size_changed = false;
    float point_size = 1.0f;

    bool height_by_changed = false;
    int  height_by_index = 0;
    bool height_exag_changed = false;
    float height_exag = 1.0f;

    bool color_by_changed = false;
    int  color_by_index = 0;

    bool colormap_changed = false;
    int  colormap_index = 8;

    bool  value_clip_changed = false;
    bool  value_clip_enabled = false;
    float value_clip_min = 0.0f;
    float value_clip_max = 1.0f;

    bool point_shape_changed = false;
    int  point_shape = 0;
};

struct UiActions {
    bool open_requested = false;
    bool open_bundle_requested = false;
    bool show_welcome_requested = false;
    std::string open_project_path;
    std::string open_raw_data_path;
    bool save_requested = false;
    bool add_data_requested = false;
    bool remove_requested = false;
    bool properties_requested = false;
    bool screenshot_requested = false;
    bool preferences_requested = false;
    bool clear_cache_requested = false;
    bool toggle_fullscreen_requested = false;
    bool restore_default_workspace_requested = false;
    int reset_camera_index = -1;
    int camera_view_axis = -1; // 0..5 = +X -X +Y -Y +Z -Z (nav-ball click)

    /*
     * 控制面驱动的增量相机输入（`canvas.viewport` 的 `camera_input` 命令）。
     *
     * 为什么需要它：外部自动化只能 `reset_camera`，无法产生「拖一下然后松手」
     * 这种序列，于是相机惯性（松手后的滑行）在经典查看器里**无法被验证**——
     * 只能靠编译通过来推断。这条命令走的正是鼠标用的同一条 `update()` 通路，
     * 因此速度追踪与滑行语义完全一致。
     */
    struct CameraInputCommand {
        bool requested = false;
        /// -1 = 当前活动视口。
        int viewport_index = -1;
        /// false = 旋转，true = 平移。
        bool pan = false;
        float dx = 0.0f;
        float dy = 0.0f;
        float scroll = 0.0f;  ///< 滚轮刻度（对数缩放）
    } camera_input;

    bool  point_size_changed = false;
    float point_size = 1.0f;

    bool height_by_changed = false;
    int  height_by_index = 0;
    bool height_exag_changed = false;
    float height_exag = 1.0f;

    bool color_by_changed = false;
    int  color_by_index = 0;

    bool colormap_changed = false;
    int  colormap_index = 8;

    bool  value_clip_changed = false;
    bool  value_clip_enabled = false;
    float value_clip_min = 0.0f;
    float value_clip_max = 1.0f;

    bool point_shape_changed = false;
    int  point_shape = 0;

    std::vector<RenderSettingsCommand> render_settings_commands;
    std::vector<ViewportFrameCmd> viewport_frames;
};

} // namespace gs3d::app
