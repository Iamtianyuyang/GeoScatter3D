# 文档地图

> 覆盖依据：`find docs -name '*.md'` 去掉本页后实得 **17** 个文件，本表逐条
> 列出，计数对账 = 当前有效 12 + 仅历史 5 = 17。
- **代码布局（2026-10-26 起）**：原生内核在 `native/include/` 与 `native/src/`；文档与规格
  中若出现裸 `src/`、`include/`，除标注为历史的段落外，一律指 `native/` 下对应目录。

> 规则本身的单一真相在仓库根 [`AGENTS.md`](../AGENTS.md)；本页只回答"该读哪份、哪份已过期"。

## 先说结论

- **开工只读三份就够**：[`AGENTS.md`](../AGENTS.md)（红线 R1–R5、四道质量门禁、新增
  控制面动作的唯一正确做法）、[`architecture-target.md`](architecture-target.md)
  （命令层与传输的单一真相）、[`operations.md`](operations.md)（构建/运行/控制面/
  MCP 接入/进程善后）。
- **只改前端视觉时再加一份**：[`frontend-design-system.md`](frontend-design-system.md)
  （「悬浮仪器岛 · Liquid Glass」的色板、材质档位、尺度/字阶/动效与组件契约；
  令牌的实现真相在 `ui_flutter/lib/src/theme/app_tokens.dart`）。
- 标 **仅历史** 的文件是裁决与事故记录，**不得当作规格或指令**执行。
- `docs/agents/` 整目录属于已移除的 Multica / superpowers 工作流时代。

## 当前有效（13）

| 文档 | 行数 | 状态 | 依据 / 本轮处置 |
|---|---|---|---|
| [`docs/frontend-design-system.md`](docs/frontend-design-system.md) | 547 | **当前有效** | 前端视觉唯一规范：悬浮仪器岛信息架构（三域 rail + 悬浮检查器 + 六向导航球 + 视口浮层）、L0–L3 材质分档与帧预算不变量（chrome 零模糊、检查器唯一真模糊、动态层 ≤2）、深浅双主题色板与按稿对齐的尺度/字阶/动效、组件契约、「不伪装成功」的读数与回读规则、9 色表前端固定映射的局限与已知引擎缺口、三档适配水位、保真收敛结论；§12.1 三种互补评判标准与四条硬失败机器判据、§12.2 不可比区域（84 有基准 / 348 仅自检）、§12.4 逐 crop 验收终态 |
| [`docs/RULES.md`](docs/RULES.md) | 155 | **当前有效** | CppStudio 治理状态机 + 技术叠加层 + 12 条事故红线；红线 #1/#2/#3 与 §三.2/§三.3 已标注"历史/前提已消失" |
| [`docs/architecture-target.md`](docs/architecture-target.md) | 376 | **当前有效** | 单一命令层 + 多传输 + 宿主清单与 Runner 真机验证；AGENTS.md R2 点名引用 |
| [`docs/architecture.md`](docs/architecture.md) | 336 | **当前有效** | 架构与现状；本轮订正模块表/目录树/风险 1/主题段/所有权段（被引 10 处） |
| [`docs/config-reference.md`](docs/config-reference.md) | 164 | **当前有效** | viewer.toml 键参考；自注"仅 workbench 有视觉效果"，键仍被 AppConfig 解析 |
| [`docs/flutter-integration-audit.md`](docs/flutter-integration-audit.md) | 121 | **当前有效** | 接入记录，首行即声明当前权威路径为单进程 FFI、双进程 Viewer 桥已删除 |
| [`docs/donors/render-readback-and-present.md`](donors/render-readback-and-present.md) | — | **当前有效** | 呈现/回读通路的外部方案调研与瓶颈记录：两个已修瓶颈的实测证据、候选判决（VMA/Tracy/vkgs 可用或暂缓；GPL/LGPL/AGPL 因许可不兼容排除）、桌面零拷贝被 Flutter embedder 类型集合卡住的事实、剩余排序与复现命令 |
| [`docs/performance-criteria.md`](docs/performance-criteria.md) | 180 | **当前有效** | 性能优化唯一判据页：保留门槛（交错 ≥3 次、运行时中位 ≥5%、内存/包体/构建 ≥3%、达不到即 revert）、仪表与重建方法（GS3D_BENCH 字段与采样旋钮、GS3D_LOD_TRACE、控制面真机量法）、每条保留优化的机器判据映射与负例、当前基线表、已被实测否证/按红线不动的路径、待决原生事实 E-001~E-003 |
| [`docs/frontend-click-audit.md`](docs/frontend-click-audit.md) | 170 | **当前有效** | 前端逐控件点击审计：穷尽定义=运行时 widget 树枚举（62 元素 + 编译期门控 2）；四道穷尽性自检与双向差集；逐控件点击覆盖账目（每控件一个独立用例）；真引擎 25 项动作往返（哈希验真）；已修 D-101~D-106 与越界待决 X-101~X-107 全账；13 条仪表反模式（红的是仪表不是产品） |
| [`docs/problem-audit-fixes.md`](docs/problem-audit-fixes.md) | 91 | **当前有效** | 问题清单（2026-10-27）集中修复记录：七项逐条「核实结论 / 实测根因 / 常驻判据 / 负例 / 设备证据」，清单描述与实测不符的 7 处修正，本轮我自己犯的 5 类错（含用 git checkout 滚掉未提交修复、把仪表没生效当成产品结论、判据在负例下不红即判据有缺陷），等用户裁决的两件事（4 张像素基线与 jniLibs 两颗陈旧 so），以及 10 层判据索引 |
| [`docs/operations.md`](docs/operations.md) | 548 | **当前有效** | 构建/运行/控制面/MCP/进程善后；§3 加"哪个宿主是活的"横幅、§5 重写、§6 出处改指现状 |
| [`docs/spec/gs3d-format.md`](docs/spec/gs3d-format.md) | 272 | **当前有效** | GS3D / LOD / Tile 二进制格式规范，被格式测试与多处文档交叉引用 |
| [`docs/spec/vulkan-core.md`](docs/spec/vulkan-core.md) | 162 | **当前有效** | Vulkan 核心分层规范；"窗口呈现层"段已改为该类已删除、边界规则继续有效 |

## 仅历史（5）

| 文档 | 行数 | 状态 | 为什么还留着 |
|---|---|---|---|
| [`docs/agents/domain.md`](docs/agents/domain.md) | 26 | **仅历史** | 讲"engineering skills 如何消费领域文档"，服务对象是本轮已精简掉的那批 skills（引用数 1） |
| [`docs/agents/issue-tracker.md`](docs/agents/issue-tracker.md) | 38 | **仅历史（勿照做）** | 正文称任务跟踪已迁 Multica 且是"当前实际工作流"；实测 `Multica` 在现行文档 0 命中，规则已于 2ea65f5 移除。已在文件顶部加降级横幅 |
| [`docs/agents/triage-labels.md`](docs/agents/triage-labels.md) | 19 | **仅历史** | 自带"状态: 历史记录"横幅；GitHub Issues 已不用；引用数 0 |
| [`docs/compose/spec/ffi-single-process.md`](docs/compose/spec/ffi-single-process.md) | 224 | **仅历史（已交付）** | front-matter `status: delivered`；AGENTS.md R10 仍引用它作为 FFI 契约出处——可查不可改 |
| [`docs/compose/spec/fullstack-engine-parity.md`](docs/compose/spec/fullstack-engine-parity.md) | 178 | **仅历史（已交付）** | front-matter `status: delivered`；2026-09-11 收口时的能力对齐矩阵 |

## docs/ 之外的文档树

| 位置 | 处置 |
|---|---|
| [`.claude/docs/`](../.claude/docs)（8 份，末次提交全部 2026-08-15） | **整树视为历史存档（非权威）**。它们描述已删除的 GLFW/ImGui 双进
  程 viewer：`GeoScatter3D.exe`、`ViewerApp::run()`、`--no-welcome` /
  `--headless`、ImGui 面板与浮动 Dock 布局、`cmake-build-debug`。陈旧指涉实测计数：
  `analysis/multi-view-architecture-analysis.md` **39**、`plan/geoscatter3d-tasks.md` 10、
  `benchmark/flicker-audit.md` 4、`plan/phase5-directory-restructure.md` 3、
  `plan/geoscatter3d-competition.md` 2、`benchmark/memory-budget.md` 1，另两份 0。
  **不要执行该树里的命令。** 保留理由：`plan/geoscatter3d-tasks.md` 仍被
  `docs/operations.md` 以 TIA 编号形式引用作事故背景，`benchmark/*` 存有当年显存与
  闪烁预算的实测数据——它们是有据可查的历史，只是不再是规格。
  ⚙ 标注为什么写在本页而不是 `.claude/docs/README.md`：`.gitignore:71` 的
  `/.claude/` 使该目录下**新增文件无法被跟踪**（现存 9 个跟踪文件是规则之前加进去的），
  把真相写在那里等于写在一个仓库看不见的地方。 |
| [`ui_flutter/README.md`](../ui_flutter/README.md) | Flutter 前端专属文档，由根 README.md 索引，不属本表的 C++ 侧文档 |

## 自己动手核对

```bash
find docs -name '*.md' | sort          # 与本表逐条对应（本页 index.md 除外）

# 命中处必须落在"历史 / 已删除"说明段里，不能作为现状或指令出现
grep -rn "GeoScatter3D.exe\|--no-welcome\|--headless\|ViewerApp::run\|cmake-build-debug" \
     docs README.md AGENTS.md CLAUDE.md

grep -rln "Multica" AGENTS.md README.md CLAUDE.md docs/*.md   # 应为空
ls .agents/skills | wc -l              # 精简后 14（清单见 docs/RULES.md 与 AGENTS.md）
```
