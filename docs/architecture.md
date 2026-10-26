# GeoScatter3D 架构与现状

> 状态: 现行 | 核对基准: 2026-09-11, flutter 单进程 FFI 主路径（双进程已删除）
> 单进程契约见 [fullstack-engine-parity.md](compose/spec/fullstack-engine-parity.md) 与 [ffi-single-process.md](compose/spec/ffi-single-process.md)
> Vulkan 核心的跨平台边界、生命周期和平台接入规则见 [vulkan-core.md](spec/vulkan-core.md)。

## 架构总览

```mermaid
flowchart LR
    subgraph Input["输入层"]
        TOML["viewer.toml / CLI"] --> APP["AppConfig"]
        CSV["csv/dat"] --> PRE["GeoScatter3DPreprocess"]
        PRE --> BND[".gs3d.bundle"]
        BND --> DS[("source.gs3d +
        lod.gs3dlod +
        tiles.gs3dtiles(+.index)")]
        GS3D["gs3d 模式"] --> DS
    end

    subgraph App["应用层"]
        APP --> SESSION["ViewerDatasetSession"]
        SESSION --> DS
        SESSION --> GPUCLOUD["PointCloudGpu /
        PointCloudLodGpu /
        PointCloudTileGpu"]
        APP --> STATE["AppState"]
        UI["ui: 注册表/元数据 (UiRoot 已删) /
        WelcomeWindow /
        WorkbenchUi/FloatingDockUi/AnalysisRailUi"] --> ACTIONS["UiActions 命令队列"]
        ACTIONS --> APP
        STATE --> UI
    end

    subgraph Render["渲染层"]
        GPUCLOUD --> PIPE["PointPipeline"]
        PIPE --> OFF["OffscreenFramebuffer[N]"]
        OFF --> IMG["Flutter Image.memory"]
        CAM["Camera/CameraController/CameraHub"] --> OFF
    end

    UI --> IMG
    APP --> CAM
```

架构分层（从底至顶单向依赖）：
1. **基础层 (Foundation)**：`core`（通用领域数据契约）、`platform`（GLFW 窗口与硬件探测）、`util`（线程池、计时器与统一日志）。
2. **引擎层 (Engine Backend)**：`render`（Vulkan 资源所有权、管线与渲染器）、`camera`（视口相机数学与同步）、`data`（GS3D v2/LOD/瓦片格式与流式读取）、`preprocess`（离线切片与统计预处理）。
3. **表现层 (Presentation UI)**：`ui`（统一前端基础设施，含 `panels/` 面板组件、`styling/` 主题与布局、`canvas/` 3D 视口画布）。UI 纯只读投影或产出 `UiActions` 纯数据命令，严禁直接持有 Vulkan 句柄。
4. **应用编排与控制 (App Shell & Control)**：`app`（顶层主循环与分域子系统，含 `systems/` 运行时系统、`session/` 数据会话、`config/` 配置与偏好、`state/` 状态适配）、`control`（JSON-RPC 自动化控制面）。

## 数据流

```text
viewer.toml / CLI
        |
        v
AppConfigLoader
        |
        +-- input=csv|dat --> Statistics/CsvChunkReader --> Gs3dWriter
        |                                          \----> Gs3dTileWriter
        |
        +-- input=bundle --> PreprocessedBundle (manifest.toml 解析)
        |
        v
Gs3dDataset metadata/full points + optional LOD/tile sidecars
        |
        v
PointCloudGpu / PointCloudLodGpu / PointCloudTileGpu
        |
        v
PointPipeline --> OffscreenFramebuffer[N] --> Flutter Image.memory
```

## 主要模块

| Module | 层次定位 | 主要接口与职责 |
|---|---|---|
| `core` | 基础契约层 | `DatasetDescriptor`, `PointData`, `TileData`, `SceneState`, `TextureHandle`：核心领域 POD 数据定义与不透明句柄 |
| `platform` | 基础环境层 | `Window`, `CpuInfo`：GLFW 初始化、事件派发与 CPU 特征探测 |
| `util` | 基础支撑层 | `ThreadPool`, `Log`, `Stopwatch`：多线程工作池、分级日志与计时（`PercentileStats` 已随旧基准工具删除） |
| `render` | 引擎图形层 | `VulkanContext`, `VulkanLogicalDevice`, `VulkanRenderPass`, `VulkanFramebuffer`, `PointPipeline`, `PointCloudGpu`, `ViewportManager`, `PresentSurface`：Vulkan 显存资源管理、Shader 管线与离屏多视口绘制。旧 `VulkanRenderer` / `VulkanSwapchain` 的 GLFW 窗口呈现路径已删除（边界见 docs/spec/vulkan-core.md） |
| `camera` | 引擎相机层 | `Camera`, `CameraController`, `CameraHub`, `BoxSelect`：3D 视口相机变换矩阵、局部事件映射、框选与多视口同步组 |
| `data` | 引擎数据层 | `Gs3dDataset`, `Gs3dLodDataset`, `Gs3dTileDataset`, `CsvReader`：GS3D v2 格式强校验、点数据流式解算与内存映射 |
| `preprocess` | 引擎工具层 | `Gs3dWriter`, `Gs3dLodWriter`, `Gs3dTileWriter`, `PointStats`：离线高并发 CSV 切片、统计直方图与瓦片树生成 |
| `ui` | 前端逻辑层 | `PanelRegistry`, `LayoutRegistry`, `WorkspaceManager`, `ThemeRegistry`, `ViewportCanvas`：**无 GUI 依赖**的 UI 元数据/布局/主题组件（界面绘制由 Flutter 承担；`UiFonts` 等 ImGui 基础设施已删除） |
| `ffi` | 跨语言边界 | `HeadlessRenderKernel`, `EngineHost`, `FrameChannel`, `Gs3dEngineApi`：单进程离屏引擎 C-ABI（`gs3d_engine_*` + A 组本地元数据 API）。`EngineHost` 持有唯一渲染线程，`FrameChannel` 负责已发布帧的非阻塞读取 |
| `app` | 应用外壳层 | `AppState`, `UiActions`, `AppConfig`：配置加载、领域状态投影与留存子系统（`systems/`, `session/`, `config/`, `state/`）。旧 GLFW viewer 外壳（`ViewerApp*` 与 `native/src/main.cpp`）已随前端全量迁移到 Flutter 而删除 |
| `control` | 应用控制面 | `ControlPlane`, `ComponentRegistry`：TCP + JSON-RPC 2.0 控制面、自动化驱动与组件树反射（双进程/legacy 路径） |

## 代码物理分层与目录拓扑

工程通过严格的领域分包（Domain-Driven Subdirectories）避免单目录文件平铺失衡，形成自底向上的四层单向依赖关系：

```text
native/                                       # 原生内核整体（根 CMakeLists 只 add_subdirectory(native)）
├── CMakeLists.txt                            # GS3D_*_DIR 单点声明 + 依赖/着色器/src/tests/打包
├── include/  +  src/                         # 头文件与实现按模块同名配对
├── [基础层 Foundation]
│   ├── core/         # 基础数据契约 (PointData, TileData, DatasetDescriptor, SceneState, TextureHandle)
│   ├── platform/     # 支撑 (CpuInfo, MemoryMappedFile；旧 Window/NativeFileDialog 已删)
│   └── util/         # 通用工具箱 (ThreadPool, Log, Stopwatch；PercentileStats 已删)
│
├── [引擎层 Engine]
│   ├── render/       # Vulkan 渲染后端、管线与着色器 (VulkanContext, PointPipeline, ViewportManager...)
│   ├── camera/       # 视口相机变换、输入响应与多视口同步 (Camera, CameraController, CameraHub...)
│   ├── data/         # GS3D v2 数据格式校验、点云加载与瓦片索引 (DataSchema 也在此层)
│   └── preprocess/   # 离线数据切片预处理流水线 (Gs3dWriter, Gs3dLodWriter, Gs3dTileWriter...)
│
├── [单一命令层与传输]
│   ├── command/      # ActionRegistry：动作语义唯一注册表（declare/bind 分离）
│   ├── control/      # TCP + JSON-RPC 控制面 (ControlPlane, ComponentRegistry, Panel/Menu/Toolbar 组件)
│   └── mcp/          # MCP facade 纯逻辑；stdio/TCP 传输在 tools/gs3d_mcp.cpp
│
├── [前端表现层 UI（无 GUI 依赖的注册表）]
│   └── ui/           # 实测子目录：color/、layouts/，根目录放 PanelRegistry /
│                     # ThemeRegistry / ViewportCanvas / WorkspaceManager 头
│                     # （旧 panels/、styling/、canvas/ 与 UiFonts 已随 ImGui 前端删除）
│
└── [应用编排与跨语言边界 App Shell & FFI]
    ├── app/          # 配置解析与领域状态支撑（不再有主循环）
    │   ├── config/   # AppConfig*、AppConfigValidation、UserPreferences、RecentProjects、ResourcePath
    │   ├── session/  # BenchmarkSession、PreprocessedBundle、TileLoadCommit、TilePointCache
    │   ├── state/    # ViewportInteractionState、ViewportPresentationState、ViewerWorkbenchLayout
    │   ├── systems/  # MeasurementManager、ViewerFrameClock、ViewportCameraSystem、ViewportResizeScheduler
    │   └── (根目录)  # AppConfig.cpp（旧 ViewerApp.cpp / WelcomeWindow.cpp 已删除）
    └── ffi/          # Flutter 可调用 C-ABI：EngineHost、EngineActions、HeadlessRenderKernel、
                      #           Gs3dEngineApi、FrameChannel、AndroidSurfaceJni

├── tools/          # gs3d_mcp.cpp（MCP stdio + CLI 传输）、gs3d_groundtruth(.cpp/.md)、
│                   #   gs3d_bench_bundle.cpp、control_plane_demo.py 等
├── tests/          # Catch2 C++ 单测（ctest 35 项；含 EngineeringGuardrails 护栏用例）
├── cmake/          # Dependencies / Shaders / Packaging
└── assets/         # GLSL 着色器源（point.vert/.frag/push_constants）
```

## 启动流程

### Flutter 单进程主路径（默认）

1. Flutter `GeoScatter3dService.startNativeRenderer()` 探测 `hasEngineApi`。
2. `gs3d_engine_create_simple` 创建离屏 Vulkan 内核（无 GLFW/swapchain），
   `gs3d_engine_load_dataset` 载入 `.gs3d.bundle` 或独立 `.gs3d`。
3. 相机/渲染设置经 `gs3d_engine_*` 投递到引擎渲染线程（`EngineHost` 独占
   `VkDevice`）；视口按 ticker 调用 `gs3d_engine_request_frame` 预约帧，
   再用 `gs3d_engine_read_frame_rgba` 非阻塞取回最近完成帧（`FrameChannel`
   双缓冲，UI isolate 不再阻塞在 Vulkan 提交上），服务层解码为 `ui.Image` 呈现。
   `gs3d_engine_render_rgba` 保留为同步兼容路径（测试/单发调用）。
4. engine 失败或符号缺失时**明确报错**；**无**纯 Dart 软件点云预览（核心仅为 `gs3d_engine_*`）。

### 历史：GUI / 控制面路径（双进程 viewer，已删除）

> 以下仅作历史留存。它描述的 `GeoScatter3D.exe` / `native/src/main.cpp` / `ViewerApp*`
> 已于 2026-10-26 从仓库删除（入口只剩 `ui_flutter.exe` + 进程内 `gs3d_ffi.dll`）；
> Flutter 主路径也不 spawn 任何独立进程。

1. `main()` 读取 TOML 和命令行覆盖项。
2. CSV/DAT 模式先生成 GS3D；启用 tile 时同时生成 tile index/data；bundle
   模式按 manifest 解析已有产物。
3. LOD sidecar 可用时只加载 GS3D header；需要构建 LOD 或全量渲染时才加载点数组。
4. 创建窗口、Vulkan context、swapchain、renderer；界面由 Flutter 进程承载。
5. 预分配最多 4 个独立离屏视口，默认显示配置指定的 1 个视图，并创建点渲染
   管线、相机控制器和 GPU 点云。
6. 进入逐帧循环。

## 逐帧流程

1. 轮询窗口事件并更新帧率。
2. 从真实运行状态生成 `AppState`，控制面动作经 `apply_control_actions` 合并为
   `UiActions`（前端输入来自 Flutter/控制面）。
3. `CameraController` 使用视图画布上的局部输入更新目标相机；相机默认独立，
   只有勾选“联动相机”的视图才由 `CameraHub` 传播变化。
4. 相机稳定后触发 tile 选择；后台 future 完成后按
   `tile.gpu_upload_budget_bytes` 分帧批量上传 GPU。
5. 在 swapchain render pass 前仅渲染激活标签页和实际可见的独立平台窗口。
6. Flutter 通过控制面回读视口 PNG 与交互快照，并发送相对于显示区域的输入坐标。
7. resize 请求稳定 150 ms 后批量处理，一批只执行一次 GPU 空闲同步。

控制面命令在主循环里按固定时序插入：
`control_session.poll()`（帧边界取请求）→
`apply_control_actions()`（控制面动作并入 `UiActions`，主题切换直接
`apply_theme`）→ 相机/渲染设置/拾取命令 → `frame_renderer.render()`。
因此 `toggle` 后本帧 UI 即变化、`screenshot` 必含处理帧效果（帧同步保证）。

## GPU Pick Contract

- 生产 hover 与 box-select anchor 现在走 GPU pick，而不是 CPU
  `NearestPointQuery`。
- 每个渲染点会写出一个 `point_id` 到离屏 pick attachment。这个
  `point_id` 只保证**单次运行内稳定**，用于本次进程中的 hover/框选反查；
  它不是跨运行、跨文件的持久 ID，不能拿去做选中结果存盘或长期引用。
- pick 规则是**纯 front-most**：围绕光标回读 `5 x 5` 邻域，只看命中的像素，
  在这些像素里选择深度最小的那个点。
- 这个规则不会先按屏幕距离挑像素，所以当前后点在邻域内并排出现时，会优先选中
  更靠前的已渲染点，而不是更靠后的“屏幕更近像素”。
- `NearestPointQuery` 仍保留，语义依旧是“屏幕空间 2D 最近且带阈值”；它现在主要
  用于历史测试/对照，不再代表生产 hover 契约。

## 已完成的性能优化

- 3302 万点样例在 LOD sidecar 模式下，GS3D 读取由约 `0.57 s` 降至
  `0.00003 s`，并避免约 `504 MiB` 完整点数组常驻。
- tile CPU 缓存受 `tile.cpu_cache_max_bytes` 限制，使用 LRU 淘汰并显示真实命中率。
- tile future 直接持有本次上传数据，缓存淘汰不会破坏正在进行的 GPU 上传。
- tile GPU buffer 先批量准备，再在一个命令缓冲中复制；上传按帧预算切片，避免每个
  tile 单独 `vkQueueWaitIdle` 和一次性百毫秒级主线程停顿。
- 交互期间暂停高分辨率 tile 上传并使用最低 LOD；相机稳定后再恢复 tile 选择和
  渐进上传。
- 视口 resize 从“每次尺寸变化执行一次 `vkDeviceWaitIdle`”改为防抖后批量重建。
- 隐藏视图和未激活标签页不再执行离屏点云渲染。
- 各视图保留自己的 tile 选择集合；移动一个独立窗口不会清空其他视图的高分辨率
  结果。
- 多视图状态一次分配后原地更新，移除了逐帧 clear/push 和颜色选项临时数组。
- LOD 只在相机真正移动或缩放时进入交互态，消除了静止状态的层级抖动。

在 3302 万点样例和同一台测试机器上，旧版默认 4 视图高 LOD 空闲时 GPU 持续
100%；默认单视图后约为 35%-38%。高分辨率 tile 已驻留时，连续拖动由 100%
降至约 40%-51%。一次约 234 MiB、110 ms 的集中上传被拆为受 8 MiB 预算约束的
多帧切片，除首片外多数约 3-5 ms。以上数字用于说明本机前后差异，不是跨设备指标。

## 资源所有权

- `VulkanContext` 比所有 Vulkan 子资源活得更久。
- ~~`VulkanRenderer` 拥有 swapchain framebuffer、同步对象和命令缓冲~~ **该路径已删除**
  （旧 GLFW 窗口呈现层，2026-10-26）；呈现面现在只剩 `PresentSurface`（可选交换链）
  与离屏 framebuffer 两条。
- `ViewportManager` 拥有每个视口的 `Camera + OffscreenFramebuffer`。
- `OffscreenFramebuffer` 拥有颜色图、深度图、render pass 和 framebuffer。
- `PointCloud*Gpu` 拥有点数据对应的 Vulkan buffer。
- Flutter 退出时停止原生进程；原生内部按 Vulkan 资源所有权释放对象。

## 当前功能状态

以下清单对应 TIA-81 审查时的"尚未完成"节, 已按当前代码逐项核验
(2026-08-14):

> 以下为当时的事实记录，**条目文字与原文件名保留原样**。其中
> `native/src/app/ViewerApp*.cpp`、`native/include/app/ScreenshotService.hpp`、
> `native/include/app/ViewerAttributeMapping.hpp` 与 `native/src/ui/*` 的 ImGui 面板文件已被
> 删除；它们的**能力仍在，只是换了载体**：截图 `frame.capture_png`、
> 属性/色带/高度映射 `render.set_*`、区域统计 `measure.region_stats`、
> 打开数据 `dataset.load` —— 语义仍只有一份，在 `native/src/ffi/EngineActions.cpp`。

**已实现并接线（2026-08-14 当时；下列 `native/src/ui/*` 面板与 `native/src/app/ViewerApp*.cpp`、
`ScreenshotService.hpp`、`ViewerAttributeMapping.hpp` 等文件现已全部删除，功能由
Flutter 前台 + `native/src/ffi/EngineActions.cpp` 的已注册动作承担）:**

- 截图: `native/include/app/ScreenshotService.hpp` + `native/src/app/ViewerAppScreenshot.cpp`,
  菜单/按钮触发, 原生另存为对话框, 后台编码 PNG。
- 属性映射与着色: `native/include/app/ViewerAttributeMapping.hpp`, value/z
  双通道独立选择 (高度/着色来源), 切换零成本 (只改 push constant)。
- 框选: `native/include/camera/BoxSelect.hpp` + `native/src/camera/BoxSelect.cpp`,
  anchor 走 GPU pick, 松开后 `fit_screen_rect` 反投影聚焦。
- 测量: `native/include/app/MeasurementManager.hpp`（仍在）+ `native/src/ui/MeasurementPanel.cpp`（历史，已删）,
  距离/区域统计 (Shift+拖拽), 结果持久化到 `bundle_dir/analysis.toml`。
- 色带: `native/src/ui/AnalysisRailUi.cpp` 色带选择 UI (9 个色带, 索引 0-8, 含
  Rainbow256 离散 Jet LUT), `native/include/render/PointPipeline.hpp` 的 colormap_index。
- 值域裁切: `native/src/ui/RenderSettingsPanel.cpp`（历史，已删）(value_clip 开关与范围，现走
  已注册动作 `render.set_value_clip`)。
- 打开数据: 文件菜单/快捷键触发原生文件对话框, 以重启方式打开新
  数据文件或 GS3D Bundle 项目 (`native/src/app/ViewerAppGuiCommands.cpp`，历史：已删；现走动作
  `dataset.load`)。
- hover 信息与最近点查询: GPU pick 生产路径 + 悬停十字线/数值读出
  (见上"GPU Pick Contract")。
- 导航图、导航球、自适应坐标轴刻度、高度缩放、点形状、多视图与
  可折叠侧边栏（TIA-111 方向 B）。
- **前端现状**：C++ 侧只保留原生渲染与控制面；`ui` 层仅保留控制面/应用
  依赖的纯逻辑组件（面板/布局/主题注册表、工作区、视口几何）。前端界面全部由
  经 `gs3d_ffi.dll` 的 C-ABI 调用单进程 `gs3d_engine_*`；视口仅呈现 engine RGBA 帧。
  引擎不可用时显式报错，不做 Dart 软件投影回退。
  契约见 `native/include/ffi/geoscatter3d_ffi.h` 与
  `docs/compose/spec/ffi-single-process.md`。
- **主题现状**：Flutter 前端由单一令牌源
  `ui_flutter/lib/src/theme/app_tokens.dart` 调度：`AppTokens extends
  ThemeExtension<AppTokens>`（`AppTokens.dark` 为仓库默认），内部分组
  `AppColorTokens` / `AppSpacingTokens` 等，读取走 `context.tokens`
  （`AppTokensContext` 扩展，未安装时回退 `AppTokens.dark`）；`ThemeData` 在
  `ui_flutter/lib/main.dart` 里以 `extensions: const [_tokens]` 装配。
  不存在 `gs3d_tokens.dart` / `gs3d_theme.dart`（旧文档写过，已按实际文件订正）。
  C++ 侧遗留的
  5 套 `native/include/ui/Theme.hpp` 主题随 ImGui 移除已不再驱动界面。
  详见 `docs/flutter-integration-audit.md`「前端设计体系」。

**仍未实现/有明确边界:**

- 保存/另存为、添加数据、移除数据、首选项面板等"项目编辑"动作
  无对应实现; 打开新数据以重启进程完成, 无数据集热切换。
- 相机联动仍只有单个"联动相机"布尔组 (`RenderViewState.camera_linked`,
  `native/include/app/AppState.hpp:286`), 尚不能创建和命名多个同步组。
- 无空间裁剪与光照/着色模型: 管线 push constant 存在 `spatial_clip_enable`
  flag (PointPipeline.hpp:56) 但无 UI/应用层接线 (渲染端恒为 0);
  仅值域裁切与色带映射可用。
- 旧 docking 布局 ini 已移除；Flutter 布局持久化需单独验收。

## 重大风险

1. ~~`ViewerApp.cpp` 当前有 910 行，`ViewerApp::run()` 独占 688 行~~ —— **已随代码删除而消失**
   （2026-10-26，前端全量迁移到 Flutter 后 viewer 外壳不再存在）。护栏里
   `ViewerApp.cpp` / `ViewerApp::run()` / `ViewerAppTileStreaming.cpp` 三个行数预算
   同步移除，随之失去调用方的 `function_line_count()` 也删掉（不留新的死代码）。
   现存可观测护栏：`LINE_BUDGETS` 只管 `native/src/app/AppConfig.cpp`（上限 763），
   `AGGREGATE_LINE_BUDGETS` 现在只剩 `native/include/app/AppState.hpp`（660）——
   `ViewerAppGpuPick.hpp` 也已随第二波死代码删除；PR CI 与 `merge-base(base, HEAD)`
   的预算比较只允许下降，本地快速检查仍与 `HEAD^` 比较。
2. 新写入的 GS3D v2 使用固定小端、显式 IEEE-754 字段编码，且允许 `header_size`
   大于已知最小头部以保持前向读取兼容。读取端仍保留 GS3D v1 的原生布局兼容路径；
   已有 v1 数据应重建为 v2。LOD（`.gs3dlod`）与 tile（`.gs3dtiles` 索引/数据）
   sidecar 已同样统一为显式小端编码：LOD v1 已正式废弃并被读取端显式拒绝（提示
   重新生成 v2）；tile 读取端按 data header 声明的 `point_stride` 逐记录强校验，
   并校验记录数据区间位于 payload 内且连续铺满，版本与 stride 不一致、混合 stride、
   空洞等损坏/手工拼装文件会被显式拒绝，不再可能按错误 stride 解码静默置零。
   （格式规范见 [docs/spec/gs3d-format.md](spec/gs3d-format.md)。）
3. swapchain 重建假设颜色格式和 image count 不变。显示模式或 surface 能力变化时，
   Vulkan pipeline/render pass 以及 image-count 配置可能失配。
4. resize 已防抖并批量同步，但批次仍使用 `vkDeviceWaitIdle`。进一步优化应改为按
   frame fence 延迟回收旧 framebuffer，彻底消除设备级停顿。
5. 自动化测试覆盖 GS3D 格式、元数据加载、resize 调度、LRU/帧上传预算、视图局部
   相机输入与 LOD 策略；FreshClonePreprocess 还会把跟踪的 CSV 生成 bundle，并由生产
   GS3D/tile reader 回读 25 个 golden 点。CTest 中的 C++ 测试使用 Catch2 并可按具体
   用例过滤，Linux/Windows 构建工作流执行这些无窗口测试，并检查日志、仓库卫生和架构
   风险数字。仍缺少 tile 选择和 Vulkan 生命周期集成测试。
6. `ThreadPool::shutdown()` 会取消尚未开始的工作，并令对应 future 抛出显式
   `TaskCancelled`。pool 必须比它返回的每个 future 活得更久；调用者要么在 shutdown
   前消费 future，要么显式处理该异常。当前生产用法在同一函数内提交并消费 future，且
   没有手动 shutdown 调用；Viewer 的 tile future 来自 `std::async`，清缓存路径已捕获
   它的异常。未来若引入跨所有者的 pool future，必须同时添加生命周期测试和取消处理。
7. 运行时诊断统一经 `util::log` 输出；命令行数据导出工具与手动 benchmark 保留直接
   stdout 作为机器可读接口。日志级别由 `GS3D_LOG_LEVEL` 控制，benchmark 通道可由
   `GS3D_LOG_BENCHMARK=0` 关闭。
8. 当前 HEAD 的可追踪 blob 约为 28 MiB，其中两个 CJK 字体约占 25 MiB；历史中仍
   保留已删除的调试资源和多个字体字重。要真正缩小克隆历史，需要以 `git filter-repo`
   重写历史并协调一次强制推送；在完成团队协调前，不应静默执行该操作。

## 后续拆分方向

1. **Flutter 前端收敛**：单进程 `gs3d_engine_*` 已是唯一默认渲染路径；旧
   `ViewerApp::run()` 逐帧编排器已随 viewer 外壳一起删除。`AppState`/`UiActions`
   契约保留给控制面反射与历史自动化路径（拆不拆的复核结论见 §7）。
2. ~~逐帧编排器：把 `ViewerApp::run()` 收敛为薄协调层~~ —— **前提已不存在**（该
   函数已删除）；帧编排现在只存在于 `native/src/ffi/EngineHost.cpp` 的渲染线程循环。
3. ~~稳定的文件格式层~~ **已完成** (TIA-93)：GS3D v2 / LOD / tile 已统一为
   显式小端字段编码，LOD v1 已废弃，tile 读取端按 stride 强校验；
   格式规范见 [docs/spec/gs3d-format.md](spec/gs3d-format.md)。
4. **Swapchain 变更接口**：明确通知依赖 render pass 的管线重建，而不是
   依赖当前隐含的初始化顺序。
5. **单进程纹理呈现优化**：当前 RGBA 回读已可用；后续可评估
   `TextureRegistry`/零拷贝纹理，降低大分辨率拷贝成本（见
   [ffi-single-process.md](compose/spec/ffi-single-process.md) S3)。
6. **目标架构与 MCP 接入**：单一 `ActionRegistry` 语义层 + FFI/TCP/MCP/CLI
   四条传输的分片计划与验收见
   [architecture-target.md](architecture-target.md)。
