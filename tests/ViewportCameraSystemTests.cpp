#include "app/ViewportCameraSystem.hpp"
#include "camera/CameraController.hpp"

#include <catch2/catch_test_macros.hpp>
#include <catch2/catch_approx.hpp>

#include <cmath>
#include <chrono>
#include <cstdlib>
#include <string>
#include <thread>

TEST_CASE("ViewportCameraSystem owns and updates each viewport", "[viewport_camera]")
{
    const gs3d::camera::CameraBounds bounds{
        .min = {-10.0f, -10.0f, -10.0f},
        .max = {10.0f, 10.0f, 10.0f}
    };
    gs3d::app::ViewportCameraSystem cameras({}, bounds, 2);
    gs3d::camera::Camera camera;
    gs3d::app::ViewportFrameCmd frame;
    frame.index = 1;
    frame.width = 800;
    frame.height = 600;
    frame.mouse_wheel = 1.0f;
    frame.mouse_on_image = true;
    frame.mouse_local_x = 400.0f;
    frame.mouse_local_y = 300.0f;

    CHECK(cameras.viewport_count() == 2);
    CHECK(cameras.contains(1));
    CHECK_FALSE(cameras.contains(2));
    const float before_height = camera.ortho_height();
    const auto update = cameras.update(frame, camera);
    CHECK(update.interacting);
    CHECK(update.camera_changed);
    CHECK(camera.ortho_height() < before_height);
}

namespace {

/// 建一台固定朝向的正交相机 + 挂上数据包围盒的控制器。
gs3d::camera::CameraController make_controller() {
    gs3d::camera::CameraController controller;
    controller.set_bounds({{-10.0f, -10.0f, -10.0f}, {10.0f, 10.0f, 10.0f}});
    return controller;
}

gs3d::camera::Camera make_camera() {
    gs3d::camera::Camera camera;
    camera.set_viewport(800, 600);
    camera.look_at({0.0f, -10.0f, 4.0f}, {0.0f, 0.0f, 0.0f}, {0.0f, 0.0f, 1.0f});
    return camera;
}

gs3d::camera::CameraInput drag_input(float dx, float dy) {
    gs3d::camera::CameraInput input{};
    input.viewport_width = 800;
    input.viewport_height = 600;
    input.rotate = true;
    input.delta_x = dx;
    input.delta_y = dy;
    return input;
}

bool same_position(const gs3d::camera::Vec3& a, const gs3d::camera::Vec3& b) {
    return a.x == b.x && a.y == b.y && a.z == b.z;
}

}  // namespace

/*
 * 惯性：松手后画面必须继续走一小段再停下。
 *
 * 判据不是「走了多远」而是三条可断言的语义：
 *   1) 松手后确实还在动（否则就是「像块石头」）；
 *   2) 每个 tick 的位移单调收敛，最终完全停下（不能永久漂移）；
 *   3) 总滑行距离有界（快速甩动不能把模型甩出视野）。
 *
 * 「松手」用时间判定（release_idle_seconds），所以这里必须真的等一小会儿——
 * 假时间会让用例失去意义。
 */
TEST_CASE("camera glides after release and then comes to rest", "[camera][motion]")
{
    auto controller = make_controller();
    auto camera = make_camera();

    REQUIRE(controller.update(camera, drag_input(24.0f, 0.0f)));
    const auto released_at = camera.position();

    std::this_thread::sleep_for(std::chrono::milliseconds(70));

    int glide_steps = 0;
    float previous_step = 1.0e9f;
    bool monotonic = true;
    for (int frame = 0; frame < 600; ++frame) {
        const auto before = camera.position();
        if (!controller.advance(camera, 0.004f, 800, 600)) {
            break;
        }
        ++glide_steps;
        const float step = std::abs(camera.position().x - before.x) +
                           std::abs(camera.position().y - before.y);
        if (step > previous_step + 1.0e-6f) {
            monotonic = false;
        }
        previous_step = step;
    }

    CHECK(glide_steps > 0);
    CHECK(monotonic);
    CHECK_FALSE(same_position(camera.position(), released_at));
    // 停下之后必须真的不再动。
    CHECK_FALSE(controller.advance(camera, 0.004f, 800, 600));

    // 800x600 视口、24 px 的拖拽 → 速度约 480 px/s。滑行距离应远小于
    // 视口尺寸的一倍，否则一次甩动就把整屏拉走。
    const float travelled = std::abs(camera.position().x - released_at.x) +
                            std::abs(camera.position().y - released_at.y);
    CHECK(travelled < 800.0f);
}

TEST_CASE("camera inertia is interruptible and cancellable", "[camera][motion]")
{
    auto controller = make_controller();
    auto camera = make_camera();
    REQUIRE(controller.update(camera, drag_input(40.0f, 0.0f)));
    std::this_thread::sleep_for(std::chrono::milliseconds(70));
    REQUIRE(controller.advance(camera, 0.008f, 800, 600));

    // 1) 抓住正在滑动的画面：新输入必须当场接管，不能先滑完再响应。
    const auto grabbed_at = camera.position();
    REQUIRE(controller.update(camera, drag_input(-8.0f, 0.0f)));
    CHECK_FALSE(same_position(camera.position(), grabbed_at));
    // 反向输入之后，滑行方向必须跟着反转（速度被新输入覆盖）。
    controller.advance(camera, 0.008f, 800, 600);
    CHECK(camera.position().x > grabbed_at.x);

    // 2) stop_motion() 是硬停：相机被外部复位后不许自己继续转。
    controller.stop_motion();
    const auto frozen_at = camera.position();
    CHECK_FALSE(controller.advance(camera, 0.008f, 800, 600));
    CHECK(same_position(camera.position(), frozen_at));
}

TEST_CASE("zoom applies one-to-one without trailing smoothing", "[camera][motion]")
{
    /*
     * 刻意钉住「滚轮 1:1」：早期实现把滚轮量拆成「立即 60% + 逐帧追 40%」，
     * 结果尾随量依赖帧间隔——帧越快追得越慢，高刷屏上缩放明显滞后，回放里
     * 连 8 帧都推不到位。这里直接比较同一缩放量在「一次下发」与「分两次下发」
     * 下的结果：乘法可交换，必须逐位相等。
     */
    auto once_controller = make_controller();
    auto once_camera = make_camera();
    gs3d::camera::CameraInput scroll{};
    scroll.viewport_width = 800;
    scroll.viewport_height = 600;
    scroll.scroll_y = 3.0f;
    REQUIRE(once_controller.update(once_camera, scroll));
    const float once_height = once_camera.ortho_height();

    auto split_controller = make_controller();
    auto split_camera = make_camera();
    scroll.scroll_y = 1.8f;
    REQUIRE(split_controller.update(split_camera, scroll));
    scroll.scroll_y = 1.2f;
    REQUIRE(split_controller.update(split_camera, scroll));

    CHECK(split_camera.ortho_height() ==
          Catch::Approx(once_height).epsilon(1.0e-6));
    // 没有任何迟到的尾随量。
    CHECK_FALSE(split_controller.advance(split_camera, 0.016f, 800, 600));
}

namespace {

/// 环境变量作用域守卫：Catch2 的用例共享进程环境，必须逐条还原。
struct ScopedEnv {
    explicit ScopedEnv(const char* name, const char* value) : name_(name) {
        const char* previous = std::getenv(name);
        if (previous != nullptr) {
            had_ = true;
            saved_ = previous;
        }
#if defined(_WIN32)
        _putenv_s(name, value == nullptr ? "" : value);
#else
        if (value == nullptr) {
            unsetenv(name);
        } else {
            setenv(name, value, 1);
        }
#endif
    }
    ~ScopedEnv() {
#if defined(_WIN32)
        _putenv_s(name_.c_str(), had_ ? saved_.c_str() : "");
#else
        if (had_) {
            setenv(name_.c_str(), saved_.c_str(), 1);
        } else {
            unsetenv(name_.c_str());
        }
#endif
    }
    ScopedEnv(const ScopedEnv&) = delete;
    ScopedEnv& operator=(const ScopedEnv&) = delete;

private:
    std::string name_;
    std::string saved_;
    bool had_ = false;
};

}  // namespace

/*
 * 手感参数的调参入口。判据是「写错不能把应用弄坏」：
 * 非法值、越界值、空串都必须**保留默认**，而不是抛异常或静默改成边界值。
 */
TEST_CASE("camera motion config reads env overrides and rejects bad values",
          "[camera][motion][config]")
{
    const gs3d::camera::CameraMotionConfig defaults{};

    SECTION("no env vars keeps the built-in feel") {
        const auto config = gs3d::camera::CameraMotionConfig::from_environment();
        CHECK(config.inertia_enabled == defaults.inertia_enabled);
        CHECK(config.deceleration_rate == defaults.deceleration_rate);
        CHECK(config.min_speed == defaults.min_speed);
        CHECK(config.max_glide_seconds == defaults.max_glide_seconds);
        CHECK(config.release_idle_seconds == defaults.release_idle_seconds);
    }

    SECTION("valid overrides are applied verbatim") {
        ScopedEnv decel{"GS3D_CAMERA_DECEL", "0.99"};
        ScopedEnv speed{"GS3D_CAMERA_MIN_SPEED", "12.5"};
        ScopedEnv glide{"GS3D_CAMERA_MAX_GLIDE", "0.8"};
        ScopedEnv idle{"GS3D_CAMERA_RELEASE_IDLE", "0.02"};
        ScopedEnv inertia{"GS3D_CAMERA_INERTIA", "0"};

        const auto config = gs3d::camera::CameraMotionConfig::from_environment();
        CHECK_FALSE(config.inertia_enabled);
        CHECK(config.deceleration_rate == Catch::Approx(0.99f));
        CHECK(config.min_speed == Catch::Approx(12.5f));
        CHECK(config.max_glide_seconds == Catch::Approx(0.8f));
        CHECK(config.release_idle_seconds == Catch::Approx(0.02f));
    }

    SECTION("garbage and out-of-range values fall back to defaults") {
        ScopedEnv decel{"GS3D_CAMERA_DECEL", "very-fast"};
        ScopedEnv speed{"GS3D_CAMERA_MIN_SPEED", "-1"};
        ScopedEnv glide{"GS3D_CAMERA_MAX_GLIDE", "9"};
        ScopedEnv idle{"GS3D_CAMERA_RELEASE_IDLE", ""};
        ScopedEnv inertia{"GS3D_CAMERA_INERTIA", "maybe"};

        const auto config = gs3d::camera::CameraMotionConfig::from_environment();
        CHECK(config.inertia_enabled == defaults.inertia_enabled);
        CHECK(config.deceleration_rate == defaults.deceleration_rate);
        CHECK(config.min_speed == defaults.min_speed);
        CHECK(config.max_glide_seconds == defaults.max_glide_seconds);
        CHECK(config.release_idle_seconds == defaults.release_idle_seconds);
    }
}
