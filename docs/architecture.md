# 系统架构（唯一权威）

> 状态：现行 | 核对基准：2026-12-04（源码 + 真实运行）
>
> 本文描述**现在是什么**。目标/演进设计见
> [`architecture-target.md`](architecture-target.md)；每个子系统的接口与
> 数据流见 [`subsystems/`](subsystems/)；开发红线见 [`../AGENTS.md`](../AGENTS.md)。

## 1. 架构原则

1. **单进程渲染核心**：Flutter 与引擎在同一进程内，经纯 C-ABI 调用
   `gs3d_engine_*`；没有第二个 Viewer 进程。
2. **单一状态中枢**：Flutter 侧 `GeoScatter3dService` 持有引擎、帧、读数与
   命令；Widget 只读投影、只上抛交互。
3. **单一命令语义**：动作只在 C++ `ActionRegistry` 定义一次；FFI、TCP
   JSON-RPC、MCP、CLI 都是传输。
4. **句柄零穿透**：UI 不出现 Vulkan 类型/GPU 句柄；呈现只依赖
   `ViewportController` 抽象。
5. **渲染线程独占 Vulkan**：所有 `Vk*` 调用收敛到 `EngineHost` 的唯一渲染
   线程；UI/网络线程只投递命令、读取已发布帧。

## 2. 运行时拓扑

```mermaid
flowchart LR
    subgraph Flutter["Flutter 进程（Windows / Android）"]
        UI["MainShell / Widgets / Panels"]
        SVC["GeoScatter3dService<br/>状态中枢 + 动作转发"]
        BIND["Gs3dBindings / Gs3dEngine<br/>dart:ffi"]
        PRES["PresentSurfaceBinder<br/>（Android 零拷贝）"]
        UI -->|只读状态 + 交互| SVC
        SVC --> BIND
        SVC -.纹理 id/事件.-> PRES
    end

    subgraph Native["同进程原生内核（gs3d_ffi.dll / libgs3d_ffi.so）"]
        API["Gs3dEngineApi<br/>C-ABI"]
        HOST["EngineHost<br/>唯一渲染线程"]
        KERNEL["HeadlessRenderKernel"]
        REG["ActionRegistry<br/>25 个动作"]
        CTRL["ControlPlane<br/>127.0.0.1 JSON-RPC"]
        CH["FrameChannel<br/>最近完成帧"]
        API --> HOST
        HOST --> KERNEL
        HOST --> REG
        KERNEL --> CH
        CTRL --> REG
    end

    subgraph Data["数据与 GPU"]
        DS["Gs3dDataset / Lod / Tile"]
        GPU["Vulkan: OffscreenFramebuffer /<br/>PointPipeline / PresentSurface"]
        KERNEL --> DS
        KERNEL --> GPU
    end

    BIND -->|gs3d_engine_*| API
    CH -->|read_frame_rgba| BIND
    MCP["gs3d_mcp.exe<br/>MCP / CLI"] -->|TCP actions.*| CTRL
    PRE["GeoScatter3DPreprocess<br/>独立 CLI"] --> DS
```

## 3. 分层与模块

依赖方向自底向上，跨层反向依赖由
`scripts/check_include_deps.py` 检查（仅豁免 `render -> camera`）。

| 层 | 模块 | 职责 | 源码 |
|---|---|---|---|
| 基础 | `core` | 领域 POD：点/瓦片/包围盒/场景/纹理句柄 | `native/include/core/` |
| 基础 | `platform` | CPU 信息、内存映射文件 | `native/{include,src}/platform/` |
| 基础 | `util` | 线程池、日志、计时 | `native/{include,src}/util/` |
| 引擎 | `data` | GS3D v2/LOD/Tile 格式、读取、导出、区域统计 | `native/{include,src}/data/` |
| 引擎 | `preprocess` | CSV/DAT 解析、切片、LOD/Tile 写出 | `native/{include,src}/preprocess/` |
| 引擎 | `render` | Vulkan 上下文/设备/缓冲/管线/离屏目标/呈现面/瓦片选取 | `native/{include,src}/render/` |
| 引擎 | `camera` | 相机、控制器、鼠标射线、框选、同步组 | `native/{include,src}/camera/` |
| 命令 | `command` | `ActionRegistry`：名字/schema/亲和/唯一执行入口 | `native/{include,src}/command/` |
| 传输 | `control` | TCP + JSON-RPC 2.0 控制面与分发器 | `native/{include,src}/control/` |
| 传输 | `mcp` | MCP facade 纯逻辑（tools/list、tools/call） | `native/include/mcp/` |
| 边界 | `ffi` | 引擎宿主、渲染内核、C-ABI、帧通道、动作注册 | `native/{include,src}/ffi/` |
| 应用 | `app` | 配置、bundle、会话、状态、系统（测量/帧钟/相机/缩放） | `native/{include,src}/app/` |
| 元数据 | `ui` | 面板/布局/主题/工作区注册表（无 GUI 依赖） | `native/{include,src}/ui/` |
| 前端 | Flutter | 工作台、检查器、视口、主题、FFI 桥 | `ui_flutter/lib/` |

## 4. 线程与状态所有权

| 状态/资源 | 所有者 | 访问方式 |
|---|---|---|
| Vulkan 设备、交换链、GPU 缓冲 | `EngineHost` 的渲染线程 | 仅渲染线程；其他线程经 `invoke()` 投递 |
| 最近完成帧 RGBA | `FrameChannel` | 渲染线程 `publish`（O(1) 置换），任意线程 `copy` |
| 相机/渲染参数/数据集 | `HeadlessRenderKernel` | 渲染线程命令；`diagnostics.get` 回读快照 |
| Flutter 界面状态、帧 `ui.Image` | `GeoScatter3dService` | UI 线程；`notifyListeners()` 驱动重建 |
| 控制面连接与请求队列 | `ControlPlane` | 单服务器线程 + 10ms `poll()` 分发 |
| 端点发现文件 | 引擎控制面 | 模块目录 `tmp/gs3d-control.json`，`controlStop()` 删除 |

相机输入从 UI 线程进入：`ViewportCanvas` 手势 → `ViewportController.invoke`
→ C-ABI → `EngineHost::invoke` → 渲染线程执行（参数为
`rotDx/rotDy/panDx/panDy/scrollY`）；帧以 `request_frame` 异步请求、
`read_frame_rgba` 非阻塞读取，UI 线程不等 GPU 提交。

## 5. 数据流

```text
CSV/DAT ──CsvToGs3dConverter──▶ source.gs3d (v2)
                                   ├── lod.gs3dlod        （可选）
                                   └── tiles.gs3dtiles(+.index)（可选）
                                            │
                          PreprocessedBundle / Gs3dDataset/Lod/TileReader
                                            │
                         PointCloudGpu / PointCloudLodGpu / PointCloudTileGpu
                                            │
                              PointPipeline → OffscreenFramebuffer[N]
                                            │
                       FrameChannel（RGBA）或 PresentSurface（零拷贝）
                                            │
                     Gs3dEngine.readFrameRgba / 纹理 id → ui.Image / Texture
                                            │
                                   Flutter 视口合成与 HUD
```

分析路径不重新实现数学：`pick.point` 用引擎当前相机 VP 做 GPU/几何拾取；
`measure.region_stats` 与 A 组共用 `data::compute_region_stats`（有源文件时
扫完整文件，样例/合成数据在内存点集上统计）。

## 6. 命令面与传输

- **语义层**：`native/src/ffi/EngineActions.cpp` 注册 25 个动作
  （`camera.*`、`dataset.*`、`render.*`、`pick.point`、`measure.region_stats`、
  `cache.clear`、`viewport.resize`、`diagnostics.get`、`frame.capture_png`）。
- **FFI**：`gs3d_engine_actions_list / action_describe / action_execute`。
- **TCP**：`ControlPlane` 暴露 `ping`、`actions.list/describe/invoke`，仅绑
  `127.0.0.1`，无鉴权，默认关闭。
- **MCP/CLI**：`Gs3dMcp` facade 把 `tools/list`/`tools/call` 映射到
  `actions.*`；`gs3d_mcp.exe` 同时是 stdio server 与本地 CLI。
- 传输层不得维护动作白名单、参数默认值或错误码翻译表；未注册动作返回
  `unknown_action`，未绑定返回 `unsupported_here`。

## 7. 平台与呈现

- **Windows**：Flutter Windows runner + `gs3d_ffi.dll`；引擎离屏渲染 RGBA，
  经 `read_frame_rgba` 回读为 `ui.Image`（状态条显示“RGBA 回读”）。
- **Android**：`libgs3d_ffi.so` + Kotlin `MainActivity`；平台层用
  `SurfaceProducer`/`ImageReader` 提供真实 Surface，引擎直接 present，
  Dart 侧只持有纹理 id；Surface 失效/恢复由
  `PresentSurfaceStateMachine` 与 Dart 状态机协同（失败显式回退回读）。
- 引擎的 `PresentSurface` 只接收平台注入的 `VkSurfaceKHR`，不认识 HWND/
  ANativeWindow 类型，也不依赖 GLFW。

## 8. 外部依赖

| 依赖 | 用途 | 引入方式 |
|---|---|---|
| Vulkan Headers/Loader | 图形 API | vcpkg / 系统包 |
| glslangValidator | GLSL → SPIR-V | vcpkg / 系统包 |
| nlohmann/json | 动作 schema 与信封 | vcpkg / 系统包 / `third_party/` |
| toml++ | TOML 配置 | `third_party/tomlplusplus` |
| stb_image_write | PNG 编码 | `third_party/stb` |
| Catch2 | C++ 单测 | `third_party/catch2`（submodule） |
| Flutter/Dart | 前端 | 本机 SDK |

## 9. 已实现 / 计划

- 已实现：上述全部模块与传输、Windows 真实运行、Android 代码路径、
  预处理与导出、25 个动作、四道门禁。
- 计划/未实现：多视口 UI、欢迎页与工程向导、最近工程 UI、命令面板、
  性能面板、瓦片检查器、测距、导航小地图、三套布局切换。详见
  [`product.md`](product.md) §4。

## 10. 子系统页面

[`subsystems/data-format.md`](subsystems/data-format.md) ·
[`preprocess.md`](subsystems/preprocess.md) ·
[`render-vulkan.md`](subsystems/render-vulkan.md) ·
[`camera.md`](subsystems/camera.md) ·
[`engine-runtime.md`](subsystems/engine-runtime.md) ·
[`action-layer.md`](subsystems/action-layer.md) ·
[`control-plane.md`](subsystems/control-plane.md) ·
[`mcp-cli.md`](subsystems/mcp-cli.md) ·
[`app-support.md`](subsystems/app-support.md) ·
[`platform-util.md`](subsystems/platform-util.md) ·
[`ui-metadata.md`](subsystems/ui-metadata.md) ·
[`flutter-runtime.md`](subsystems/flutter-runtime.md) ·
[`flutter-ui.md`](subsystems/flutter-ui.md)
