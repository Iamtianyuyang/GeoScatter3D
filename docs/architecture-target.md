# 目标架构：单一命令层 + 多传输（含 MCP 接入）

> 状态：设计已定，分片实施中。
> 证据基线见 `tmp/arch-evidence-2026-10-25.md`（不在版本库，可重跑生成）。
> 本文只描述「要变成什么」，不重复现状描述。

## 1. 一条原则

**语义只有一个实现，传输可以有多个。** 任何命令的名称、参数、前置条件、
拒绝原因、成功判据、回读字段，只在一个地方定义；FFI、TCP JSON-RPC、MCP、
CLI 都只是把同一个请求送到同一个地方。

推论（都是硬约束）：

- MCP 不是唯一控制方式，也不能是唯一有语义的地方。
- 不允许「MCP 有 45 个工具、Dart 只有 2 个动作、C++ 控制面又是另一套 id」的三份真相。
- 动作被拒绝时不得返回 `ok=true`；成功判据由该动作声明的不变量决定，而不是「没抛异常」。

## 2. C++ 侧：`ActionRegistry` 是唯一语义层

新增（建议放 `include/command/` + `src/command/`，避免继续堆进 `app`）：

```cpp
namespace gs3d::command {

enum class ThreadAffinity { main, render, any };

struct ActionSpec {
    std::string name;                 // "camera.input"，全局唯一
    std::string summary;              // 一行说明（MCP tools/list 用）
    nlohmann::json params_schema;     // JSON Schema（MCP inputSchema 直接复用）
    nlohmann::json result_schema;     // 回读字段
    ThreadAffinity affinity = ThreadAffinity::main;
    std::function<ActionResult(const nlohmann::json&)> handler;
};

struct ActionResult {
    bool ok = false;                  // 由被声明的不变量决定，不是「没抛异常」
    nlohmann::json state = nullptr;    // 提交后的状态片段（before/after 至少给 after）
    std::vector<std::string> warnings;
    nlohmann::json evidence = nullptr; // 视觉/数值证据（如截图 id、统计值）
};

class ActionRegistry {
public:
    void register_action(ActionSpec spec);
    [[nodiscard]] nlohmann::json list() const;                 // 名称 + summary
    [[nodiscard]] nlohmann::json describe(std::string_view) const; // 含 schema
    [[nodiscard]] ActionResult invoke(std::string_view name,
                                      const nlohmann::json& params); // 唯一变更入口
};

} // namespace gs3d::command
```

规则：

1. `invoke` 是唯一变更入口；任何绕过它的写路径都是缺陷。
2. `affinity` 声明执行线程。`main`/`render` 命令必须投递到对应线程队列执行，
   网络与解析线程只做 framing/校验/超时。
3. `params_schema` 是 MCP `tools/list`、Dart 动作面、CLI `--help`、控制面
   `actions.describe` 的**同一个**来源。
4. 现有动作清单见 `src/ffi/EngineActions.cpp`：camera.input / camera.reset /
   camera.look_at / dataset.load / dataset.load_sample / dataset.load_synthetic /
   dataset.unload / render.set_point_size / render.set_colormap_index /
   render.set_point_shape / render.set_value_clip / render.set_view_scale /
   render.set_background / viewport.resize / diagnostics.get / frame.capture_png。
   每个动作都回读提交后的状态，`ok` 由状态不变量决定；参数非法返回
   `invalid_params` 而不是静默夹取。
5. 现有 `include/app/UiActions.hpp` 的字段旗标不删：它是 UI 帧内批处理结构，
   由 `main` 亲和的动作负责把命令折叠成 `UiActions`。`AppState` 同理保持只读投影。

## 3. 传输矩阵

| 传输 | 入口 | 目标形态 |
|---|---|---|
| FFI（Flutter） | 新增 `gs3d_engine_execute_action(e, name, params_json)`；`gs3d_ffi_execute_command` 改为委托 `ActionRegistry` | 与 MCP 同源；A 组只读查询保留 |
| TCP JSON-RPC（已有 `control/ControlPlane`） | `execute` → `ActionRegistry::invoke`；新增 `actions.list` / `actions.describe` | 语义不再走 `ComponentRegistry` 的分支判断 |
| MCP（新 `tools/gs3d_mcp`） | stdio MCP server → 既有 TCP JSON-RPC | `tools/list` 由 `actions.list` 生成；`tools/call` 1:1 转发 |
| CLI | `gs3d_engine --invoke <name> '<json>'` | 人工/脚本复现 MCP 同一条命令（harness 要求保留非 MCP 通道） |

### 3.1 MCP facade 的具体形态（决策）

- 独立小 exe `tools/gs3d_mcp`，**stdio 传输**，由 agent host 直接 spawn。
  不在 C++ 内实现 HTTP/SSE 服务器：当前 `ControlPlane` 已是 127.0.0.1 TCP +
  换行分隔 JSON-RPC，再加一层 HTTP 只是多一处 framing，不增加语义能力。
- 端点发现：引擎/应用启动控制面成功后写 `tmp/gs3d-control.json`
  （`{"pid":…,"port":…,"transport":"tcp-jsonrpc"}`，`tmp/` 已被 gitignore）。
  `gs3d_mcp` 读它连接，避免固定端口冲突。文件缺失 = 应用没开控制面，报结构化错误。
- 已实现（S3a）：`gs3d_engine_control_start/stop/endpoint` C-ABI；
  `GS3D_CONTROL_PORT`（`auto` 或数值）可让引擎在创建时自动开启。控制面
  由专用 drain 线程每 10ms `poll()`，动作再经 `EngineHost::invoke` 落到渲染
  线程——因此不会在渲染线程上自旋等待自己。
- `tools/list` 与 `actions.list` 必须**完全一致**（同一份 schema 生成，不做二次翻译）；
  一致性由集成测试断言，而不是靠约定。
- 已实现（S3b）：`include/mcp/McpFacade.hpp` + `src/mcp/`（纯逻辑，可用假后端单测）
  与 `tools/gs3d_mcp.cpp`（stdio ⇄ TCP 传输）。真实链路验收在
  `ui_flutter/test/engine_test.dart` 的 `gs3d_mcp tools/list and tools/call drive
  the real engine`：真实引擎 + 真实 control plane + 真实子进程。
- 只暴露包装过的真实能力；未实现的动作不出现在 `tools/list`（当前只有
  `camera.input`、`camera.reset` 两项，就先只暴露两项）。

## 4. Dart 侧分层

```
lib/main.dart                                 组合根（唯一允许装配实现的地方）
lib/src/presentation/                         ← 呈现层契约与纯配置
  viewport_controller.dart                    abstract class ViewportController
  viewport_controller_factory.dart            ← 唯一跨界适配点（已落地）
  viewport_debug_config.dart                  编译期开关
lib/src/widgets/  lib/src/layouts/            只依赖 presentation/*
lib/src/ffi/                                  ViewportController 的生产实现 + C-ABI 绑定
```

已经生效的护栏：`scripts/check_engineering_guardrails.py` 的
`flutter presentation boundary` 规则禁止 `widgets/`、`layouts/` 引用
`../ffi/`、`package:ui_flutter/src/ffi/`、`dart:ffi`。

后续（Slice S2 之后）：新增 `presentation/command_client.dart`
（`invoke(name, params)` / `list()` / `describe(name)`），让 Flutter 面板也能
列出与 MCP 完全相同的动作集，UI 与 agent 用同一套契约。

## 5. 分片与验收

| Slice | 内容 | 验收 | 状态 |
|---|---|---|---|
| S0 | 文档基线修正（测试数、绑定文件名、动作数） | `AGENTS.md` 与实测一致 | 本次完成 |
| S1 | Dart 呈现层抽象接口 + 边界护栏 | `flutter test` 40 通过/3 跳过不变；护栏能挡住违规 import | 本次完成 |
| S2 | `ActionRegistry` + `actions.list/describe`，先接 2 项相机动作 | 新增 C++ 单测；TCP 与 FFI 调用同一实现 | 待做 |
| S3a | 引擎内控制面 + 端点发现 + `actions.*` | 真机 E2E：Dart 直连 127.0.0.1 调 `actions.list/describe/invoke` 全绿 | 本次完成 |
| S3b | `tools/gs3d_mcp`（stdio facade） | `tools/list` 与 `actions.list` 逐字段一致 | 已完成 |
| S3c | 动作表扩容到 16 项（camera/dataset/render/viewport/diagnostics/frame） | E2E 断言完整动作集 + 变更后回读 | 本次完成 |
| S4 | `AppState` 收口 / `ViewerApp*` 子系统化 | 仅在 S2/S3 出现真实故障时执行 | 未排期 |

每片都必须独立通过：`flutter test`、`check_include_deps.py`、
`check_engineering_guardrails.py`、`ctest`，且工作树不留临时产物。

## 6. 明确不做

- 不把 MCP 做成唯一控制通道，也不为 MCP 单独实现一套命令语义。
- 不在传输层各自维护动作表、参数默认值、夹取规则。
- 不回退到 Dart 软件点云预览；引擎不可用必须显式报错。
- 不做全仓目录重排；每片只动必要文件，旧路径在新路径验证前保持可用。
