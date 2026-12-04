# 动作语义层（ActionRegistry）

> 状态：已实现 | 源码：`native/include/command/`、`native/src/command/`、
> 注册点 `native/src/ffi/EngineActions.cpp`

## 职责

- 用**唯一注册表**定义所有控制面动作：名字、summary、参数 schema、结果
  schema、线程亲和。
- 提供唯一执行入口 `invoke()`：未注册动作返回 `unknown_action`，已声明未
  绑定返回 `unsupported_here`，参数非法返回 `invalid_params`。
- 生成统一结果信封：`{ok, code?, error?, state?, warnings?, evidence?}`，
  供 JSON-RPC 与 MCP 共用。

## 关键接口

```cpp
struct ActionSpec {
    std::string name;            // "camera.input"
    std::string summary;
    nlohmann::json params_schema;
    nlohmann::json result_schema;
    ThreadAffinity affinity;     // main / render / any
};
struct ActionResult {
    bool ok = false;
    std::string code;            // unknown_action / invalid_params / unsupported_here / rejected
    nlohmann::json state = nullptr;
    std::vector<std::string> warnings;
    nlohmann::json evidence = nullptr;
    std::string error;
};
```

| 接口 | 说明 |
|---|---|
| `register_action(spec, handler)` | 声明 + 绑定（名字重复/空 handler 拒绝） |
| `declare(spec)` / `bind(name, handler)` | 契约与执行体分离；多宿主可安装同一 catalog |
| `list()` / `describe(name)` | 发现端点；`describe` 含两份 schema |
| `invoke(name, params)` | 唯一变更入口 |
| `to_json(ActionResult)` / `envelope_schema(...)` | 统一信封与 schema 推导 |

## 当前动作（25 个，2026-12-04 实测）

- 相机：`camera.input`、`camera.reset`、`camera.look_at`、`camera.gizmo_axis`
- 数据集：`dataset.load`、`dataset.load_sample`、`dataset.load_synthetic`、
  `dataset.unload`、`dataset.export`、`dataset.set_point_budget`
- 渲染：`render.set_point_size`、`set_colormap_index`、`set_point_shape`、
  `set_value_clip`、`set_view_scale`、`set_background`、`set_height_source`、
  `set_color_source`、`set_height_exaggeration`
- 观测/分析：`pick.point`、`measure.region_stats`、`diagnostics.get`
- 其他：`cache.clear`、`viewport.resize`、`frame.capture_png`

全部动作 `affinity=render`，由 `EngineHost::invoke` 投递渲染线程执行。

## 数据流

```text
FFI action_execute / TCP actions.invoke / MCP tools/call / CLI --invoke
                        │
                        ▼
                 ActionRegistry::invoke(name, params)
                        │  schema 校验（handler 内）
                        ▼
              handler → EngineHost::invoke → 渲染线程
                        │
                        ▼
        ActionResult{ok, code, state, warnings, evidence}
                        │
                        ▼
     统一信封 JSON（FFI 字符串 / JSON-RPC result / MCP structuredContent）
```

## 状态管理

- 注册表条目在启动时注册，运行期不可变；`bind` 只能绑定已声明且未绑定的动作。
- `ok=true` 必须由动作声明的不变量决定；变更类动作在 `state` 回读提交后的值。
- `pick.point` 的 `ok` 只表示“查询已执行”，命中与否在 `state.hit`。
- 参数越界不夹取：`shape: 9`、`axis: 9` 必须 `invalid_params`。

## 依赖关系

- 依赖：`nlohmann/json`（schema/信封），不依赖 Vulkan/引擎。
- 被依赖：`ffi`（注册与执行）、`control`（actions.* 分发）、`mcp`（tools 映射）。
- 传输层不得复制语义（红线 R2）。

## 已实现 / 计划

- 已实现：25 个动作、声明/绑定分离、统一信封与 schema 校验。
- 计划：新增动作只改 `EngineActions.cpp` 并同步 E2E 动作集断言。

## 验证

- `ctest -R "ActionRegistry|ControlPlane|McpFacade"`。
- 真机：`gs3d_mcp.exe --status` → `action_count=25`，每项 `bound=true`；
  `--invoke camera.ghost` → `unknown_action`，`shape:9` → `invalid_params`。
