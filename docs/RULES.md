# GeoScatter3D 规则中间产物：系统工程规范与 CppStudio 治理标准

> 本文档为 GeoScatter3D 项目在接入 `cpp-cuda-vulkan-studio` 治理体系后的**核心规则与中间产物规范**（Rules Intermediate Artifact）。
> 本规范统摄所有参与本项目的智能体与开发人员，定义不可违背红线、架构解耦标准、过程状态机及技术叠加层契约。
> **规则单一真相**：红线、四道质量门禁与控制面动作契约以仓库根 `AGENTS.md` 为准；
> 本文件承载 CppStudio 治理状态机与技术叠加层细则；文档地图见
> [`docs/index.md`](index.md)。标有 **历史** 的条目保留事故背景，但其指令对象已不存在，
> 不得照做（例：`--no-welcome`、控制面 `quit`/`screenshot`、`--headless`、ImGui `ui_scale`）。

---

## 一、CppStudio 过程治理状态机（Process State Machine）

本项目遵循 `cpp-cuda-vulkan-studio` 的渐进式治理模型（Progressive Enforcement）。日常开发中保持工程判断力，不随意堆叠流程，根据任务性质确定唯一活动状态：

### 1. 状态分类与准入
1. **Standard（标准状态）**：
   - **适用**：边界明确、风险已知、影响局部的单一功能新增、缺陷修复或小范围重构。
   - **准则**：单一假设、单次变更、运行规范测试验证后闭环交付。
2. **Investigative（调查状态）**：
   - **适用**：所有权不清晰、架构耦合深、API 行为不确定、性能瓶颈定位、或单一假设验证失败。
   - **准则**：禁止盲目修补代码；必须通过 MCP 图谱、针对性单测、控制面日志或探针搜集确切证据，形成因果链后再制定变更。
3. **Governed（治理状态）**：
   - **适用**：跨子系统架构重构（如 `AppState` 拆解、`run()` 管道化、方案 B/C 废弃代码归档）、多组件联动、接口契约破坏性升级。
   - **准则**：建立显式变更清单与回滚预案，分阶段推进并维持工程护栏（CI 行数预算）。
4. **Recovery（恢复状态）**：
   - **适用**：多次修复循环失败、补丁堆叠、证据矛盾、破坏基本红线。
   - **准则**：立即停止功能迭代，回退到已知稳定提交，排查根因后重新分类。

### 2. 状态转移记录规范
状态转移时在说明中显式记录单行转移标记：
```text
CppStudio state: <Standard|Investigative|Governed|Recovery>; reason=<依据>; evidence=<命令/文件/日志>; exit=<退出条件>
```

---

## 二、不可逾越的工程红线清单（Repository Redlines）

以下 12 条红线由项目历史事故与关键设计裁决沉淀而成，任何提交必须 100% 遵守：

| 编号 | 核心红线 | 详细要求与历史背景 |
| :--- | :--- | :--- |
| **#1** | **自动化进程善后** | 当前唯一宿主是 Flutter Runner `ui_flutter.exe`（引擎在同进程内，无子进程）。自动化**默认不启动 GUI Runner**：需要真引擎证据走 `GS3D_ENGINE_E2E=1 flutter test`。确需启动时后台拉起并记 PID、不抢前台焦点，收尾必须 `Get-Process -Name ui_flutter` 为空，并清掉残留端点文件 `Release/tmp/gs3d-control.json`（关窗与强杀都不删它，只有 `controlStop()`/引擎销毁会删）。**历史**：旧条文要求 `--no-welcome` 启动 + 控制面 `quit` 退出 + 核对 `GeoScatter3D.exe` 消亡——原生 exe、欢迎窗口与 `quit` 方法均已随前端全量迁移到 Flutter 而删除。背景仍有效：TIA-150 曾堆叠 7 个后台进程锁死显存。 |
| **#2** | **严禁操作系统级桌面截屏** | 取图**唯一合法途径**是已注册动作 `frame.capture_png`（原生显存回读，证据进 `evidence.base64`）或 Dart 侧 `RepaintBoundary` 内存回读；**严禁** BitBlt、PrintWindow、OS 级截屏工具与抢夺前台焦点。**历史**：旧条文指定的控制面 `screenshot` 方法与 `--headless` 隐藏窗口随 viewer 一起删除——现在该方法返回 `-32601 method not found`（方法面只剩 `ping` + `actions.*`，见 docs/operations.md §4.9 第 2 条）。背景：TIA-151 截屏曾闯入用户工作桌面。 |
| **#3** | **UI 缩放与渲染尺寸链解耦** | **历史**：`ui_scale_multiplier` 原指 ImGui 的 `ScaleAllSizes` 外观系数，该实现已随 viewer 删除。现行等价红线：Flutter 侧「逻辑像素 × `devicePixelRatio`」只用于算出交给引擎的**物理像素尺寸**（`ui_flutter/lib/src/widgets/viewport_canvas.dart`），并经已注册动作 `render.set_view_scale` 提交；**严禁**把任何 UI 外观缩放系数混进引擎几何/拾取回读的像素计算。 |
| **#4** | **GPU Pick 单次运行稳定性** | 渲染输出写出的 `point_id`（1-based）仅保证**在当前单次进程生命周期内稳定**，严禁将其作为持久化 ID 写入文件、工程快照或跨进程引用。 |
| **#5** | **格式版本强校验** | 强制采用显式小端 IEEE-754 GS3D v2 格式；LOD v1 已经全面废弃，读取端遇 v1 必须显式报错拒绝；Tile 读取端必须按数据头声明的 `point_stride` 逐块强校验，严禁静默容忍 stride 不匹配或空洞数据。 |
| **#6** | **废弃配置严禁死灰复燃** | `max_visible_tiles` 与 `auto_save_sidecar` 已被永久废弃；禁止在配置、代码中重新引入无消费者消费的配置参数。 |
| **#7** | **代码为唯一真实信源** | 当文档与代码出现冲突时，以当前可运行、可测试的代码为唯一事实标准；确认代码行为后必须同步修正文档，禁止保留虚假或过时的设计记录。 |
| **#8** | **立即模式 UI 心智模型（历史）** | **历史**：该条针对已删除的 ImGui 前端。现行等价约束：Flutter 侧 UI 每帧从状态重建，业务状态由 `GeoScatter3dService` 持有；耗时计算不得放在 `build()`。 |
| **#9** | **ImGui ID 栈与配对严谨性（历史）** | **历史**：ImGui 前端已删除；保留本条仅作事故背景，不再适用于当前 Flutter 界面。 |
| **#10** | **数据层依赖单向性** | `data` 模块是基础文件格式与内存数据抽象层，**绝对禁止**反向 `#include "preprocess/..."`；公共统计结构必须统一下沉到 `data` 或 `core`。 |
| **#11** | **图形句柄不穿透到业务与 UI** | `AppState.hpp` 及呈现层头文件**禁止直接包含 `<vulkan/vulkan.h>`**；纹理一律以不透明句柄 `native/include/core/TextureHandle.hpp` 传递。**历史**：旧条文里的 `ImTextureID` 属已删除的 ImGui 前端。 |
| **#12** | **工程护栏与行数预算** | `scripts/check_engineering_guardrails.py` 的行数预算是硬性上限，只允许下降。当前生效项：`LINE_BUDGETS = {native/src/app/AppConfig.cpp: 763}`、`AGGREGATE_LINE_BUDGETS = {native/include/app/AppState.hpp: 660}`、`FFI_METHOD_BRANCH_BASELINE = {native/src/ffi/geoscatter3d_ffi.cpp: 12}`。**历史**：`ViewerApp.cpp: 912` / `ViewerApp::run(): 716` / `UiRoot.cpp: 1207` / `ViewerAppGpuPick.hpp: 530` / `ViewerAppTileStreaming.cpp: 1030` 已随 viewer 死代码删除，预算项同步移除（护栏脚本自己会因预算目标缺失而报错，这就是它承重的证明）。 |

---

## 三、架构解耦关键任务规范（Decoupling Architecture Specifications）

针对当前系统内部的 5 大耦合点，制定以下解耦演进契约：

```mermaid
flowchart TD
    subgraph CurrentCoupling["当前高耦合现状"]
        %% 下图为 2026-08 的依赖快照（仅历史）：ViewerApp/UI 面板/休眠代码
        %% 已随前端迁移到 Flutter 删除；StatisticsPass 反向包含已改为 native/include/data/DataSchema.hpp
        VULKAN["<vulkan/vulkan.h>"] --> APPSTATE["AppState 聚合根 (实测 640 行)"]
        APPSTATE <--> UI["UI 面板 (37处依赖)"]
        DORMANT["方案 B/C 休眠代码 (5500+ lines)"] --> UI
        APPSTATE <--> VIEWER["ViewerApp::run() (已删除)"]
        PRE["preprocess/StatisticsPass.hpp (已无此反向包含)"] --> DATA["data/DataSchema.hpp"]
    end

    subgraph TargetDecoupled["解耦目标架构"]
        HANDLE["TextureHandle (uint64_t；ImTextureID 属已删 ImGui)"] -.-> UISTATE["UI 展现状态 (UiContext)"]
        DSMODEL["只读数据集模型 (DatasetModel)"] --> APPSTATE2["收敛后的 AppState"]
        RENDERSTATE["视口渲染参数 (RenderViewState)"] --> APPSTATE2
        PIPELINE["Frame Pipeline 流水线 (Input->Streaming->Render->UI)"] --> RUN["精简后的 run() (<80 lines)"]
        CORE_DATA["data/DataSchema.hpp (实际落点；core/ 方案未创建)"] --> DATA2["纯净 data 层"]
        CORE_DATA --> PRE2["preprocess 转换层"]
    end
```

### 1. `AppState` 上帝对象拆解契约
- **现状**：混杂业务数据、渲染配置、瓦片流式进度、控件动效计时器与 Vulkan 句柄。
- **解耦动作**：
  1. 将 3 个 `VkDescriptorSet` 替换为不透明别名 `using TextureHandle = std::uint64_t;`，从 `native/include/app/AppState.hpp` 中移除 `#include <vulkan/vulkan.h>`；
  2. 提取 `DatasetSummary`（点数、边界、字段通道）；
  3. 将抽屉、卡片动效等瞬态 UI 变量从 `AppState` 下放至对应 UI 局部上下文，避免任何 UI 样式调整导致全工程重新编译。

### 2. 休眠代码（方案 B & C）归档隔离 —— **前提已消失（2026-10-26）**
- 本节要求断开的 `UiRoot`、要移出 `gs3d_app` 的两套备选布局绘制代码，均已随 GLFW/ImGui viewer 一起从仓库删除（`gs3d_app` 目标本身也早已不在任何 CMake 里）。
- **仍然有效的事实**：`config/viewer.toml [window] layout` 键仍被 `AppConfig` 解析（注册表分发保留），但只有 `workbench` 有视觉效果——见 docs/config-reference.md:50 与 docs/operations.md §1.1。
- 保留本节作为裁决记录，不再当作待办。

### 3. 主循环流水线化（Frame Pipeline）—— **前提已消失（2026-10-26）**
- 本节针对的 `ViewerApp::run()`（曾 689 行 / 7 项异构职责）连同 `native/src/app/ViewerApp*.cpp` 已整体删除；帧编排现在只有一份，在 `native/src/ffi/EngineHost.cpp` 的渲染线程循环，Stage 3/4 的语义由 `HeadlessRenderKernel` 与 `native/src/ffi/EngineActions.cpp` 的已注册动作承担。
- 原文的六段式划分作为设计意图保留，**不再**是待执行项：
- **解耦动作**：
  1. 定义 `IFrameStage` 或显式流水线分步：
     - `Stage 1: ProcessInputAndControlPlane()`
     - `Stage 2: UpdateCamerasAndSync()`
     - `Stage 3: DispatchTileStreaming()`
     - `Stage 4: RenderOffscreenViewports()`
     - `Stage 5: RenderImGuiAndCollectActions()`
     - `Stage 6: PresentFrame()`
  2. `ViewerApp::run()` 只保留主循环控制流与错误守卫，单函数控制在 80 行以内。
     （历史：该函数已随 viewer 删除，此目标不再可执行。）

### 4. 数据层反向包含清理
- **已完成（路径与本文原写法不同）**：字段统计指标现在住在
  `native/include/data/DataSchema.hpp` + `native/src/data/DataSchema.cpp`（**不是**本文早期
  设想的 `native/include/core/DataSchema.hpp`，该文件从未创建）。
- **实测现状（2026-10-26）**：`native/src/data/*.cpp` 已无任何 `#include "preprocess/..."`；
  `scripts/check_include_deps.py` 的 `EXEMPT_EDGES` 只剩 `render->camera` 一条，
  输出 result = OK。

---

## 四、Technical Overlays 技术叠加层执行标准

在开发特定模块时，激活对应的技术叠加层规程：

### 1. Vulkan Compute & Render Sync Overlay
- 保持严格的生命周期顺序：`VulkanContext` 晚于所有缓冲区与描述符释放。
  **历史**：后半句「`ImGuiLayer` 在 `ViewportManager` 销毁后再关闭」针对的 ImGui 层
  已随前端迁移删除（无 `ImGuiLayer.*` 文件）；现行销毁次序见
  `native/src/ffi/EngineHost.cpp` 渲染线程收尾与 `HeadlessRenderKernel` 析构。
- 严禁隐式同步；对设备级等待（`vkDeviceWaitIdle`）保持零容忍，多视口 resize 必须采用防抖合并；
- 修改着色器或 push constant 布局时，必须同步核验 `PointPipeline` 的字节对齐（16 字节对齐）。

### 2. Native C++ GUI & HUD Overlay（历史对象，约束仍有效）
- **历史**：ImGui/HUD 绘制对象已随前端迁移删除；现行界面由 Flutter 的
  `AppTokens` 与 `ui_flutter/lib/src/widgets/` 承担，原生 `native/include/ui/`
  只保留无 GUI 依赖的元数据/注册表。
- 仍然有效的约束：UI 产生的作用力只能通过纯数据命令向下传递，严禁 UI 内部
  直接向 Vulkan、文件系统或工作线程发起副作用请求。

### 3. Agentic Control Harness Overlay
- 控制面使用统一 JSON-RPC 2.0 协议，**只绑 127.0.0.1**、默认关闭；端口由
  `GS3D_CONTROL_PORT` 或 `gs3d_engine_control_start()` 指定（不再有默认 9871）；
- 测试用例必须具备自动释放端口、自动关闭连接并验证进程退出的能力；
- 截图自动化必须调用 `frame.capture_png` 或 `RepaintBoundary` 回读并校验
  返回图像尺寸与非黑屏特征；**禁止** OS 截屏（红线 #2）。

### 4. Viewport & Camera Interaction Overlay
- 默认轨道旋转枢轴（Orbit Pivot）以数据点云几何中心（Data bounds center）为基准；点选有效点后自动切换为该选定点，平移时不改变选定枢轴的世界绝对位置；
- 框选反投影计算必须经过视口坐标正投影检验，确保缩放与平移后对焦准确。

---

## 五、验收与交付标准（Acceptance Gates）

每次迭代交付前，必须通过以下 4 项门禁验证：
1. **静态检查门禁**：
   - 包含依赖检查：`python scripts/check_include_deps.py`（无新增非法包含）。
   - 工程护栏检查：`python scripts/check_engineering_guardrails.py`（行数预算零超标）。
2. **单元测试门禁**：
   - `ctest --test-dir tmp/build-win -C Release --output-on-failure`（当前 34 个
     测试集 100% 通过；2026-12-04 实测。2026-10-28 的记录为 35，删除
     ComponentRegistry 用例后为 34）。
3. **进程安全门禁**：
   - 执行 `Get-Process -Name ui_flutter`，确认无后台残余进程；
   - 删除 Runner 目录下 `tmp/gs3d-control.json`（关窗不会自动删）。
4. **交付说明格式**：
   - 遵循三行以内极简交付格式：改了什么、为什么、关键风险点。
