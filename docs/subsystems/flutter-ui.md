# Flutter 工作台界面子系统

> 状态：已实现 | 源码：`ui_flutter/lib/main.dart`、
> `ui_flutter/lib/src/{layouts,widgets,theme}/`

## 职责

- 提供单窗口工作台：品牌顶栏、三域 rail、数据集概览卡、3D 视口、右侧检查器、
  视口浮层按钮、底部遥测状态条。
- 三域检查器：
  - **数据**（`data_panel.dart`）：数据集信息、LOD/预算、打开与 CSV/PLY 导出；
  - **显示**（`appearance_panel.dart`）：点大小/形状、9 种色表、高程夸张、
    数值裁切；
  - **分析**（`analysis_panel.dart`）：点拾取读数、矩形区域统计与直方图。
- 视口交互：单指/左键拖拽旋转、双指拖拽平移、滚轮缩放、单击拾取、
  导航球预设视角、拾取命中标记动画（`viewport_canvas.dart`、`axis_gizmo.dart`）。
- 主题：`AppTokens.dark` / `AppTokens.light` 两套设计令牌与
  `buildAppTheme`；默认跟随系统，顶栏可切换。
- 响应式：≥1100 宽屏完整布局；900–1100 收窄检查器；<900 rail 变底部胶囊；
  <620 手机档压缩顶栏与状态条。

## 关键接口

| 组件 | 位置 | 说明 |
|---|---|---|
| `GeoScatter3dApp` | `ui_flutter/lib/main.dart` | 注入主题控制器，`home: MainShell` |
| `MainShell` | `ui_flutter/lib/src/layouts/main_shell.dart` | 布局、域切换、检查器开合、状态条 |
| `ShellChrome` 系列 | `ui_flutter/lib/src/widgets/shell_chrome.dart` | 顶栏/rail/概览卡/状态条/浮层按钮 |
| `ViewportCanvas` | `ui_flutter/lib/src/widgets/viewport_canvas.dart` | 视口绘制、手势、帧泵 |
| `AxisGizmo` | `ui_flutter/lib/src/widgets/axis_gizmo.dart` | 六向导航球 |
| `InspectorPanel` + 三面板 | `ui_flutter/lib/src/widgets/` | 检查器容器与三域内容 |
| `TelemetryHud` | `ui_flutter/lib/src/widgets/telemetry_hud.dart` | FPS/点数/耗时读数 |
| `AppTokens` | `ui_flutter/lib/src/theme/app_tokens.dart` | 颜色/尺度/字阶/动效令牌 |

## 数据流

```text
ViewportController（只读状态）
        │  notifyListeners
        ▼
MainShell / Widgets 重建
        │  用户手势/按钮
        ▼
ViewportController.invoke(动作) / pickAt / measureRegion
```

## 状态管理

- 业务状态全部在 `GeoScatter3dService`；界面只保留局部 UI 状态
  （当前域、检查器开合、输入框草稿、动画控制器）。
- 检查器开合不改变视口尺寸：所有 chrome 都是 `Stack` 浮层，视口始终
  `Positioned.fill`（由测试守护）。
- 读数只显示引擎回读值；未回读显示“未回读”，不伪造设备事实。
- **已知缺陷**：概览卡与面包屑在启动后仍显示“正在初始化…”，直到布局变化
  才刷新（`MainShell` 在非监听子树里读取 `datasetLabel`）。详见
  [`../../LESSONS.md`](../../LESSONS.md) L-2026-12-04-06；本次未改代码。

## 依赖关系

- 依赖：`presentation/viewport_controller.dart`、`theme/`、Flutter Material。
- **禁止** import `ffi/` 或 `dart:ffi`（R1/护栏脚本）。
- 由 `main.dart` 组合根创建服务（`createViewportController`）。

## 已实现 / 计划

- 已实现：单工作台布局、三域检查器、视口交互、导航球、遥测、深浅主题、
  响应式断点。
- 未实现：欢迎页/工程向导、命令面板、性能面板、瓦片检查器、测距、导航
  小地图、多布局切换、多视口 UI（旧文档描述过，当前无代码）。
- 计划：若新增上述能力，需在 `ViewportController` 契约内扩展并补交互测试。

## 验证

- `flutter test`（主壳、面板、视口、响应式矩阵、文本截断等）。
- 真机截图：[`../../docs/screenshots/windows-workbench.png`](../screenshots/windows-workbench.png)
  （Windows 11 / Debug / 合成地形 20 万点）。
