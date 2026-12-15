#pragma once

/*
 * 引擎动作注册（单一语义层的 C++ 侧实现）。
 *
 * 只依赖 EngineHost：动作不接触不透明句柄 gs3d_engine，全部经
 * `host.invoke(...)` 投递到渲染线程执行，与 ActionSpec::affinity 的声明一致。
 *
 * 新增动作时唯一要改的地方就是这里 + ActionSpec，不需要动 Dart、MCP 或 CLI。
 */

#include "command/ActionRegistry.hpp"
#include "control/CapturedImage.hpp"
#include <optional>
#include "ffi/EngineHost.hpp"

namespace gs3d::ffi {

/// 通过引擎渲染线程读取视口，避免在用户桌面上取图。
[[nodiscard]] std::optional<control::CapturedImage> capture_viewport(EngineHost& host, bool redraw);

/// 引擎与控制面共用相同的渲染快照，参数显示不依赖客户端缓存。
[[nodiscard]] nlohmann::json render_state_json(const HeadlessRenderKernel& kernel);

/// 注册全部引擎动作。返回 false 表示有动作名冲突或空句柄（启动应视为失败）。
[[nodiscard]] bool register_engine_actions(
    command::ActionRegistry& actions,
    EngineHost& host
);

} // namespace gs3d::ffi
