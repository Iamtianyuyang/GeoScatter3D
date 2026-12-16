#pragma once

#include "camera/Camera.hpp"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <optional>

namespace gs3d::camera {

struct CameraInput {
    std::uint32_t viewport_width = 0;
    std::uint32_t viewport_height = 0;

    float delta_x = 0.0f;
    float delta_y = 0.0f;
    float scroll_y = 0.0f;

    // 鼠标在视口本地像素坐标（原点左上角，向下为正）。
    // 与 MouseRay::from_screen 的 mouse_x/mouse_y 约定一致。
    float mouse_x = 0.0f;
    float mouse_y = 0.0f;
    bool mouse_position_valid = false;

    bool rotate = false;
    bool pan = false;

    // True only on the first frame after a left-drag crosses its activation
    // threshold. Rotation itself is incremental and does not depend on it.
    bool rotate_begin = false;

    [[nodiscard]]
    bool interacting() const noexcept {
        return
            (rotate && (delta_x != 0.0f || delta_y != 0.0f)) ||
            (pan && (delta_x != 0.0f || delta_y != 0.0f)) ||
            scroll_y != 0.0f;
    }
};

/*
 * 相机惯性（松手后的动量）。
 *
 * 依据 WWDC18《Designing Fluid Interfaces》：手势结束时动画必须以手指的**那一刻
 * 速度**继续，否则能看见接缝；落点用动量投影而不是「离松手点最近」。三维视口
 * 没有吸附目标，因此等价实现是「速度指数衰减 + 位置积分」：
 *
 *   v(t) = v₀ · rate^(t_ms)          τ = −1 / ln(rate)
 *   总滑行距离 = v₀ · τ
 *
 * 取 rate = 0.975 → τ ≈ 40 ms。2500 px/s 的快速甩动只再滑约 100 px：
 * 有惯性、但不会把模型甩出视野（测绘/制图场景精度优先，不用 Apple 那个
 * 0.998 的滚动衰减率——那个是整页列表的观感）。
 *
 * 可打断性：任何新的指针输入立刻把 [glide_seconds_left_] 归零，
 * 速度也当场按新输入重算，因此「抓住正在滑动的画面」不会跳变。
 */
struct CameraMotionConfig {
    bool inertia_enabled = true;

    /// 每毫秒保留的速度比例（见上方公式）。
    float deceleration_rate = 0.975f;
    /// 低于该速度（像素/秒）直接停，避免无限微动。
    float min_speed = 40.0f;
    /// 单次滑行的最长时间（秒）。
    float max_glide_seconds = 0.35f;
    /// 两次输入间隔超过该值即视为松手（秒）。
    float release_idle_seconds = 0.045f;

    /*
     * 从环境变量读覆盖值，用于**不重编译**地调手感。
     *
     * 为什么是环境变量而不是 TOML：同一套控制器同时被经典查看器（读
     * config/viewer.toml）和 Flutter 工作台（gs3d_ffi.dll，根本不读 TOML）
     * 使用。环境变量是唯一对两边都成立、且不需要新增配置解析的通道；
     * 项目里 GS3D_LOD_TRACE / GS3D_PRESENT_DPR 已是同一约定。
     *
     * 键名与范围（越界或无法解析时**保留默认值**并记一条警告，不抛异常——
     * 手感参数写错不该让应用起不来）：
     *   GS3D_CAMERA_INERTIA=0|1        关闭/开启惯性
     *   GS3D_CAMERA_DECEL=0.90..0.999  每毫秒保留比例，越小停得越快
     *   GS3D_CAMERA_MIN_SPEED=0..2000  像素/秒，低于它直接停
     *   GS3D_CAMERA_MAX_GLIDE=0..2.0   单次滑行时长上限（秒）
     *   GS3D_CAMERA_RELEASE_IDLE=0..0.5 松手判定间隔（秒）
     */
    [[nodiscard]] static CameraMotionConfig from_environment();
};

struct CameraControllerConfig {
    float rotate_speed = 1.0f;
    float pan_speed    = 1.0f;
    float zoom_speed   = 1.0f;

    bool invert_rotate_x = false;
    bool invert_rotate_y = false;
    bool invert_pan_x    = false;
    bool invert_pan_y    = false;

    /*
     * 相机视线俯仰角约束（弧度）。
     * 仅在上下极点前保留 1° 安全余量，防止方位角翻转。
     * 相机可以越过 XY 数据平面，从下方向上观察点云。
     */
    float min_pitch = -1.553f;  // ≈ −89°
    float max_pitch =  1.553f;  // ≈ +89°
};

class CameraController {
public:
    CameraController() = default;

    explicit CameraController(CameraControllerConfig config);

    void set_config(const CameraControllerConfig& config) noexcept;

    void set_bounds(const CameraBounds& bounds) noexcept;

    void set_orbit_pivot(const Vec3& pivot) noexcept;

    void clear_orbit_pivot() noexcept;

    // Mirror the orbit pivot state from another controller. Used by
    // CameraHub propagate callbacks so linked viewports share the same
    // focus point (or both use their data-bounds centre when available).
    void copy_pivot_from(const CameraController& src) noexcept;

    [[nodiscard]]
    std::optional<Vec3> orbit_pivot() const noexcept;

    void focus_on(Camera& camera, const Vec3& point) noexcept;

    // Animate camera to a new target and ortho_height.  Used by both
    // focus_on (ortho_height unchanged) and box-select zoom.
    void animate_to(
        Camera& camera,
        const Vec3& target,
        float ortho_height
    ) noexcept;

    void set_focus_anim_duration(float seconds) noexcept;

    void reset_view(Camera& camera) noexcept;

    [[nodiscard]]
    bool update(
        Camera& camera,
        const CameraInput& input
    ) noexcept;

    void set_motion_config(const CameraMotionConfig& config) noexcept;

    [[nodiscard]]
    const CameraMotionConfig& motion_config() const noexcept {
        return motion_;
    }

    /// 丢弃所有惯性（相机被外部重置、换数据集、切视角时调用）。
    void stop_motion() noexcept;

    /**
     * 是否还有未完成的相机运动（拖拽中，或正在滑行）。
     *
     * 存在的理由是一个自锁：静止跳帧按「场景版本没变」跳过整帧，而惯性
     * 推进在帧内部——一旦停下就再没有帧去推进它，滑行永远开始不了。
     * 调用方必须在跳帧判定前问这一句。
     */
    [[nodiscard]]
    bool has_pending_motion() const noexcept {
        return motion_.inertia_enabled && (dragging_ || glide_seconds_left_ > 0.0f);
    }

    /*
     * 每帧推进惯性。返回 true 表示本帧改动了相机（调用方需要重算 MVP）。
     *
     * 必须由渲染循环每帧调用——只在输入事件里推进就无法产生「松手后继续滑」，
     * 这也是它和 [update] 分开的原因：[update] 的语义是「响应一次输入」。
     */
    [[nodiscard]]
    bool advance(
        Camera& camera,
        float dt_seconds,
        std::uint32_t viewport_width,
        std::uint32_t viewport_height
    ) noexcept;

private:
    void apply_rotate(
        Camera& camera,
        float delta_x,
        float delta_y,
        float viewport_height
    ) noexcept;

    void track_drag_velocity(float delta_x, float delta_y, float dt) noexcept;

private:
    CameraControllerConfig config_{};
    CameraMotionConfig motion_{};
    CameraBounds bounds_{};
    bool has_bounds_ = false;
    std::optional<Vec3> orbit_pivot_{};

    // --- 惯性状态（见 CameraMotionConfig）---
    float drag_velocity_x_ = 0.0f;
    float drag_velocity_y_ = 0.0f;
    /// 当前拖拽走的是平移而不是旋转；滑行必须复用同一条通道。
    bool pan_gesture_ = false;
    bool dragging_ = false;
    float glide_seconds_left_ = 0.0f;
    std::chrono::steady_clock::time_point last_input_time_{};

    // Focus animation: smooth camera transition so tile changes spread
    // across frames instead of all at once (ponytail: avoids multi-frame
    // stutter from massive tile reloads after instant camera jumps).
    std::optional<Vec3> anim_start_pos_{};
    std::optional<Vec3> anim_end_pos_{};
    std::optional<Vec3> anim_start_target_{};
    std::optional<Vec3> anim_end_target_{};
    std::optional<float> anim_start_ortho_h_{};
    std::optional<float> anim_end_ortho_h_{};
    std::chrono::steady_clock::time_point anim_start_time_{};
    float focus_anim_duration_s_ = 0.3f;

    void pan_view(
        Camera& camera,
        float delta_x,
        float delta_y,
        float viewport_height
    ) noexcept;

    void zoom_view(
        Camera& camera,
        float scroll_y,
        float mouse_x,
        float mouse_y,
        float viewport_width,
        float viewport_height,
        bool mouse_position_valid
    ) noexcept;

    void adjust_near_far(Camera& camera) const noexcept;

    [[nodiscard]]
    float min_distance() const noexcept {
        // Allow infinite zoom — only prevent division-by-zero.
        return 1.0e-6f;
    }

    [[nodiscard]]
    float max_distance() const noexcept {
        // 防止滚轮无限缩远把场景滚出视野。绑定到场景包围盒对角线的若干
        // 倍——没有 bounds 时不设上限（沿用旧行为，不强加假设）。
        if (!has_bounds_) {
            return 1.0e9f;
        }
        const Vec3 ext = sub(bounds_.max, bounds_.min);
        const float diag = length(ext);
        return std::max(diag * 50.0f, 1.0f);
    }

    static Vec3 add(const Vec3& a, const Vec3& b) noexcept;
    static Vec3 sub(const Vec3& a, const Vec3& b) noexcept;
    static Vec3 mul(const Vec3& v, float s) noexcept;

    static float dot(const Vec3& a, const Vec3& b) noexcept;
    static Vec3 cross(const Vec3& a, const Vec3& b) noexcept;
    static float length(const Vec3& v) noexcept;
    static Vec3 normalize(const Vec3& v) noexcept;
};

} // namespace gs3d::camera
