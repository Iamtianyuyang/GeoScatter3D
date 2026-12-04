# Flutter 运行时桥子系统

> 状态：已实现 | 源码：`ui_flutter/lib/src/ffi/`、
> `ui_flutter/lib/src/presentation/`

## 职责

- **C-ABI 绑定**：`gs3d_bindings.dart` 声明 `gs3d_engine_*`/A 组函数签名，
  按“exe 目录 → Runner Release → 构建树 Release”顺序加载 DLL/SO。
- **引擎封装**：`gs3d_engine.dart` 用面向对象接口包装生命周期、数据加载、
  帧请求/回读、动作执行、导出与截图。
- **状态中枢**：`geoscatter3d_service.dart`（`GeoScatter3dService`）是
  `ChangeNotifier` 与 `ViewportController` 的生产实现：持有引擎与帧，
  调度 25 个动作，维护拾取/统计/遥测/纹理状态。
- **呈现契约**：`viewport_controller.dart` 定义 UI 只依赖的只读状态与命令；
  `widgets/`、`layouts/` 不得 import `ffi/`。
- **平台呈现**：`present_surface.dart` 定义 Android 零拷贝纹理绑定与
  Surface 失效/恢复事件；桌面回退为 RGBA 回读。
- **遥测**：`frame_telemetry.dart` 维护 FPS/帧耗时；`readouts.dart` 是
  读数展示模型。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `Gs3dBindings.openLibrary()` | `ui_flutter/lib/src/ffi/gs3d_bindings.dart` | 动态库查找顺序 |
| `Gs3dEngine.create/loadDataset/loadSample/loadSynthetic` | `ui_flutter/lib/src/ffi/gs3d_engine.dart` | 引擎生命周期与数据 |
| `Gs3dEngine.requestFrame/readFrameRgba/executeAction` | 同上 | 帧管线与动作 |
| `ViewportController` | `ui_flutter/lib/src/presentation/viewport_controller.dart` | UI 唯一依赖契约 |
| `GeoScatter3dService.initialize/renderNextFrame/invoke/pickAt/measureRegion` | `ui_flutter/lib/src/ffi/geoscatter3d_service.dart` | 状态中枢 |
| `PresentSurfaceBinder` / `PresentSurfaceEvent` | `ui_flutter/lib/src/ffi/present_surface.dart` | Android 纹理与生命周期 |
| `frameTelemetry` | `ui_flutter/lib/src/ffi/frame_telemetry.dart` | FPS/耗时统计 |

## 数据流

```text
Widgets ──手势/命令──▶ ViewportController（抽象）
                              │
                    GeoScatter3dService
                     │        │         │
              invoke(动作)  requestFrame  readFrameRgba
                     ▼        ▼         ▼
                 Gs3dEngine（dart:ffi）→ C-ABI → EngineHost
                              │
              ui.Image / textureId / diagnostics / pick / stats
                              │
                    notifyListeners() → Widgets 重建
```

## 状态管理

- `GeoScatter3dService` 是唯一可变状态持有者；`build()` 不触发 FFI，读数来自
  缓存快照（`diagnostics`）。
- 帧请求由 `ViewportCanvas` 的 Ticker 驱动；静止时停表，用 150ms 心跳继续
  拉帧，外部控制面改场景也能被拉到。
- 零拷贝通路：`textureId != null` 时不再逐帧回读像素，HUD 读数改为周期性
  `diagnostics.get`；失败显式回退 RGBA 回读，不假装纹理可用。
- 拾取：逻辑像素坐标只由服务换算一次；屏幕标记失效与世界坐标读数分离。
- 初始化参数（`GS3D_BENCH_POINTS`、`GS3D_BENCH_DATASET`、
  `GS3D_DEBUG_CONTROLS`、`GS3D_SURFACE_SMOKE`）通过 `--dart-define` 注入，
  不进入生产默认路径。

## 依赖关系

- 依赖：`dart:ffi`、`package:ffi`、Flutter services、平台 MethodChannel。
- 被依赖：`layouts/`、`widgets/` 只通过 `presentation/viewport_controller.dart`。
- 红线：`widgets/`、`layouts/` 禁止 import `ffi/` 或 `dart:ffi`
  （`check_engineering_guardrails.py` 强制）。

## 已实现 / 计划

- 已实现：绑定/封装/状态中枢/回读通路/Android 纹理通路/诊断与拾取。
- 未实现：多视口控制器、离屏服务化、跨端主题同步。
- Android 路径本次未实机复跑；代码与 Kotlin 测试存在。

## 验证

- `flutter test`（26 个测试文件，含服务、帧新鲜度、动作状态、标签单一来源）。
- 真机：Debug 版启动后 `diagnostics.get` 返回真实读数；inspector 截图成功
  （见 `LESSONS.md` L-2026-12-04-02）。
