# 文档地图与有效性分级

> 本页回答两件事：**该读哪份**、**哪份已经过期**。规则正文的单一真相在
> [`AGENTS.md`](../AGENTS.md)；本页不重复规则。
>
> 上次核对：2026-12-04（`docs/` 共 35 个 Markdown；其中子系统页 13 个）。

## 一、开工必读

| 顺序 | 文档 | 用途 |
|---|---|---|
| 1 | [`AGENTS.md`](../AGENTS.md) | 红线 R1–R5、四道门禁、动作契约、文档同步标准 |
| 2 | [`product.md`](product.md) | 产品定位、已实现/未实现能力、平台边界 |
| 3 | [`architecture.md`](architecture.md) | 运行时拓扑、模块职责、线程与数据流 |
| 4 | [`engineering.md`](engineering.md) | 环境、构建、门禁命令、取证流程、排障 |
| 5 | [`operations.md`](operations.md) | 构建/运行/控制面/MCP/进程善后操作手册 |

经验与历史坑见 [`../LESSONS.md`](../LESSONS.md)。

## 二、当前有效（权威文档与现行记录）

| 文档 | 作用 |
|---|---|
| [`product.md`](product.md) | **产品唯一权威**：定位、能力矩阵、未实现项、非目标 |
| [`architecture.md`](architecture.md) | **架构唯一权威**：分层、模块、线程、数据流、依赖 |
| [`engineering.md`](engineering.md) | **工程规范唯一权威**：环境/构建/门禁/动作扩展/取证/排障 |
| [`operations.md`](operations.md) | **操作手册**：运行、控制面、MCP、进程善后；§1/§3.2 历史段落已标注 |
| [`architecture-target.md`](architecture-target.md) | 命令层/多传输的目标设计与已交付形态；规则契约的补充说明 |
| [`RULES.md`](RULES.md) | CppStudio 过程状态机、技术叠加层、12 条历史事故红线（不重复 R1–R5） |
| [`config-reference.md`](config-reference.md) | `viewer.toml` 键参考（键仍被 `AppConfig` 解析） |
| [`spec/gs3d-format.md`](spec/gs3d-format.md) | GS3D/LOD/Tile 字节级格式规范 |
| [`spec/vulkan-core.md`](spec/vulkan-core.md) | Vulkan 核心分层与生命周期规则 |
| [`frontend-design-system.md`](frontend-design-system.md) | 前端视觉唯一规范（Liquid Glass 令牌/材质/尺度/动效） |
| [`performance-criteria.md`](performance-criteria.md) | 性能优化判据与基线（保留门槛、仪表、反例） |
| [`frontend-click-audit.md`](frontend-click-audit.md) | 前端逐控件点击审计（方法、账目、待决项） |
| [`flutter-integration-audit.md`](flutter-integration-audit.md) | Flutter 单进程 FFI 接入记录 |
| [`problem-audit-fixes.md`](problem-audit-fixes.md) | 2026-10-27 问题清单的处置真相（测试计数为当时值） |
| [`problem-audit-2026-10-27.md`](problem-audit-2026-10-27.md) | 问题清单原文（工作区新增、未跟踪；状态标注见文首） |
| [`donors/render-readback-and-present.md`](donors/render-readback-and-present.md) | 呈现/回读通路的调研与瓶颈证据 |

## 三、子系统页面（13）

每个已实现子系统一页，统一写职责、关键接口、数据流、状态管理、依赖关系、
已实现/计划与验证方式。

| 子系统 | 页面 |
|---|---|
| 数据格式与读取 | [`subsystems/data-format.md`](subsystems/data-format.md) |
| 预处理 | [`subsystems/preprocess.md`](subsystems/preprocess.md) |
| Vulkan 渲染 | [`subsystems/render-vulkan.md`](subsystems/render-vulkan.md) |
| 相机与交互数学 | [`subsystems/camera.md`](subsystems/camera.md) |
| 引擎运行时与 C-ABI | [`subsystems/engine-runtime.md`](subsystems/engine-runtime.md) |
| 动作语义层 | [`subsystems/action-layer.md`](subsystems/action-layer.md) |
| 控制面 | [`subsystems/control-plane.md`](subsystems/control-plane.md) |
| MCP / CLI | [`subsystems/mcp-cli.md`](subsystems/mcp-cli.md) |
| 应用支撑（配置/会话/状态/系统） | [`subsystems/app-support.md`](subsystems/app-support.md) |
| 平台与基础设施 | [`subsystems/platform-util.md`](subsystems/platform-util.md) |
| UI 元数据注册表 | [`subsystems/ui-metadata.md`](subsystems/ui-metadata.md) |
| Flutter 运行时桥 | [`subsystems/flutter-runtime.md`](subsystems/flutter-runtime.md) |
| Flutter 工作台界面 | [`subsystems/flutter-ui.md`](subsystems/flutter-ui.md) |

## 四、仅历史（不得作为规格或指令）

| 文档 | 为什么保留 |
|---|---|
| [`agents/domain.md`](agents/domain.md) | 已移除的 Multica/superpowers 工作流说明 |
| [`agents/issue-tracker.md`](agents/issue-tracker.md) | 同上；正文称 Multica 为当前工作流，已失效 |
| [`agents/triage-labels.md`](agents/triage-labels.md) | GitHub Issues 标签，已不用 |
| [`compose/spec/ffi-single-process.md`](compose/spec/ffi-single-process.md) | front-matter `status: delivered`；FFI 契约的历史出处 |
| [`compose/spec/fullstack-engine-parity.md`](compose/spec/fullstack-engine-parity.md) | 2026-09-11 收口时的能力对齐矩阵 |

`docs/` 之外：
- [`.claude/docs/`](../.claude/docs) 整树为 GLFW/ImGui 时代历史存档，不要执行其中命令；
- [`ui_flutter/README.md`](../ui_flutter/README.md) 为前端概览（已按当前代码重写，
  详细内容指向本索引与子系统页）。

## 五、文档状态口径

- **当前有效**：描述的对象在代码中存在，关键命令可执行；数字带核对日期。
- **仅历史**：对象已删除或流程已作废；只能用于理解背景。
- **未跟踪/草稿**：工作区新增、尚未纳入提交的文件，按文首状态标注判断。
- 文档与代码冲突时**以代码为准**，并立即修文档；不允许保留虚假设计记录。

## 六、自己动手核对

```powershell
# 文件清单与数量（本页除外）
Get-ChildItem docs -Recurse -Filter *.md | Sort-Object FullName
Get-ChildItem docs/subsystems -Filter *.md | Measure-Object Count   # 期望 13

# 已删除对象只应出现在“历史”段落
rg -n "GeoScatter3D\.exe|--no-welcome|--headless|ViewerApp::run|cmake-build-debug" docs README.md AGENTS.md

# 相对链接抽查（示例：index 里的每个子系统页都存在）
Get-ChildItem docs/subsystems -Filter *.md | ForEach-Object { $_.Name }

# 门禁与基线（详见 engineering.md）
cd ui_flutter; flutter test
python scripts/check_include_deps.py
python scripts/check_engineering_guardrails.py
ctest --test-dir tmp/build-win -C Release --output-on-failure
```
