# GeoScatter3D · 智能体指令入口

> 本文件**不再承载第二套规则**。它与 `AGENTS.md` 曾是两份内容，且本份停留在
> 2026-09-12：项目定性还写着"GLFW 查看器"、CTest 基线写 37 组（实测 34）、
> 要求自动化用 `--no-welcome` + 控制面 `quit` + 控制面 `screenshot` 取图、
> 示例命令调用 `scripts/run.ps1` —— 这些对象都已随前端全量迁移到 Flutter 而删除
> （实测：本文原引用的 9 个脚本中 6 个文件不存在）。

## 唯一真相在哪

| 你要找的 | 去这里 |
|---|---|
| 工程红线 R1–R5、四道质量门禁、新增控制面动作的唯一正确做法 | [`AGENTS.md`](AGENTS.md) |
| CppStudio 过程状态机（Standard / Investigative / Governed / Recovery）、技术叠加层契约、12 条历史事故红线 | [`docs/RULES.md`](docs/RULES.md) |
| 架构现状与目标架构 | [`docs/architecture.md`](docs/architecture.md)、[`docs/architecture-target.md`](docs/architecture-target.md) |
| 构建 / 运行 / 控制面 / MCP 接入 / 进程善后 | [`docs/operations.md`](docs/operations.md) |
| 哪些文档是当前有效、哪些只是历史存档 | [`docs/index.md`](docs/index.md) |
| C++/Vulkan 工作路由技能本体 | `.pi/skills/cpp-cuda-vulkan-studio`（由 `docs/RULES.md` 点名） |

原生入口只有一个：`ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe`。
