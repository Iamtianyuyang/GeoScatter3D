# GeoScatter3D

GeoScatter3D 是一个面向大规模三维散点/点云数据的**可视化与分析系统**：
Flutter 负责桌面与平板界面，C++20 / Vulkan 单进程内核负责海量数据的流式
调度、LOD/瓦片渲染、拾取与统计。前端通过纯 C-ABI（Windows `gs3d_ffi.dll`、
Android `libgs3d_ffi.so`）直接调用同一进程内的 `gs3d_engine_*` 渲染内核，
不启动第二个 Viewer 进程。

![GeoScatter3D Windows 工作台](docs/screenshots/windows-workbench.png)

> **截图信息（真实运行）**：Windows 11 · Debug 构建 · 内置合成地形
> 200,000 点 · NVIDIA GeForce RTX 4070 · RGBA 回读通路 · 2026-12-04。
> 取图方式为应用内 `RepaintBoundary` 内存回读（Flutter inspector
> `ext.flutter.inspector.screenshot`），**不是** OS 桌面截屏；界面中的
> FPS、点数、引擎耗时与 GPU 名称均为当次运行的真实读数。

## 一、已实现能力（2026-12-04 按代码与实跑核对）

- **数据管线**：CSV/DAT → GS3D v2（显式小端）→ 可选 LOD sidecar 与 Tile
  数据集；仓库自带预处理器与样例数据；支持 CSV/PLY 导出。
- **Vulkan 渲染内核**：离屏颜色/深度目标、点渲染管线、按屏幕空间选层与
  瓦片流式上传（字节预算 + LRU 缓存）、窗口 Surface 呈现（Android 零拷贝
  纹理）与 RGBA 帧回读（桌面）。
- **交互与分析**：单指/左键拖拽旋转、双指拖拽平移、滚轮缩放、点拾取（单次
  运行内稳定的 `point_id`）、矩形区域统计（点数/均值/极值/标准差/5 档直方图）、
  预设视角导航球、高程夸张与数值裁切、9 种色表、4 种点形状。
- **工作台界面**：单一悬浮仪器岛主壳——三域 rail（数据/显示/分析）、
  当前数据集概览卡、右侧检查器、视口浮层、底部遥测状态条；深浅两套
  设计令牌；1100/900/620 三档响应式布局。
- **统一命令层**：25 个动作只在 C++ `ActionRegistry` 定义一次，FFI、
  127.0.0.1 TCP JSON-RPC、MCP（`gs3d_mcp.exe`）与 CLI 都是同一份语义的
  传输；每个动作都有 JSON Schema 与提交后状态回读。
- **工程门禁**：Flutter 单元/组件测试、C++ Catch2 单测、头文件依赖分层
  检查、工程护栏脚本全部接入本地与 CI。

## 二、支持的平台

| 平台 | 状态 | 说明 |
|---|---|---|
| Windows 10/11 x64 | **已实现并实测** | Vulkan 1.3；一键脚本产出 `ui_flutter.exe` + `gs3d_ffi.dll` + `gs3d_mcp.exe` |
| Android 平板/手机 (arm64-v8a, x86_64) | **代码与发布脚本已实现** | 最低 Vulkan 1.1；Kotlin `SurfaceProducer` 零拷贝呈现；本次未在实机复跑 |
| Linux | 仅构建与无头测试 | CI 编译 + ctest；不提供桌面产品入口 |

## 三、构建与运行（本机 2026-12-04 实跑通过）

### 依赖
- Visual Studio C++ 桌面工具链、CMake ≥ 3.28.3、Vulkan SDK（含
  `glslangValidator`）、Python 3；
- Flutter stable（实测 3.47.2 / Dart 3.13.2）；
- vcpkg（`VCPKG_ROOT`）提供 `vulkan-headers`、`vulkan-loader`、
  `glslang[tools]`、`nlohmann-json`。引擎无窗口，不需要 GLFW。

### 一键构建与启动
```powershell
./scripts/build_flutter_windows.ps1 -Config Release
./ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe
```
脚本会构建 C++ FFI 库与 `gs3d_mcp.exe`、暂存资源、构建 Flutter Runner，
并在末尾校验 `ui_flutter.exe`、`gs3d_ffi.dll`、`gs3d_mcp.exe` 与
`assets/shaders/point.{vert,frag}.spv` 是否齐全。

开发模式（热重载）：
```powershell
cd ui_flutter
flutter run -d windows
```

### 打开数据
```powershell
# 1) 用仓库样例生成 bundle（输出在 data/，已被 .gitignore 忽略）
./tmp/build-win/native/src/Release/GeoScatter3DPreprocess.exe `
    --config config/sample-viewer.toml

# 2) 启动时直接加载（路径请用绝对路径）
cd ui_flutter
flutter run -d windows `
  --dart-define=GS3D_BENCH_DATASET=C:/Users/<you>/code/GeoScatter3D/data/sample-points.gs3d.bundle
```
也可以用内置合成地形做可视化/压力验证：
`--dart-define=GS3D_BENCH_POINTS=200000`（本页截图即此场景）。

## 四、质量门禁

```powershell
cd ui_flutter; flutter test                                      # 340 通过 / 7 跳过
python scripts/check_include_deps.py                             # result = OK
python scripts/check_engineering_guardrails.py                   # result = OK
ctest --test-dir tmp/build-win -C Release --output-on-failure    # 34/34
```
真引擎 E2E（需要可用 Vulkan 与已部署的 DLL）：
```powershell
cd ui_flutter; $env:GS3D_ENGINE_E2E='1'; flutter test
```
完整的红线、门禁说明与新增动作流程见 [AGENTS.md](AGENTS.md)。

## 五、控制面与 MCP

控制面默认关闭；设置 `GS3D_CONTROL_PORT=auto`（或显式调用
`gs3d_engine_control_start`）后只监听 `127.0.0.1`，并把端点写入 Runner
目录的 `tmp/gs3d-control.json`。

```powershell
$dir = 'ui_flutter/build/windows/x64/runner/Release'
& "$dir/gs3d_mcp.exe" --status                 # 端点 → TCP → actions.list 逐级自检
& "$dir/gs3d_mcp.exe" --actions                # 动作清单
& "$dir/gs3d_mcp.exe" --invoke diagnostics.get # 相机/渲染/LOD/视口快照
```
实测 `--status` 返回 `reachable: true`、`action_count: 25`、
`protocol_version: 2025-06-18`。MCP 客户端接入与排障见
[docs/operations.md](docs/operations.md) §4。

## 六、目录结构

```text
GeoScatter3D/
├── native/                 # C++20 / Vulkan 单进程内核
│   ├── include/ src/       # app camera command control core data ffi mcp platform preprocess render ui util
│   ├── tools/              # gs3d_mcp.cpp、bench bundle、groundtruth、ui_acceptance.py
│   ├── tests/              # Catch2 单测（ctest 34 项）
│   ├── cmake/ assets/      # 依赖/着色器/打包；GLSL 源
├── ui_flutter/             # Flutter 桌面与 Android 前端
│   ├── lib/src/ffi/        # C-ABI 绑定、引擎封装、GeoScatter3dService 状态中枢
│   ├── lib/src/presentation/ # ViewportController 契约与读数模型
│   ├── lib/src/layouts/    # main_shell.dart 工作台外壳
│   ├── lib/src/widgets/    # 视口、检查器、三域面板、罗盘、遥测
│   ├── lib/src/theme/      # AppTokens 设计令牌与色表
│   ├── test/ integration_test/ maestro/
├── config/                 # viewer.toml / sample-viewer.toml
├── scripts/                # 一键构建、Android 发布、护栏检查
├── docs/                   # 产品/架构/工程规范/子系统/格式规范
└── examples/               # 样例 CSV 与 Liquid Glass 设计原型
```

## 七、文档

- **开发规范与入口**：[AGENTS.md](AGENTS.md)（红线、工作流、文档同步标准）
- **项目经验与防复发**：[LESSONS.md](LESSONS.md)
- **文档地图（哪些当前有效、哪些仅历史）**：[docs/index.md](docs/index.md)
- **产品定位与能力边界**：[docs/product.md](docs/product.md)
- **系统架构**：[docs/architecture.md](docs/architecture.md)
- **工程规范细节**：[docs/engineering.md](docs/engineering.md)
- **构建/运行/控制面/MCP/进程善后**：[docs/operations.md](docs/operations.md)
- **子系统页面**：[docs/subsystems/](docs/subsystems/)
- **GS3D/LOD/Tile 格式**：[docs/spec/gs3d-format.md](docs/spec/gs3d-format.md)

## 八、边界说明

- 当前产品是**单数据集、单活动视口**的工作台；引擎侧支持多视口渲染，
  但前端尚未提供多视口 UI。
- 旧版本文档中的欢迎页、三套布局切换、命令面板、性能面板、瓦片检查器、
  测距工具、导航小地图在**当前代码中不存在**，既不是现有能力，也没有
  现行实施证据；如需恢复，按新功能重新设计与验收。
- Android 端本次未做实机运行验证；相关结论以代码与既有测试为限。
