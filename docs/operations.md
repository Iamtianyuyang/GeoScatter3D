# GeoScatter3D 操作手册（能力清单 / 构建运行 / 程序化驱动 / 进程善后 / 红线）

> 迁移说明（2026-09-08）：本文含历史 C++ 界面操作记录。当前 Flutter 欢迎页、F5 与后端验收以 [接入记录](flutter-integration-audit.md) 为准；旧 docking、多平台窗口和布局 ini 操作已不适用。

> 本手册面向新加入的智能体与人类开发者：不读历史对话，只看本文档 +
> 下方索引即可建立全局认知并正确构建、运行、驱动、截图、退出。
>
> 核对基准: 2026-08-16, main@8162b1a（TIA-111 之后）。**源码是最终事实**：
> 文档与代码冲突时以代码为准，本手册已按代码逐条核验（含真实运行验证）。
>
> 文档地图：
> - 架构与数据流 / 逐帧流程 / 资源所有权 / 重大风险: [docs/architecture.md](architecture.md)
> - 全部配置键 / 用户偏好: [docs/config-reference.md](config-reference.md)
> - 控制面协议细节：以 `native/src/control/` 源码为准（独立 control-plane / component-registry 文档已删除）
> - 二进制格式规范: [docs/spec/gs3d-format.md](spec/gs3d-format.md)
> - 构建 / 测试 / 分发: [README.md](../README.md)

## 1. 能力清单（项目「本来有什么」）

### 1.1 布局模式：代码里 3 套，实际渲染 1 套（以代码为准）

顶层布局枚举 `UiLayoutMode`（`native/include/app/AppState.hpp:25-30`），配置键
`[window] layout`（`config/viewer.toml:39`），解析函数
`ui_layout_from_string()`（`AppState.hpp`）：

| 枚举值 | 配置字符串 | 设计意图（源码注释） | 入口文件 | 当前完成度 |
|---|---|---|---|---|
| `kWorkbench` (0) | `workbench` | 方案 A：菜单栏 + 左右停靠面板 + 状态栏 | **历史入口**：`native/src/ui/UiRoot.cpp`、`native/src/ui/AppChrome.cpp`（随 ImGui 前端删除）。枚举与解析仍在：`native/include/app/AppState.hpp:26` `UiLayoutMode` / `ui_layout_from_string` | **唯一有视觉效果的布局**（界面由 Flutter 呈现） |
| `kFloatingDock` (1) | `floating-dock` | 方案 B：视口全沉浸 + 底部悬浮胶囊 Dock | **历史入口**：`native/src/ui/layouts/floating_dock/FloatingDockLayout.cpp`（已删除）；注册表分发仍在 `native/src/ui/layouts/LayoutRegistry.cpp` | 仅注册表条目，无绘制代码 |
| `kAnalysisRail` (2) | `analysis-rail` / `rail` | 方案 C：暗色图标轨 + 互斥抽屉 | **历史入口**：`native/src/ui/layouts/analysis_rail/AnalysisRailLayout.cpp`（已删除）；同上仍由 `LayoutRegistry.cpp` 分发 | 仅注册表条目，无绘制代码 |

**完成度结论**：现行代码里 `UiLayoutMode` / `ui_layout_from_string` 仍存在于
`native/include/app/AppState.hpp:26/33`，但**三种布局的绘制实现已全部不存在**——
`UiRoot.cpp`、`AppChrome.cpp`、`ImGuiLayer.cpp`、`layouts/floating_dock/`、
`layouts/analysis_rail/` 分别随 ImGui 前端下线与 2026-10-26 的死代码清理
（5986ec2 / d2feb02）删除，界面由 Flutter 呈现且布局只有一套。
**历史实测（TIA-151，当时宿主为已删除的原生 exe，隐藏窗口 + swapchain 回读
2054x1242）**：当时分别以
`layout = "workbench" / "floating-dock" / "analysis-rail"` 启动，排除实时
文本带（工具栏 LOD/点数、状态栏 FPS/相机坐标——同一次运行相隔 6 s 的两张
截图也只在这些位置变化）后**零差异**，证明配置键在 HEAD 上无视觉效果。
（首轮桌面截屏的 1721x957 图与此结论一致，但取图方式不可复现，故以
本段隐藏窗口实测为准。）

- 「运行时可通过菜单 / Dock 设置卡片双向切换」是 `AppState.hpp` 里的**过期注释**；
  那些菜单/卡片随 ImGui 前端一起删除，当前 UI 从来没有布局切换入口（只有 workbench）。
- **历史（TIA-90）**：`[window] ui_layout_ini_path`（`config/viewer.toml:28`）
  原本负责 ImGui docking 布局跨重启保留，逻辑在已删除的 `native/src/ui/UiRoot.cpp`
  keep-current-dock 路径；键仍被解析，但没有任何消费者。
- 若将来要恢复多布局：**不是**把调用补回 `UiRoot::draw`（该文件已不存在，
  历史实现见 `git show 4a6fa80^:native/src/ui/UiRoot.cpp`），而要在 Flutter 呈现层
  （`ui_flutter/lib/src/layouts/main_shell.dart`）重新实现，并同步
  `AppState.hpp` 注释与 `config-reference.md` 的键说明。

### 1.2 主题：5 套（代码默认深色，配置默认浅色覆盖）

`ThemeId` 枚举（`native/include/ui/Theme.hpp:14-23`），token 定义 `native/src/ui/color/Theme.cpp`：

| ThemeId | 配置 id | 菜单名（中文） | 明暗 (`dark`) | 默认性 |
|---|---|---|---|---|
| `kCarbonBlue` (0) | `carbon-blue` | 碳蓝 · 浅色测绘 | 浅 | 配置文件默认（`config/viewer.toml:36`） |
| `kCarbonBlueDark` (1) | `carbon-blue-dark` | 碳蓝 2.0 · 深色测绘 | 深 | **代码默认**（`Theme.cpp:294` `g_active_theme`） |
| `kDeepGraphite` (2) | `deep-graphite` | 石墨 · 深色测绘 | 深 | — |
| `kInstrumentAmber` (3) | `instrument-amber` | 仪器 · 琥珀测绘 | 深 | — |
| `kHighContrastLight` (4) | `high-contrast` | 高对比 · 浅色测绘 | 浅 | — |

**覆盖链（优先级从低到高）**：代码默认 `kCarbonBlueDark`（深色）→
`config/viewer.toml [window] theme = "carbon-blue"`（浅色，仓库默认配置
实际生效值）→ 用户偏好 `preferences.toml [ui] theme`（运行期改动，最高优先）。
因此**「默认主题」要分两层说**：代码默认深色，默认配置生效浅色。

- **切换入口（历史）**：原为 ImGui 菜单 视图→主题（`AppChrome.cpp`
  `draw_theme_menu`，5 套全列），该文件已删除。当前 Dart 侧固定使用
  `AppTokens.dark`（`ui_flutter/lib/main.dart`），**没有运行期主题切换 UI**；
  仍可用的是 A 组控制面组件 `menu.view.theme`（`native/src/control/MenuComponents.cpp:131`）
  与配置文件取值；
  运行期切换写入 `%APPDATA%\geoscatter3d\preferences.toml` / Linux
  `user_config_directory()/preferences.toml`（`native/src/app/config/UserPreferences.cpp:19`：Windows 为 `%APPDATA%\geoscatter3d\`，POSIX 为 `~/.config/geoscatter3d/`，可用 `GS3D_USER_CONFIG_DIR` 覆盖） 的 `[ui]` 段，不回写 `viewer.toml`。
- 控制面 `menu.view.theme` 的 `set_value` 按 `value % 4` 归一
  （`native/src/control/MenuComponents.cpp`），**只能到达主题 0-3，高对比 (4) 不可达**
  —— 已知边界，驱动时注意。

### 1.3 面板清单：8 张（注册表是唯一事实来源）

`native/include/ui/PanelRegistry.hpp`（`kPanelRegistry`，菜单「窗口」/ Ctrl+P 命令面板 /
默认布局构建共用），控制面 `panel.*` 组件与 UI 绘制读取同一份
`AppState::panels`（构造上保证一致，`native/tests/ComponentRegistryTests.cpp` 强制
1:1 覆盖）：

| PanelId | 控制面 id | 名称 | 默认可见 | 现状载体 / 历史实现 |
|---|---|---|---|---|
| `kDataset` | `panel.dataset` | 项目 | 开 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.dataset` 反射）；**历史**：ImGui 绘制文件已删除 |
| `kRenderSettings` | `panel.render_settings` | 属性 | 开 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.render_settings` 反射）；**历史**：ImGui 绘制文件已删除 |
| `kNavigationMap` | `panel.navigation_map` | 导航图 | 开 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.navigation_map` 反射）；**历史**：ImGui 绘制文件已删除 |
| `kMeasurement` | `panel.measurement` | 测量 | 开 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.measurement` 反射）；**历史**：ImGui 绘制文件已删除 |
| `kRegionStats` | `panel.region_stats` | 区域统计 | 开 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.region_stats` 反射）；**历史**：ImGui 绘制文件已删除 |
| `kPerformance` | `panel.performance` | 性能（帧率/流式诊断） | 关 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.performance` 反射）；**历史**：ImGui 绘制文件已删除 |
| `kTileInspector` | `panel.tile_inspector` | 瓦片（调试） | 关 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.tile_inspector` 反射）；**历史**：ImGui 绘制文件已删除 |
| `kLodView` | `panel.lod_view` | 细节层级（调试） | 关 | **现状**：`native/include/ui/PanelRegistry.hpp`（PanelId + 名称/说明）与 `native/src/control/PanelComponents.cpp`（`panel.lod_view` 反射）；**历史**：ImGui 绘制文件已删除 |

默认可见性定义：`AppState.hpp` `PanelVisibilityState`（业务面板开、性能/调试面板关，
TIA-92 决策）。日志面板已下线，不在注册表中。

### 1.4 多视图 / 多工作区窗口

- 视图：`[viewport] count` 启动 1-4 个；运行期 `Ctrl+N` / 视图菜单 / 顶栏
  `+ 视图` / 控制面 `toolbar.add_view` 新增；视图可拖出为原生 OS 窗口
  （`[window] multi_viewports`，Wayland 等平台 ImGui 可能自动禁用）。
- 工作窗口：`窗口 → 新建工作窗口`（`native/src/ui/WorkspaceManager.cpp`，
  `create_workspace_window`）把隐藏视图装入独立
  `WorkspaceWindowState`（`AppState.hpp`，含自己的 viewport 集合与
  dataset/render_settings/navigation_map/measurement 组件状态）；
  「恢复默认工作区」走 `restore_default_workspace`。
- 每个视图独立相机与输入；「联动相机」布尔组（`RenderViewState.camera_linked`）
  同步组传播；隐藏标签页/独立窗口之外不渲染（性能优化之一）。
- 控制面组件 `viewport.main` 只读暴露活动视口状态（fps/点数/尺寸/相机位置等）。

## 2. 模块架构

目录职责（`native/include/` 与 `native/src/` 同构，头文件即契约）：

| 模块 | 职责 | 关键入口 |
|---|---|---|
| `native/src/app/` | 配置解析、AppState 投影、数据集会话、tile 提交、测量与偏好持久化 | `AppConfig.cpp` + `config/*`（TOML 校验/投影）、`session/TileLoadCommit.cpp`、`systems/MeasurementManager.cpp`（旧 `ViewerApp.cpp` 主循环与 `ViewerAppControlPlane.cpp` 已删除） |
| `native/src/render/` | Vulkan 资源所有权与绘制 | `VulkanContext` / `VulkanLogicalDevice` / `VulkanRenderPass` / `VulkanFramebuffer`、`PointCloud{Gpu,LodGpu,TileGpu}`、`PointPipeline`、`OffscreenFramebuffer[N]`、`ViewportManager`、`PresentSurface`（旧 `VulkanSwapchain` / `VulkanRenderer` 已删除） |
| `native/src/ui/` | **无 GUI 依赖的 UI 元数据 / 注册表**（界面绘制已随 ImGui 前端删除，前台由 Flutter 承担） | 实测现存：`WorkspaceManager.cpp`、`color/{Theme,ThemeRegistry}.cpp`、`layouts/{LayoutMetrics,LayoutRegistry}.cpp` 与同名头文件（`native/include/ui/` 另有 `PanelRegistry.hpp`、`ViewportCanvas.hpp`）。**已删除**：`UiRoot.cpp`、`ImGuiLayer.cpp`、`AppChrome.cpp`、`panels/`、`canvas/`、`styling/`、`UiFonts.hpp` |
| `native/src/control/` | 控制面：TCP + JSON-RPC 2.0 服务器线程、组件注册表 | `ControlPlane.cpp`（`poll()` 帧边界分发）、`ComponentRegistry.cpp`、`Panel/Menu/Toolbar/Status/Overlay/Gizmo/CanvasComponents.cpp` |
| `native/src/camera/` | 相机数学与多视口同步 | `ViewerCameraFrameSystem.cpp` 等（app 侧封装） |

**依赖方向**：`platform`(GLFW) → `ui`(ImGui 生命周期与面板绘制) →
`app`(状态/编排) → `render`(Vulkan) 与 `control`(协议)。UI 与控制面组件都只
读写 `AppState`，不直接触碰渲染资源；渲染状态由 `ViewerFrameStateSynchronizer`
每帧镜像进 `AppState`。

**一次帧循环里 UI 与渲染的交接**（**历史**：以下为已删除的
`ViewerApp::run()` ImGui 主循环逐行核验记录，保留是为了说明 `AppState` 的写入次序；
现行帧编排在 `native/src/ffi/EngineHost.cpp` 渲染线程循环，`ViewportFrameRenderer` /
`ViewerFrameStateSynchronizer` 等载体已不存在）：

1. `frame_state_synchronizer.synchronize()`：真实渲染状态（fps/可见点数/瓦片/相机）
   写入 `AppState`；
2. `control_session.poll()`：控制面请求在帧边界取入——必须在 ImGui
   `new_frame` 之前，命令效果才会出现在本帧 UI 与截图里（帧同步保证）；
3. `imgui_layer.new_frame(app_state)`：`UiRoot::draw` 从 `AppState` 读状态、
   绘制 UI、产出 `UiActions` 命令队列；
4. `apply_control_actions()`：控制面动作并入 `UiActions`（主题切换直接
   `apply_theme`）；
5. 相机/渲染设置/快捷键/拾取等命令按 `UiActions` 执行；
6. `frame_renderer.render()`：Vulkan 离屏渲染各视口 → `ImGui::Image` 呈现；
   控制面 `screenshot` 在该帧 post_pass 读回并编码 PNG。

**约束**：UI 只产出命令（`UiActions`），状态单一来源是 `AppState`，主循环消费
——控制面与 UI 因此天然共享同一份真相。

## 3. 构建与运行手册

> **先读这段**：3.1 的“构建成功”与 3.2 的**命令行参数表**描述的是旧原生
> `GeoScatter3D.exe`（入口 `native/src/main.cpp`）。该可执行与入口已于 2026-10-26 删除
> （见 architecture-target.md §2.2），**表里的参数当前无人解析**。
> `config/viewer.toml` 本身仍活（AppConfig 解析主题/布局/渲染默认值供 Flutter 用）。
> 当前入口只有一条：`ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe`，
> 一键构建见 §4.5 与 AGENTS.md §二。

### 3.1 完整命令

```bash
git submodule update --init --recursive
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release   # Windows 需加 -DCMAKE_TOOLCHAIN_FILE=<vcpkg toolchain>
cmake --build build --config Release --parallel
ctest --test-dir build -C Release --output-on-failure
```

Windows 实测结果（2026-08-16，VS2026 + vcpkg，当时仍有原生 exe）：构建成功，
`ctest` 当时 42/42。**现状（2026-10-26 实测）：ctest 35/35**——差出来的都是
GLFW viewer 用例（`GS3D_BUILD_LEGACY_VIEWER_TESTS=OFF`，且 `gs3d_app` 目标已移除

### 2.1 无头呈现吞吐卡点 `GeoScatter3D.RenderThroughput`

`native/tests/RenderThroughputTests.cpp`：不依赖窗口与前台，用 `EngineHost` 起离屏内核、
`load_synthetic(200000)` 造数据，跑 6 帧预热 + 24 帧测量，直接复用引擎自己的读数
（`EngineHost::last_render_ms` 与 `ViewportState` 的 `gpu_wait_ms / copy_read_ms /
copy_keep_ms / readback_bytes`），**没有自研计时框架**。

三条断言：

| 断言 | 阈值 | 定法 |
|---|---|---|
| 回读有效带宽 `read_gbps >= 2.0` | 主判据 | 它是**内存性质**的比值而非绝对毫秒：WC 实测 0.20–0.46 GB/s，cached 实测 15–22 GB/s，取 2.0 两侧都有 4–10 倍余量，共享 GPU/降频不易假红 |
| 中位帧耗时 `median_total_ms <= 60` | 辅判据 | 只抓挂死级灾难，不约束帧率 |
| 结构不变量 `read <= gpu × 8` | 防倒挂 | 「搬字节」不应远超「画」；WC 事故里 read 是 gpu 的 16 倍 |

阈值鉴别力做过**阴性对照**：临时禁用 cached 优先后，`read` 0.057→1.854ms、
`read_gbps` 14.9→0.463、`median_total_ms` 0.219→2.093（慢 10.9×），两条断言确实变红。

**基线数值如何入库**：用例每次运行都打印一行机器可读结果

```text
GS3D_BENCH frames=24 bytes=921600 drawn=43028 median_total_ms=0.219 median_gpu_ms=0.096 median_read_ms=0.057 median_keep_ms=0.029 median_to_ui_ms=0.032 read_gbps=14.927 ui_reads=24 no_frame=0
```

换机器/换驱动后把它抄进 `RenderThroughputTests.cpp` 文件头的「测量基线」注释，
再调整 `kMinReadBandwidthGBPerSec` / `kMaxMedianFrameMs`，并在提交信息里写明
**测量日期与 GPU 型号**。禁止为了让失败变绿而放宽容忍（AGENTS.md §四.2）。

**CI 能不能跑**：`windows-build.yml` 的 runner 没有可用 Vulkan 运行时，
`host.start()` 会失败，用例走 `WARN` + return **主动跳过**——它在 CI 上恒为通过，
但**不构成性能证据**；真正的执行场所是本地或自托管 GPU 机器。

所以本就无法编译），这批测试源已连同 viewer 死代码一起删除。产物不再包含
`build/Release/GeoScatter3D.exe`；引擎侧只有 `gs3d_ffi.dll` / `gs3d_mcp.exe` /
`GeoScatter3DPreprocess.exe` 与测试程序（同名前缀 `GeoScatter3D*Tests.exe`）。

注意：`data/` 整体被 `.gitignore` 忽略，干净克隆下默认 `config/viewer.toml`
的 `bundle_dir` 不存在；先跑 `config/sample-viewer.toml` 或预处理生成数据
（见 3.3）。

### 3.2 命令行参数表

> 下表**整体属于历史**：`native/src/main.cpp` 与原生 exe 已于 2026-10-26 删除，表内参数
> 当前没有任何代码解析（实测 `grep -- "--no-welcome"` 在 native/src/ 为 0 命中）。
> TOML 侧键仍由 `native/src/app/AppConfig.cpp` + `native/src/app/config/*` 解析。

| 参数 | 含义（**历史 CLI**：解析者 `native/src/main.cpp` 已删除，现在没有任何代码解析这些开关；TOML 侧同名配置键仍由 `native/src/app/AppConfig.cpp` + `native/src/app/config/*` 解析） |
|---|---|
| `--config <path>` / `-c` | 指定 TOML 配置（默认 `config/viewer.toml`） |
| `--bundle <dir>` | 打开目录式 `.gs3d.bundle` 项目（覆盖 input mode） |
| `--input <file>` | 打开现有 `.gs3d` 文件（gs3d 模式） |
| `--csv <file>` | CSV 输入，启动时转换生成 GS3D + LOD/tile |
| `--dat <file>` | 同 csv，分隔符自动检测（逗号/制表/空白） |
| `--validation` | 启用 Vulkan validation layers（调试用） |
| `--control-plane` | 启用控制面，默认端口 **12735**（只绑 127.0.0.1）。**已无实现**：现行开法是环境变量 `GS3D_CONTROL_PORT` 或 `gs3d_engine_control_start()`，见 §4.5 |
| `--control-plane=PORT` / `--control-plane PORT` | 指定端口。**已无实现**：现行端口来自 `GS3D_CONTROL_PORT` 或 `gs3d_engine_control_start()`（§4.5） |
| `--headless` | **已无实现**（原为原生 exe 的隐藏窗口运行，渲染/截图路径与 GUI 一致）。**同时忽略持久化布局** `ui_layout_ini_path`（TIA-151：该 ini 可能记录其他视口上的窗口，ImGui 多视口会为它们创建可见原生窗口——既闯入桌面又让主窗口截图缺内容） |
| `--no-welcome` | 跳过欢迎窗口直接进入查看器。**已无实现**：欢迎窗口随原生 exe 删除，现行自动化规范见 §5（默认不启动 GUI Runner） |

端口被占用时控制面启动失败但应用继续以 GUI 方式运行，不崩溃（实测日志行为）。

### 3.3 数据集 / bundle 位置

- 仓库样例源：`examples/sample-points.csv`（26 行，25 个 golden 点）。
- 生成样例 bundle（CSV → GS3D v2）：
  `GeoScatter3DPreprocess --config config/sample-viewer.toml`
  （生成到被忽略的 `data/sample-points.gs3d.bundle/`）。可执行文件随构建目录，
  Windows 上即 `tmp/build-win/native/src/Release/GeoScatter3DPreprocess.exe`。
- 打开样例：用 Flutter 前端加载该 bundle（启动参数
  `--dart-define=GS3D_BENCH_DATASET=<bundle 路径>`，或在应用内用文件选择器导入）。
  旧的桌面 Viewer（`GeoScatter3D`）已随「Flutter 为唯一前端」的迁移移除。
- 默认配置 `config/viewer.toml` 指向 `data/field_and_ele_source_rec_50m.gs3d.bundle`
  （约 403 MiB，3302 万点，本机实测 `--bundle` 启动 + 控制面截图正常；
  `viewport.main` 报可见点数约 387 万、GPU 显存约 77 MiB）。
- **相对路径陷阱（实测教训）**：`--bundle` 等路径按 `ResourcePath` 搜索根解析
  （`native/src/app/config/ResourcePath.cpp`），相对路径可能落到可执行目录
  （如 `build/Release/data/...`）→ 报 `bundle directory not found`。
  自动化脚本一律传**绝对路径**。

## 4. 程序化驱动指南（控制面）

> **先读这段：哪个宿主现在是活的。** 本节 4.1–4.4 描述的是**已移除的双进程
> Viewer（`GeoScatter3D.exe`）**，仅作历史参考：仓库里没有任何
> `add_executable(GeoScatter3D` 目标、`gs3d_app` 已无 `add_library` 定义、
> `ViewerAppControlPlane.cpp` 不被任何 CMake 目标引用，`Viewer*` 测试全部在
> `GS3D_BUILD_LEGACY_VIEWER_TESTS=OFF` 分支内。**因此 4.1/4.2 的命令当前无法
> 执行**（旧文档写着“全部实测通过”，那是 2026-08-16 的状态）。
>
> 当前唯一可运行宿主是单进程 `gs3d_engine_*`（AGENTS.md R3），由 Flutter
> Runner 通过 FFI 在进程内调用。它的控制面 + MCP/CLI 接入见 **4.5–4.9**，
> 那部分命令已于 2026-10-26 在真机（RTX 4070）逐条实测。

协议细节（传输、线程模型、错误码、`execute`/`toggle`/`set_value`/`click`
语义、通知）以 `native/src/control/` 源码为准，本节给出可复制的
完整会话。**历史**：末句"控制面在查看器阶段生效、欢迎窗口阶段不监听"描述的是
已删除的原生 viewer；当前宿主没有欢迎窗口，控制面只在设置了
`GS3D_CONTROL_PORT`（或显式 `control_start`）时才监听。

### 4.1 启动

> ⚠ **下面这段命令当前不可执行**（历史示意）：`GeoScatter3D.exe`、`native/src/main.cpp`、
> `--no-welcome`、`--control-plane` 与 `[CONTROL] listening` 日志都随原生 viewer 删除，
> 现在没有任何东西解析它们。现行启动方式见 §4.5（`ui_flutter.exe` +
> `GS3D_CONTROL_PORT`）。

```bash
./build/Release/GeoScatter3D.exe \
  --bundle "D:/code/GeoScatter3D/data/sample-points.gs3d.bundle" \
  --no-welcome --control-plane=12735
```

日志出现 `[CONTROL] listening on 127.0.0.1:12735` 即可连接
（实测：亦可省略 `=12735` 使用默认端口）。

### 4.2 完整会话（Python，逐条实测；换行分隔 JSON，一行请求一行响应）

```python
import json, socket, base64

s = socket.create_connection(("127.0.0.1", 12735), timeout=5)

def req(method, params=None, rid=1):
    msg = {"jsonrpc": "2.0", "id": rid, "method": method}
    if params is not None:
        msg["params"] = params
    s.sendall((json.dumps(msg) + "\n").encode("utf-8"))
    buf = b""
    while b"\n" not in buf:
        buf += s.recv(1 << 20)
    return json.loads(buf.split(b"\n", 1)[0])

print(req("ping", rid=1))                       # 健康检查 → "pong"
print(req("list_components", rid=2))            # 自我发现，组件注册见 native/src/control/ComponentRegistry
print(req("get_state", {"component": "panel.performance"}, rid=3))   # 查询面板可见性
print(req("toggle", {"component": "panel.performance"}, rid=4))      # 切换性能面板
print(req("get_state", {"component": "viewport.main"}, rid=5))       # 视口状态（fps/点数/尺寸）

r = req("screenshot", rid=6)                    # 帧同步截图：必含处理帧效果
open("shot.png", "wb").write(base64.b64decode(r["result"]["data"]))  # PNG, 画布区域

print(req("set_value", {"component": "menu.view.theme", "value": 2}, rid=7))  # 切到深色主题
print(req("quit", rid=8))                       # 干净退出 → {"ok": true}，进程下一帧结束
```

实测请求/响应片段（2026-08-16）：

```text
→ {"jsonrpc":"2.0","id":1,"method":"ping"}
← {"id":1,"jsonrpc":"2.0","result":"pong"}
→ {"jsonrpc":"2.0","id":3,"method":"get_state","params":{"component":"panel.performance"}}
← {"id":3,"jsonrpc":"2.0","result":{"id":"panel.performance","name":"性能","type":"panel","debug":false,"visible":false}}
→ {"jsonrpc":"2.0","id":4,"method":"toggle","params":{"component":"panel.performance"}}
← {"id":4,"jsonrpc":"2.0","result":{"id":"panel.performance","visible":true}}
→ {"jsonrpc":"2.0","id":2,"method":"get_state","params":{"component":"viewport.main"}}
← {"id":2,"jsonrpc":"2.0","result":{"active_viewport_index":0,"camera_position":"0.0, 0.0, 143.4","fps":872.5,"gpu_memory_bytes":1000,"height":929,"loaded_tiles":1,"pending_tiles":0,"viewport_count":4,"visible_points":25,"width":1328}}
→ {"jsonrpc":"2.0","id":9,"method":"quit"}
← {"id":9,"jsonrpc":"2.0","result":{"ok":true}}
   （历史：当时应用日志收尾会打印 [PASS] ViewerApp finished.；
      ViewerApp 与 quit 方法均已删除，现行收尾规范见 §5）
```

错误路径（实测）：

```text
→ method "bogus_method"        ← error -32601 "method not found: bogus_method"
→ get_state panel.nonexistent  ← error -32602 "unknown component: panel.nonexistent"
```

### 4.3 驱动要点

- **历史**：`screenshot` 曾返回整个窗口完整客户区（swapchain 全幅回读，
  `offset={0,0}`、extent=swapchain extent，实现为已删除的
  `ViewerAppScreenshot.cpp:request_control_capture`）。当前宿主注入空
  `CaptureCallbacks`，该方法返回 `-32000`；现行取证走 `frame.capture_png`。
  PNG Base64；宽高=实际渲染分辨率（如 1280x720 逻辑窗口 @1.25 DPI → 2054x1242，
  含全部面板/Dock）。同一时刻只允许一张在途，超过 2 s 回 `-32000` 超时。
  先 `toggle` 再 `screenshot`，截图里就能看到效果（帧同步，不会截到上一帧）。
  （UI 保存面板路径的截图才裁剪到活动主视口画布区域；控制面截图不裁剪。）
- `toggle`/`set_value`/`click` 在帧边界应用，返回时已生效（结果含新状态）。
- **历史**：旧条文记录 `--headless` 下控制面与截图路径完全一致（实测
  2054x1242 PNG 正常回读、swapchain acquire/present 无 VUID 报错）。`--headless`
  与该 swapchain 截图路径已随原生 viewer 删除；现行离屏取证走已注册动作
  `frame.capture_png`（原生显存回读）或 Dart `RepaintBoundary`。
- 组件清单以 `list_components` 实时返回为准；29 个组件 = 8 面板 + viewport.main
  + 9 菜单 + 6 工具栏 + 状态栏 + 2 overlay + 导航球 + 视口画布。

### 4.4 自动化截图规范（硬性约定：禁止桌面截屏）

> 背景：TIA-151 评估期间截图走桌面/窗口截屏，窗口抢占了人类决策者的前台，
> 被遮挡/未完整露出时截图残缺；且窗口本身干扰办公。以下为**硬性要求**。

1. **禁止任何 OS 级桌面/窗口截屏**：BitBlt / PrintWindow / 截图工具
   （PowerToys、微信、PIL ImageGrab 等）一律不得用于取证截图；也不得让
   窗口获得前台焦点。
2. **取图一律走原生回读通道**：已注册动作 `frame.capture_png`（引擎显存回读，
   证据进 `evidence.base64`）或 Dart 侧 `RepaintBoundary` 内存回读；输出与实际渲染
   分辨率一致、不受遮挡影响。**历史**：旧条文写的控制面 `screenshot`
   （swapchain 全幅回读）已随 viewer 删除——当前宿主注入空 `CaptureCallbacks`，
   该方法返回 `-32000 "screenshot unavailable (no capture backend)"`（见 §4.9）。
3. **自动化默认不启动 GUI Runner**：需要真引擎证据走
   `GS3D_ENGINE_E2E=1 flutter test`（引擎在测试进程内起落，无窗口可抢焦点）。
   **历史**：旧条文要求 `--headless`（`GLFW_VISIBLE=false`）+ `--no-welcome`，
   这两个开关连同原生 exe 一起删除，现在没有任何东西解析它们（TIA-151 实测：运行期间枚举顶层窗口
   全部 `IsWindowVisible=False`、`MainWindowHandle=0`）。
4. 验证窗口未出现（运行期间可执行）：

   ```powershell
   Get-Process -Name GeoScatter3D | Select-Object MainWindowHandle  # 期望 0
   ```

5. 取证截图的分辨率以控制面返回的 `width`/`height` 为准，汇报时注明。

### 4.5 当前宿主：启动引擎内控制面（实测 2026-10-26）

控制面**默认不开**，两种开法：

| 方式 | 用法 | 适用 |
|---|---|---|
| 环境变量 | `GS3D_CONTROL_PORT=auto`（系统分配端口）或 `=<端口号>` | 启动已部署的 Runner / CLI 脚本 |
| 显式调用 | `gs3d_engine_control_start(engine, port, endpoint_path)` | 测试、嵌入式宿主、多实例 |

```powershell
# 从任意目录启动桌面 App，打开控制面
$env:GS3D_CONTROL_PORT = 'auto'
Start-Process -FilePath '.\ui_flutter.exe' -WorkingDirectory 'C:\Windows'
```

端点发现文件默认写到 **模块目录** 下的 `tmp/gs3d-control.json`
（即 `gs3d_ffi.dll` 所在目录旁边），内容形如：

```json
{"pid":56148,"port":6610,"transport":"tcp-jsonrpc"}
```

- 为什么锚定模块目录而不是 CWD：桌面 App 常由资源管理器或脚本从别的
  目录启动，CWD 每次都变，端点文件会落到不同地方而没人找得到（实测踩过：
  以 `C:\Windows` 为 CWD 时文件变成相对 `tmp\` 且写入失败，而控制面已在监听，
  构成“半可用”）。`GS3D_CONTROL_ENDPOINT` 可显式覆盖。
- 监听与写文件都会打一行日志；写失败时是 `warning`，会明说端口在监听但
  端点不可发现。
- 正常 `controlStop()`/引擎销毁会删除端点文件；被强杀、或 Flutter 关窗直接
  退进程时会残留。此时 `--status` 不再只说“端口无人监听”，而是拿文件里的
  pid 给出 `code: "stale_endpoint"` 以及 `reason` / `endpoint_pid`，直接告诉你
  该删文件重启 App（处置见 §4.8）。
- 残留判定**不会**拦下请求：pid 存活检查有已知假阳性窗口（进程以
  259=STILL_ACTIVE 退出、pid 被复用），所以只有在连接也失败时才把责任
  归给残留文件；能连上却 pid 已不在时只报 `warning`，不报失败。

### 4.6 MCP 客户端接入（stdio）

`gs3d_mcp.exe` 与 `gs3d_ffi.dll` 一起部署在 Runner 目录（一键构建产出）。
它是 stdio server，由 agent host 直接 spawn；自己不开监听端口：

```json
{
  "mcpServers": {
    "geoscatter3d": {
      "command": "C:/Users/<user>/code/GeoScatter3D/ui_flutter/build/windows/x64/runner/Release/gs3d_mcp.exe"
    }
  }
}
```

- 工具清单 = 引擎动作表：`tools/list` 由 `actions.list` + `actions.describe`
  生成，`inputSchema`/`outputSchema` 就是注册表的 `params_schema`/`result_schema`
  本物（facade 不翻译、不维护白名单）。
- 协商到 `2025-06-18` 时 `tools/call` 额外返回已校验的 `structuredContent`；
  旧客户端只拿到 `content`。未注册动作返回 `isError:true` 且信封里
  `code=unknown_action`。
- 协议不支持时不写入结构化字段；引擎没起时 `tools/list` 直接失败，
  **不会**回退到内置清单。

### 4.7 CLI 复现通道（不经 MCP 客户端）

同一个可执行文件也是本地 CLI 适配器，走完全相同的 `actions.*`：

```powershell
.\gs3d_mcp.exe --actions                       # 列出动作（name/summary/affinity/bound）
.\gs3d_mcp.exe --invoke diagnostics.get         # 只读观测
.\gs3d_mcp.exe --invoke render.set_point_size '{"size":2.25}'
.\gs3d_mcp.exe --invoke camera.gizmo_axis '{"axis":1}'
```

退出码（实测）：

| 码 | 含义 | 例子 |
|---|---|---|
| 0 | 动作 `ok` | `--invoke camera.reset` |
| 1 | 动作被执行但被拒绝，原因在 stdout 的 `code` | `camera.ghost`→`unknown_action`；`shape:9`→`invalid_params` |
| 2 | 传输或使用错误 | 端点文件不存在、残留端点文件（`stale_endpoint`）、端口无人监听、命令行 JSON 非法、`--invoke` 缺动作名 |

把“动作失败”与“通道不通”分成 1/2 两个码，脚本才不会把网络问题当成产品缺陷去重试。

### 4.8 排障顺序

```powershell
.\gs3d_mcp.exe --status        # 端点发现 → TCP → actions.list 逐级验证
.\gs3d_mcp.exe --list-tools    # 看 MCP 客户端实际会收到的清单（含 outputSchema）
```

`--status` 输出示例（真机）：

```json
{ "reachable": true, "port": 6610, "action_count": 25,
  "protocol_version": "2025-06-18", "endpoint_pid": 5048,
  "endpoint_source": "C:\\...\\Release\\tmp\\gs3d-control.json" }
```

失败时额外带 `searched`（已尝试的端点路径）与具体原因，不要猜 CWD。
按 `code` 分派，不要按 `error` 文本做字符串匹配：

| `code` | 退出码 | 原因 | 下一步 |
|---|---|---|---|
| （无 code，`error` 为“端点文件不存在或不可读”） | 1 / 2（CLI） | App 没开控制面，或工具与 App 不同目录 | 确认 `GS3D_CONTROL_PORT`；看 App 日志里的监听行 |
| `stale_endpoint` | 1 / 2（CLI） | 上一轮残留的端点文件（里面的 pid 已不存在） | 删掉端点文件后重启 App；急用时 `--port` 直接指端口 |
| （无 code，`error` 为“控制面未连接”） | 1 / 2（CLI） | pid 还在但端口拒连（控制面已停或端口写错） | 看 App 日志；必要时 `--port` 验证 |
| （`error` 带“port 超出范围”） | 1 / 2（CLI） | 端点文件被写环 | 检查 `GS3D_CONTROL_ENDPOINT` |

残留端点的实测输出：

```json
{ "reachable": false, "code": "stale_endpoint", "port": 1,
  "endpoint_pid": 2147483647,
  "error": "控制面未连接（引擎是否已开启 control_start？）",
  "reason": "端点文件由已退出的进程写入（pid 2147483647 已不存在），属残留：…" }
```

### 4.9 安全边界与取证/风险约束

1. **默认关闭 + 仅 127.0.0.1**：不设 `GS3D_CONTROL_PORT`、不调
   `control_start` 就完全不对外监听；控制面无鉴权，**不得**转发到其主机或
   改绑非回环地址。一键构建会把 `gs3d_mcp.exe` 一并部署，但因为默认不开，
   不会增加对外监听面。
2. **取证截图走 `frame.capture_png`**：当前宿主注入的是空的
   `CaptureCallbacks`，所以旧协议里的 TCP `screenshot` 方法会返回
   `-32000 "screenshot unavailable (no capture backend)"`；已注册动作
   `frame.capture_png` 将最近一帧编成 PNG 放进 `evidence.base64`。
   无论哪种都**禁止 OS 级桌面截屏**（4.4 的硬性约定依旧成立）。
3. **写盘与长耗时动作**：`dataset.export` 会向调用方给的**任意可写路径**
   写文件（覆盖同名）；`dataset.load` 读任意路径；`dataset.load_synthetic`、
   `cache.clear`、`frame.capture_png` 是长耗时/大缓冲操作。完整风险表见
   [architecture-target.md §3.3](architecture-target.md)；这些风险靠
   “默认关闭 + 仅本机 + summary 里的 `副作用：…`” 约束，不在传输侧做动作
   白名单（白名单就是第二份真相）。
4. **越界不夹取**：`axis:9`、`shape:9` 必须 `code=invalid_params` 失败，
   不得“修正到最近的合法值”；agent 需要知道它请求的东西真的生效了。

## 5. 进程善后规范（硬性约定）

> 背景：TIA-150 评估期间，多个自动化会话反复启动程序且未退出，堆积了 7 个
> 卡在「欢迎」窗口的进程。**那个场景本身已消失**——原生
> `GeoScatter3D.exe`、欢迎窗口与控制面 `quit` 方法都随前端全量迁移到 Flutter
> 而删除（`--no-welcome` / `--headless` 现在没有任何东西解析）。但"不留孤儿
> 进程、不留假端点"的要求不变，下面按当前宿主重写。

当前宿主只有一种：Flutter Runner `ui_flutter.exe`，引擎在**同进程**内
（`gs3d_ffi.dll`），没有子进程需要回收。

1. **自动化默认不要启动 GUI Runner**。要真引擎证据就走
   `GS3D_ENGINE_E2E=1 flutter test`：引擎在测试进程内创建/销毁，`shutdown()`
   负责收尾，实测跑完无残留进程、`ui_flutter/tmp/` 为空。
2. 确需人工核验画面时才启动 Runner，且用后台方式拉起并记下 PID，不要让窗口
   抢前台焦点（§4.4 的取证约束依旧成立）：

   ```powershell
   $env:GS3D_CONTROL_PORT = 'auto'
   $p = Start-Process -FilePath '.\ui_flutter.exe' `
        -WorkingDirectory 'C:\Windows' -PassThru
   ```

3. **善后检查（收尾必跑，期望输出为空）**：

   ```powershell
   Get-Process -Name ui_flutter -ErrorAction SilentlyContinue | Select-Object Id
   ```

4. 退出方式：优先正常关窗（`CloseMainWindow`）；只有卡死才
   `Stop-Process -Force`。

   ```powershell
   if (-not $p.HasExited) { [void]$p.CloseMainWindow() }
   ```

   **两条路径都不会删端点文件**——只有 `controlStop()` / 引擎销毁会删（§4.5）。
   所以收尾必须一并清掉，否则下一轮 `--status` 会命中残留文件：

   ```powershell
   Remove-Item "$RunnerDir\tmp\gs3d-control.json" -ErrorAction SilentlyContinue
   ```

   忘了清也不会误事：`gs3d_mcp` 现在对残留文件报 `code: "stale_endpoint"` +
   `endpoint_pid`，不会假装引擎还活着（§4.8）。
5. **一次只跑一个实例**：端点文件只有一个（锚定模块目录），多实例会互相覆盖
   pid/port，形成"看着活着其实连错人"的假象。跑完确认清空再跑下一个。
6. 临时产物一律落仓库 `tmp/`，测试与脚本自清理（AGENTS.md R4）。本轮实测：
   两次真机启动（pid 63736 / 5048）收尾后 `Get-Process` 计数为 0，Runner 目录
   `tmp/` 为空，`git status` 只剩会话开始前就存在的未跟踪项。

> 历史留档：TIA-151 曾以控制面 `quit` 退出并核对
> `Get-Process -Name GeoScatter3D` 为空。该流程与 `quit` 方法一并作废，
> 第 3 条的 `ui_flutter` 检查是它现在的等价物。

## 6. 既有红线集中登记（散在代码注释里的约束，收拢于此）

| # | 红线 | 出处 |
|---|---|---|
| 1 | `ui_scale` 只能用于 ImGui 外观（字体/样式度量），**禁止流入 Vulkan 渲染尺寸链**：swapchain extent、offscreen framebuffer、viewport/scissor、鼠标拾取映射、`io.DisplayFramebufferScale` | `native/include/ui/color/Theme.hpp`（旧 `native/include/ui/UiFonts.hpp` 已删）。Flutter 侧等价约束：逻辑像素 × `devicePixelRatio` 只用于算物理尺寸，见 `ui_flutter/lib/src/widgets/viewport_canvas.dart` 与 `render.set_view_scale` |
| 2 | GPU pick 写出的 `point_id` 只保证**单次运行内稳定**，不是跨运行/跨文件的持久 ID，不得存盘或长期引用 | `native/src/ffi/EngineActions.cpp` 的 `pick.point`（旧 `ViewerPickSystem` 已删；语义见 architecture.md「GPU Pick Contract」） |
| 3 | LOD v1 sidecar 已被读取端**显式拒绝**（提示重新生成 v2）；tile 读取端按 stride 强校验，损坏/手工拼装文件显式拒绝，不得静默置零解码 | `docs/spec/gs3d-format.md`、architecture.md 风险 2 |
| 4 | `tile.max_visible_tiles` 已废弃：任何值都不截断可见 tile（硬截断致块状伪影），极端视图预算由连续自适应 LOD 解决 | `docs/config-reference.md` [tile] |
| 5 | 离屏/无头渲染需要可用 GPU：**历史**——`--headless` 与 `native/src/main.cpp` 已删除，现在纯离屏由 `HeadlessRenderKernel` + `GS3D_ENGINE_E2E=1 flutter test` 覆盖；无显示器 CI 仍不在当前范围 | architecture.md「离屏/零拷贝路径」、AGENTS.md R3 |
| 6 | 控制面只绑 `127.0.0.1`、无认证（设计决策）；并发连接上限 60；单条消息 64 MiB；单飞截图（同一时刻一张，2 s 超时） | `native/src/control/ControlPlane.*` |
| 7 | `ThreadPool::shutdown()` 取消未开始工作并令对应 future 抛 `TaskCancelled`；pool 必须比它返回的每个 future 活得更久 | `native/src/util/`（见 architecture.md 风险 6） |
| 8 | 控制面 `menu.view.theme` 的 `set_value` 只接受主题 0-3（`% 4`），高对比主题 (4) 不可达；UI 菜单则五套齐全 | `native/src/control/MenuComponents.cpp` |
| 9 | **历史**：旧控制面 `screenshot` 截的是整窗完整客户区（swapchain 全幅回读）。当前宓主注入空 `CaptureCallbacks`，该方法返回 `-32000`；取证一律走 `frame.capture_png` | §4.9 第 2 条、`native/src/ffi/EngineActions.cpp:frame.capture_png` |
| 10 | **已作废**：“欢迎窗口阶段不监听、自动化必须 `--no-welcome`”——原生 exe 与欢迎窗口均已删除；现行自动化/收尾规范见重写后的第 5 节 | 本手册 §5（2026-10-26 重写） |
| 11 | **禁止 OS 级桌面/窗口截屏取证**（BitBlt/PrintWindow/第三方工具）；窗口不得获得前台焦点；取图一律走原生回读通道（`frame.capture_png`）或 `RepaintBoundary` 内存回读 | AGENTS.md R5、本手册 §4.4（旧 `--headless` 隐藏窗口的方式已不存在） |

## 7. 给文档读者的核对指引

- 怀疑文档过期时按优先级核对：源码 > 本手册 > architecture.md >
  config-reference.md > README.md；修改实现行为后须同步更新这些文档
  （见 `CONTRIBUTING.md` 与 `docs/agents/domain.md` 的文档-代码一致性约定）。
- 行号引用类信息以「核对基准」日期为准，跨版本后请复查。
