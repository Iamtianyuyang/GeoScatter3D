#include "app/ViewerCameraFrameSystem.hpp"

#include "app/ViewportCameraSystem.hpp"
#include "camera/CameraHub.hpp"
#include "render/ViewportManager.hpp"

#include <algorithm>

namespace gs3d::app {

InteractionDebouncer::InteractionDebouncer(
    const std::chrono::steady_clock::duration retention
) noexcept
    : retention_(retention)
{
}

bool InteractionDebouncer::update(
    const bool interacting,
    const std::chrono::steady_clock::time_point current_time
) noexcept {
    if (interacting) {
        interacting_until_ = current_time + retention_;
        return true;
    }
    return current_time < interacting_until_;
}

ViewerCameraFrameSystem::ViewerCameraFrameSystem(
    const std::chrono::steady_clock::duration interaction_retention
) noexcept
    : interaction_debouncer_(interaction_retention)
{
}

ViewerCameraFrameResult ViewerCameraFrameSystem::update(
    const ViewerCameraFrameContext& context
) {
    ViewerCameraFrameResult result{
        .streaming_viewport_index = context.streaming_viewport_index
    };

    /*
     * 惯性积分的步长。夹到 [0, 50] ms：窗口被拖动/断点后不能一步积分掉
     * 半个滑行（那会看到画面「跳」一段）。
     */
    float advance_dt = 0.0f;
    if (last_advance_time_.time_since_epoch().count() != 0) {
        advance_dt = std::clamp(
            std::chrono::duration<float>(
                context.current_time - last_advance_time_
            ).count(),
            0.0f,
            0.050f
        );
    }
    last_advance_time_ = context.current_time;

    for (const auto& frame : context.viewport_frames) {
        if (!context.viewport_cameras.contains(frame.index)) {
            continue;
        }

        if ((frame.hovered || frame.active) &&
            result.streaming_viewport_index != frame.index) {
            result.streaming_viewport_index = frame.index;
            result.streaming_viewport_changed = true;
        }

        const auto camera_update = context.viewport_cameras.update(
            frame,
            context.viewport_manager.camera(frame.index)
        );
        result.interacting = result.interacting || camera_update.interacting;
        if (camera_update.camera_changed) {
            result.camera_changed = true;
            result.streaming_viewport_index = frame.index;
            context.camera_hub.propagate(
                frame.index,
                [&](int src, int dst) {
                    context.viewport_cameras.controller(dst)
                        .copy_pivot_from(
                            context.viewport_cameras.controller(src));
                });
        }

    }

    /*
     * 松手后的动量：**每帧**推进，而不是在输入入口里推进。
     * 放在输入入口只会在有指针事件时前进，松手即停——那正是「像块石头」
     * 的来源（与 Flutter 工作台的 HeadlessRenderKernel 同一套契约）。
     *
     * 必须遍历**全部视口**，不能用上面的 viewport_frames：那份列表只在有
     * 输入事件的视口上出现，而惯性按定义发生在**没有输入**的时候。无头自动化
     * （没有鼠标）里它恒为空，于是这里一次都不会执行——正是这一条让
     * 「经典查看器的惯性」在实测中完全失效。
     */
    if (advance_dt > 0.0f) {
        for (int index = 0;
             index < static_cast<int>(context.viewport_cameras.viewport_count());
             ++index) {
            auto& camera = context.viewport_manager.camera(index);
            const std::uint32_t width = camera.viewport_width();
            const std::uint32_t height = camera.viewport_height();
            if (width == 0 || height == 0) {
                continue;
            }
            if (context.viewport_cameras.controller(index).advance(
                    camera, advance_dt, width, height)) {
                result.camera_changed = true;
                result.streaming_viewport_index = index;
                // 滑行期间画面在动，对 LOD/瓦片而言与拖拽等价（默认 keep_stable
                // 会因此保持当前层级，滑行结束后再更新，避免途中闪烁）。
                result.interacting = true;
            }
        }
    }

    if (context.benchmark_orbit) {
        auto& camera = context.viewport_manager.camera(
            result.streaming_viewport_index
        );
        camera.orbit(0.01f, 0.0f);
        camera.zoom(0.999f);
        context.camera_hub.propagate(
            result.streaming_viewport_index,
            [&](int src, int dst) {
                context.viewport_cameras.controller(dst)
                    .copy_pivot_from(
                        context.viewport_cameras.controller(src));
            });
        result.interacting = true;
        result.camera_changed = true;
    }

    result.interacting = interaction_debouncer_.update(
        result.interacting,
        context.current_time
    );
    return result;
}

} // namespace gs3d::app
