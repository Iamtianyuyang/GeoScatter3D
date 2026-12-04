# 目标架构：单一命令层 + 多传输（含 MCP 接入）

> 状态：已交付（命令层 + 多传输 + MCP 接入；2026-10-26 真机验证，2026-12-04
> 复核 25 个动作全部 `bound`）。后续演进仍须遵守本文的单一语义原则。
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

新增（建议放 `native/include/command/` + `native/src/command/`，避免继续堆进 `app`）：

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
4. 现有动作清单（25 项）见 `native/src/ffi/EngineActions.cpp`：
   · camera.input / camera.reset / camera.look_at
   · dataset.load / dataset.load_sample / dataset.load_synthetic /
     dataset.unload / dataset.export
   · render.set_point_size / set_colormap_index / set_point_shape /
     set_value_clip / set_view_scale / set_background /
     set_height_source / set_color_source / set_height_exaggeration
   · pick.point / measure.region_stats / cache.clear / viewport.resize
   · camera.gizmo_axis / dataset.set_point_budget
   · diagnostics.get / frame.capture_png
   每个动作都回读提交后的状态，`ok` 由状态不变量决定；参数非法返回
   `invalid_params` 而不是静默夹取。`pick.point` 是特例：`ok` 只表示
   「查询已执行」，命中与否在 `state.hit` —— 未命中不是工具故障，否则
   会诱导 agent 无意义重试。`measure.region_stats` 已与 A 组共用
   `data::compute_region_stats`（两条数据来源：有源文件时扫完整文件，
   示例/合成数据集在内存点集上统计），不再有第二份统计语义。
5. 现有 `native/include/app/UiActions.hpp` 的字段旗标不删：它是 UI 帧内批处理结构，
   由 `main` 亲和的动作负责把命令折叠成 `UiActions`。`AppState` 同理保持只读投影。

### 2.1 契约与执行体分离（多宿主一致性的实现方式）

`ActionRegistry` 把「契约」和「执行体」分成两步登记：

```cpp
registry.declare(spec);                  // 名字 + params/result schema + affinity
registry.bind(spec.name, handler);       // 本宿主的执行体（引擎=EngineHost）
```

- `invoke()` 对**已声明未绑定**的动作返回 `ok=false, code=unsupported_here`：
  静默成功会让 agent 以为状态已改；报成 `unknown_action` 又会让客户端以为
  动作名写错。两者都不诚实。
- `actions.list` / `actions.describe` 带 `bound` 字段：动作集跨宿主必须一致，
  能力可以不同，所以如实报出来而不是藏起来。
- `bind()` 只允许绑定已声明且尚未绑定的动作：不能凭空造出没有 schema 的
  动作，也不允许偷换已发布动作的执行体。

### 2.2 宿主清单：一个可运行宿主 + 契约/执行体对账（原生 ViewerApp 已随前端迁移消失）

本条原写为"让原生 ViewerApp 与引擎暴露同一份动作面"。前端已在
`a690eb6 feat(flutter): remove ImGui frontend, migrate fully to Flutter` 全量
迁移到 Flutter，ViewerApp 不再作为宿主，故按已交付形态改写。当前动作面的
持有者：

| 宿主 / 对账对象 | 执行体 | 编译产物 | 谁在用 |
|---|---|---|---|
| `gs3d::ffi::EngineHost` | 真实 Vulkan 内核 | `gs3d_ffi.dll` | 已部署 `ui_flutter.exe`（生产路径）、Dart E2E |
| 仅声明宿主（`declare` 不 `bind`） | 无 | 测试内 `ActionRegistry` 实例 | 证明契约与执行体真的分得开 |

两者 `actions.list` 的动作名 / `affinity` / schema 完全一致，能力差别只在
`bound` 字段如实报出。

> 勘误：仓库里**只有 `gs3d::ffi::EngineHost` 一个宿主类**（
> `native/include/ffi/EngineHost.hpp`），不存在 `HeadlessEngineHost` 这个类，也没有
> `gs3d_headless.exe` 这个目标；`HeadlessRenderKernel` 是渲染内核类，不是
> 控制面宿主。离屏渲染能力归 `gs3d::render`，不单独提供第二份动作面。

为什么没有第三个宿主，证据：

| 检查 | 结果 |
|---|---|
| `add_executable(GeoScatter3D` | 无（任何 CMake 文件都没有） |
| `add_library(gs3d_app` | 无定义，只有 `gs3d_app_support` |
| `ViewerAppControlPlane.cpp` | 不被任何 CMake 目标引用（不参与编译；现已随死代码删除） |
| `Viewer*Tests` | 全部在 `GS3D_BUILD_LEGACY_VIEWER_TESTS=OFF` 分支内，默认不构建 |
| 活跃测试里带 Viewer 字样的用例 | 仅 `GeoScatter3D.ViewerFrameClock`（属 app_support，非 viewer 进程） |

即：可运行宿主只有一个——`gs3d_engine_*`（经 FFI 被 Flutter 进程内调用），
与 AGENTS.md R3「单进程 gs3d_engine 是唯一原生渲染路径、禁止双进程 Viewer」
一致。构建树里
构建树里 `gs3d_app.vcxproj` / `gs3d_viewport_lod.vcxproj` 及其 `*.obj` 是目标被
移除后遗留的**孤儿产物**（`ALL_BUILD.vcxproj` 已不引用它们，且这些 .obj 的时间戳
停在 9 月），不代表该路径仍在编译。

同理，部署目录里的 `GeoScatter3D.exe`（旧 viewer 时代的启动壳）也是遗留产物：
当前没有任何 CMake 目标编译旧启动壳 `native/src/main.cpp`（该文件与 viewer 实现已于
本轮一并删除），打包脚本第 4 道校验只校
`ui_flutter.exe`。日常/自动化入口是 **`ui_flutter.exe`**。

因此本轮交付的是**机制 + 进程内两宿主对账测试**（`ControlPlaneTests` 断言
绑定宿主与仅声明宿主给出完全相同的动作名/affinity/schema，差别只在 `bound`；
未绑定动作报 `unsupported_here`；未注册动作在两种宿主上都报 `unknown_action`），
而不是为了凑验收去给一个不存在的进程绑 handler，也不是把 25 个 spec 再拆一份
出来供假想宿主使用（那属于 speculative abstraction）。真正出现第二宿主
（JNI / Rust / 恢复的 viewer）时，它 `declare` 同一份 catalog、只 `bind`
自己驱动得了的动作即可。

**真机验证（2026-10-26，已部署 Runner，非开发树）**

以生产宿主为对象跑完整条链（引擎由 Flutter 侧 `GS3D_CONTROL_PORT=auto`
触发启动，App 自身不调 `controlStart`）：

```powershell
# 1) 从非 exe 目录启动（故意把 CWD 设为 %USERPROFILE%，验证发现不依赖 CWD）
$env:GS3D_CONTROL_PORT='auto'
Start-Process .\ui_flutter.exe -WorkingDirectory $env:USERPROFILE
#    -> 写出 <exe 目录>\tmp\gs3d-control.json
#       {"pid":63736,"port":21357,"transport":"tcp-jsonrpc"}

# 2) 从第三个目录（%TEMP%）不给 --endpoint 直接自检
.\gs3d_mcp.exe --status
#    -> "reachable": true, "port": 21357,
#       "endpoint_source": "...\\runner\\Release\\tmp\\gs3d-control.json",
#       "action_count": 25, "protocol_version": "2025-06-18",
#       每项均带 "bound": true

# 3) 真调用与负路径
.\gs3d_mcp.exe --invoke diagnostics.get '{}'        # ok=true，回读真实相机位姿
                                                       # distance=68.652 fov=45
.\gs3d_mcp.exe --invoke camera.does_not_exist '{}'   # ok=false code=unknown_action exit=1
```

对账：`--status` 报出的 25 个动作名与从 `native/src/ffi/EngineActions.cpp` 直接
提取的 25 个名字 `diff` 为空（同一份注册表，不是两份）。退出后
`Get-Process -Name ui_flutter,gs3d_mcp` 计数为 0，无孤儿进程。
强杀会让端点文件残留（只有 `controlStop()`/引擎销毁会删），此时
`--status` 仍诚实报 `reachable:false`，不会假称可用；现在还会拿端点里的 pid
给出 `code: "stale_endpoint"` 与 `reason`，把“残留文件”与“没开控制面”分开
（处置见 `docs/operations.md` §4.8）。

## 3. 传输矩阵

状态列为实测结论（不是计划）；未做的行如实写"未做"，不再留承诺性描述。

| 传输 | 入口 | 状态 |
|---|---|---|
| FFI（Flutter） | `gs3d_engine_actions_list` / `gs3d_engine_action_describe` / `gs3d_engine_action_execute`；Dart `GeoScatter3dService.executeAction` 只做转发 | 已实现 |
| TCP JSON-RPC（`control/ControlPlane`） | 新增 `actions.list` / `actions.describe` / `actions.invoke`，语义全部委托 `ActionRegistry` | 已实现 |
| TCP（历史 UI 组件通道） | `execute` / `toggle` / `set_value` / `get_state` / `list_components` | **已删除（2026-10）**：生产进程从未注册组件，方法统一回 `-32601`；用 `actions.list` / `actions.invoke` |
| MCP（`native/tools/gs3d_mcp`，stdio） | `tools/list` 由 `actions.list`+`actions.describe` 生成（含 `inputSchema`/`outputSchema`）；`tools/call` 1:1 转发并校验 `structuredContent` | 已实现 |
| CLI（同一个可执行文件） | `gs3d_mcp --actions`、`gs3d_mcp --invoke <name> ['<json>']` | 已实现 |
| 自检 | `gs3d_mcp --status`、`--list-tools`（一次性命令，不经 MCP 客户端） | 已实现 |

CLI 退出码约定：`0` 动作 `ok`；`1` 动作被执行但被拒绝（`unknown_action` /
`invalid_params` / `rejected`，原因在 stdout 的 `code`）；`2` 传输或使用错误
（连不上控制面、命令行 JSON 非法、缺动作名）。把"动作失败"和"通道不通"分成
两个码，脚本才不会把网络问题当成产品缺陷去重试。

**未做（诚实记录，避免文档承诺高于实现）**：

1. `gs3d_ffi_execute_command`（A 组本地查询：`ping` /
   `get_dataset_summary` / `performance.get_metrics` 等）仍保留自己的
   if-chain，没有改成委托 `ActionRegistry`。它的 `performance.get_metrics`
   返回的是占位值（`fps=0`、`cache_hit_rate=99.2`），与
   `diagnostics.get` 的真实读数并存——这是已知的一处语义重复。本轮已把它
   **冻结并标注**：头文件里该段改写为「历史/已废弃」并指向
   `gs3d_engine_action_execute`；`check_engineering_guardrails.py` 新增
   `FFI_METHOD_BRANCH_BASELINE` 棘轮（当前 12 条 `req.method ==` 分支），
   再加一条就 VIOLATION，所以新动作只能进注册表。彻底删除该符号属于对外
   ABI 变更（仓库内已无调用方），留待单独一片。
2. ~~`ComponentRegistry` 那条 UI 组件通道与 `ActionRegistry` 并存~~ ——
   **已收敛（2026-10）**：生产进程从未注册组件，整条通道（含 screenshot/quit）
   已删除，只保留 `ActionRegistry` 一套语义。

### 3.1 MCP facade 的具体形态（决策）

- 独立小 exe `native/tools/gs3d_mcp`，**stdio 传输**，由 agent host 直接 spawn。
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
- 自检模式（不依赖 MCP 客户端）：`gs3d_mcp --status` 验证「端点发现 → TCP →
  actions.list」整条链并输出结构化报告；`gs3d_mcp --list-tools` 把 tools/list 的
  JSON 数组打到 stdout（可 `| jq length`）。两者都是**一次性命令**，引擎没起就
  如实 `reachable:false` + 退出码 1，**绝不回退到内置清单**——facade 里存一份
  动作表就等于制造第二份真相。
- 已实现（S3b）：`native/include/mcp/McpFacade.hpp` + `native/src/mcp/`（纯逻辑，可用假后端单测）
  与 `native/tools/gs3d_mcp.cpp`（stdio ⇄ TCP 传输）。真实链路验收在
  `ui_flutter/test/engine_test.dart` 的 `gs3d_mcp tools/list and tools/call drive
  the real engine`：真实引擎 + 真实 control plane + 真实子进程。
- 只暴露包装过的真实能力；未注册的动作不出现在 `tools/list`。

### 3.2 tools 的输出契约（已实现）

- **协议版本协商**：`Session` 记住 `initialize` 协商结果。支持
  `2025-06-18 / 2025-03-26 / 2024-11-05`；客户端请求其中任一则原样回显，
  不认识时回退到服务器默认版本并置 `negotiated_from_client=false`
  （回显一个没实现的版本，会让客户端按不存在的语义发请求）。
- **outputSchema**：协商到 ≥ `2025-06-18` 时，`tools/list` 每个工具带
  `outputSchema`，其值就是注册表的 `result_schema`（不翻译、不裁剪）。
  E2E 对全部动作逐一比对
  `tool.inputSchema == actions.describe.params_schema` 且
  `tool.outputSchema == actions.describe.result_schema`。
- **structuredContent**：`tools/call` 先按 `result_schema` 校验信封再返回
  `structuredContent`；校验不过说明 handler 与声明漂移了，此时
  `isError=true` 并在 content 里给出 `result_schema violation: <字段>`，
  而不是把一个不符合自己声明的结构喂给客户端。动作没有 `result_schema`
  时（例如未注册动作）不返回 structuredContent——规范只要求
  "声明了 outputSchema 的工具必须返回"。
- **信封 state 是 `object|null`**：`to_json` 失败时也带 `state` 键（值为
  null）；不声明成联合的话，每次动作失败都会被误报成契约违规，
  把真正的原因（`code`/`error`）淹掉。
- **schema 与实现同源**：`envelope_schema()` 由 `to_json()` 的真实形状推导，
  `make_spec` 的 `state_properties` 是必填实参（编译器保证 23 个动作无遗漏），
  `command::validate_envelope_state()` 负责校顶层字段缺失/多余/类型不符。
  已验证该对账非空转：把声明里的 `distance` 改成 `distance_m`，E2E 立即报
  「camera 子状态的字段与声明漂移」。

### 3.3 动作副作用与风险标注

策略（本轮确认）：**全部暴露**，靠 schema + summary + 本节文档标注风险，
不在任何传输侧做动作白名单——白名单就是第二份真相。控制面本身默认关闭、
只绑 127.0.0.1，才是真正的边界。

每个有副作用的动作，`summary` 里带 `副作用：…` 前缀，因此 `tools/list` 的
`description` 与 `--actions` 输出都会把它带给 agent。

| 风险 | 动作 | 副作用 |
|---|---|---|
| 读写任意路径 | `dataset.load`、`dataset.export` | 读调用方指定文件 / 覆盖写文件 |
| 长耗时 | `dataset.load_synthetic`、`cache.clear`、`frame.capture_png` | 生成并上传 GPU 资源 / 重建上传（可能丢一帧）/ CPU 编码大缓冲 |
| 改变呈现 | `viewport.resize`、`camera.*`、`render.*`、`dataset.unload`、`dataset.set_point_budget` | 重建交换链/纹理、改相机位姿、改渲染参数、释放点云、改显存预算 |
| 只读观测 | `diagnostics.get`、`pick.point`、`measure.region_stats` | 无（`measure.region_stats` 会扫完整源文件，大文件上有耗时） |

`dataset.set_point_budget` 特别说明：`0` 表示自动预算（回读
`automatic_budget=true`）；设得过大会拖慢上传，过小会丢细节，所以动作回读
**生效值** `budget` 而不是原样回显入参。

越界值一律 `code=invalid_params` 拒绝，不夹到最近的合法值：`axis: 9`、
`shape: 9` 都必须失败，否则 agent 会以为自己请求的那个视角/形状已生效。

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

> 表中测试计数是各片交付**当时**的值；当前基线（340 通过 / 7 跳过、ctest
> 34/34）见 [`../AGENTS.md`](../AGENTS.md) §3.3 与
> [`engineering.md`](engineering.md) §3。

| Slice | 内容 | 验收 | 状态 |
|---|---|---|---|
| S0 | 文档基线修正（测试数、绑定文件名、动作数） | `AGENTS.md` 与实测一致 | 本次完成 |
| S1 | Dart 呈现层抽象接口 + 边界护栏 | `flutter test` 40 通过/3 跳过不变；护栏能挡住违规 import | 本次完成 |
| S2 | `ActionRegistry` + `actions.list/describe`，先接 2 项相机动作 | 新增 C++ 单测；TCP 与 FFI 调用同一实现 | 已完成（现为 25 项） |
| S3a | 引擎内控制面 + 端点发现 + `actions.*` | 真机 E2E：Dart 直连 127.0.0.1 调 `actions.list/describe/invoke` 全绿 | 本次完成 |
| S3b | `native/tools/gs3d_mcp`（stdio facade） | `tools/list` 与 `actions.list` 逐字段一致 | 已完成 |
| S3c | 动作表扩容（扩到 23 项，含 measure.region_stats）+ `gs3d_mcp` 自检模式 | E2E 断言完整动作集、变更后回读、`--list-tools` 与 `tools/list` 同源 | 已完成 |
| S3d | tools 输出契约：协议协商 + outputSchema + structuredContent 校验 | 见 §3.2；E2E 逐动作对账 schema 一致性 | 已完成 |
| S3e | 动作表扩到 25 项（camera.gizmo_axis、dataset.set_point_budget）+ 副作用标注 | 见 §3.3；E2E 断言副作用真的发生（相机位姿改变） | 已完成 |
| S3f | 宿主一致性真机验证（已部署 Flutter Runner） | 见 §2.2「真机验证」 | 已完成 |
| S4 | `AppState` 收口 / `ViewerApp*` 子系统化 | 仅在 S2/S3 出现真实故障时执行 | 已复核：**不动**（结论见 §7）；且 `ViewerApp*` 已随死代码清理删除，本片前提消失 |

> 本文早期版本把两个宿主写成 `EngineHost` 与 `HeadlessEngineHost`，后者并
> 不存在（只有一个宿主类）；已在 §2.2 勘误。

每片都必须独立通过：`flutter test`、`check_include_deps.py`、
`check_engineering_guardrails.py`、`ctest`，且工作树不留临时产物。

## 6. 明确不做

- 不把 MCP 做成唯一控制通道，也不为 MCP 单独实现一套命令语义。
- 不在传输层各自维护动作表、参数默认值、夹取规则。
- 不回退到 Dart 软件点云预览；引擎不可用必须显式报错。
- 不做全仓目录重排；每片只动必要文件，旧路径在新路径验证前保持可用。

## 7. S4 复核结论：`AppState` 不再"收口"

上一轮架构证据里把 `AppState` 的 fan-in 99 记成"god state"，据此计划把
"明确属于 UI 的字段"抽成子聚合。本轮按字段逐一核对后，**这个计划是错的**，
已撤销，理由如下：

1. **`AppState` 本来就是组合根，不是字段口袋。** 它由 17 个具名子结构组成
   （`panels` / `dataset` / `render_settings` / `debug_log` / `performance` /
   `status_bar` / `dataset_export` / `navigation_map` / `measurement` /
   `region_stats` / `workspace_windows` / `ui_chrome` / `tile_preload` /
   `screenshot_notice` …），没有一个是"无处安放"的散字段。
2. **逐视图的投影/覆盖层数据已经在正确的所有者里。** 轴几何
   （`axis_lines` / `axis_tick_labels`）、gizmo 三轴、悬停 tooltip、选中点、
   框选拖拽、测量覆盖层全部是 `RenderViewState` 的成员
   （`native/include/app/AppState.hpp:260-409`），而 `AppState` 持有
   `std::vector<RenderViewState> render_views`。也就是说它们本来就是
   **每视口**的数据，不是根级单例——不存在"越级共享"的缺陷。
3. **fan-in 99 度量的是"谁读过聚合根"，不是"字段耦合度"。** 字段级统计里
   最高的只有 `dataset`=18 文件、`render_views`=18、`render_settings`=11，
   分布很平，没有单点撕裂。
4. 对这样的组合根做字段搬家属于 `flutter-architecture` 明确警告的
   *file movement without corrected ownership*：改完不会改善所有权，只会
   制造一次大范围机械 diff。

替代动作（本轮实际交付）：**加绝对行数护栏**，让这类载体不再无声膨胀，
而不是现在拆它。

`scripts/check_engineering_guardrails.py` 新增 `AGGREGATE_LINE_BUDGETS`
（不依赖基线的固定上限，`LINE_BUDGETS` 的 baseline 机制不允许新增 key）：

| 载体 | 当前 | 上限 |
|---|---|---|
| `native/include/app/AppState.hpp` | 640 | 660 |
| ~~`native/include/app/ViewerAppGpuPick.hpp`~~ | ~~515~~ | ~~530~~ 已随第二波死代码删除 |

（原本还有第三行 `native/src/app/ViewerAppTileStreaming.cpp` 1011/1030：该文件已随
viewer 死代码一起删除，预算项同步移除。）

上调预算必须在提交信息里说明理由。真正的 S4 拆分（`ViewerApp*` 子系统化——该组文件
已于 2026-10-26 删除，前提消失）
等出现可观测故障再按 `investigative` 流程做，不提前动刀。
