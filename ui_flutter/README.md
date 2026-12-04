# ui_flutter · GeoScatter3D 前端

Flutter 工作台（Windows 桌面 + Android 平板/手机）。通过纯 C-ABI
（`gs3d_ffi.dll` / `libgs3d_ffi.so`）调用**同进程**的 C++20 / Vulkan 引擎
`gs3d_engine_*`；没有第二个 Viewer 进程，也没有纯 Dart 软件渲染兜底。

- 入口：`lib/main.dart`（`GeoScatter3dApp` → `MainShell`）
- 状态中枢：`lib/src/ffi/geoscatter3d_service.dart`（实现
  `ViewportController`）
- UI 契约：`lib/src/presentation/viewport_controller.dart`
- 主题令牌：`lib/src/theme/app_tokens.dart`（`AppTokens.dark` / `.light`）

## 目录

```text
lib/
├── main.dart
└── src/
    ├── ffi/                  # C-ABI 绑定、引擎封装、状态中枢、帧遥测、Android 纹理绑定
    ├── presentation/         # ViewportController 契约、读数模型、调试开关、工厂
    ├── layouts/              # main_shell.dart：顶栏/rail/概览卡/检查器/状态条
    ├── widgets/              # 视口、导航球、三域面板、检查器套件、玻璃材质
    └── theme/                # AppTokens、主题构建、色表、渲染预设
```

## 已实现界面能力

- 单窗口工作台：品牌顶栏、三域 rail（数据/显示/分析）、数据集概览卡、
  右侧检查器、视口浮层、底部遥测状态条。
- 视口：单指/左键拖拽旋转、双指拖拽平移、滚轮缩放、单击拾取与命中标记、
  六向导航球、帧泵（静止停表 + 150ms 心跳）。
- 数据面板：数据集信息、LOD/预算、打开 bundle、导出 CSV/PLY。
- 显示面板：点大小/形状、9 种色表、高程夸张、数值裁切。
- 分析面板：点检查器、矩形区域统计与直方图。
- 深浅两套令牌与响应式断点（1100 / 900 / 620）。

旧文档里的欢迎页、命令面板、性能面板、瓦片检查器、测距、导航小地图与
三套布局切换**在当前代码中不存在**，不要按旧说明开发或验收。

## 运行与测试

```powershell
# 开发（热重载）
flutter run -d windows

# 构建发布产物（在仓库根目录执行）
./scripts/build_flutter_windows.ps1 -Config Release

# 单元/组件测试
flutter test

# 真引擎 E2E（需要已部署的 gs3d_ffi.dll 与可用 Vulkan）
$env:GS3D_ENGINE_E2E='1'; flutter test
```

启动参数（`--dart-define`）：
- `GS3D_BENCH_POINTS=200000`：内置合成地形（可视化/压力验证）；
- `GS3D_BENCH_DATASET=<绝对路径>`：启动即加载磁盘 bundle；
- `GS3D_DEBUG_CONTROLS=true`：显示调试浮层；
- `GS3D_SURFACE_SMOKE=true`：Android Surface 烟囱测试。

## 架构约束

- `widgets/`、`layouts/` **不得** import `ffi/` 或 `dart:ffi`；只依赖
  `presentation/viewport_controller.dart`。
- 业务状态只在 `GeoScatter3dService`；`build()` 内不做文件 I/O、密集计算或
  未防抖 FFI。
- 动作名/参数 schema 来自 C++ `ActionRegistry`，Dart 侧只转发，不维护
  第二份动作表。

详细说明：
[Flutter 运行时桥](../docs/subsystems/flutter-runtime.md) ·
[Flutter 工作台界面](../docs/subsystems/flutter-ui.md) ·
[前端视觉规范](../docs/frontend-design-system.md) ·
[开发规范](../AGENTS.md)。
