# UI 元数据注册表子系统（无 GUI 依赖）

> 状态：已实现（元数据保留，部分未接入 Flutter UI）|
> 源码：`native/include/ui/`、`native/src/ui/`

## 职责

在原生侧保留与界面有关的**纯元数据与注册表**，不包含任何绘制代码：

- 面板注册表（8 个面板的 id/名称/说明/是否调试）。
- 主题注册表（5 套主题的颜色令牌）。
- 布局注册表与度量（workbench / floating-dock / analysis-rail 的元数据）。
- 工作区窗口管理逻辑（多视口/弹出窗口的纯状态操作）。
- 视口画布元数据（`ViewportCanvas` 头）。

> 当前前台界面完全由 Flutter 呈现（`ui_flutter/lib/src/`）。本子系统不驱动
> Flutter 的主题/布局；两套主题令牌分别存在（C++ `ui/color/Theme.*` 与 Dart
> `AppTokens`），没有运行期跨端同步。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `PanelId` / `kPanelRegistry` / `panel_name` | `native/include/ui/PanelRegistry.hpp` | 面板元数据唯一来源 |
| `ThemeId` / `Theme` / `ThemeRegistry` | `native/include/ui/color/` | 5 套主题令牌 |
| `LayoutRegistry` / `LayoutMetrics` | `native/include/ui/layouts/` | 布局元数据与度量 |
| `WorkspaceManager` 函数族 | `native/include/ui/WorkspaceManager.hpp` | 工作区/多视口状态操作 |
| `ViewportCanvas` | `native/include/ui/ViewportCanvas.hpp` | 画布元数据契约 |

## 数据流

```text
配置/状态（AppState）──▶ ui 注册表查询（名称/令牌/布局）
                              │
                     Flutter UI（独立实现，当前不消费）
```

## 状态管理

- 注册表是编译期常量（`constexpr`），无运行期可变全局状态。
- `WorkspaceManager` 的函数只操作传入的 `AppState`，不持有单例。
- 主题/布局切换没有运行期入口；旧 ImGui 菜单与组件通道已删除。

## 依赖关系

- 依赖：`app/AppState`（类型）、`core`。
- 被依赖：`ffi`（少量元数据）、测试（`ThemeRegistryTests`、
  `LayoutRegistryTests`、`UiPanelRegistryTests`、`WorkspaceManagerTests`）。
- 不依赖 Vulkan/Flutter。

## 已实现 / 计划

- 已实现：注册表与元数据、工作区状态函数、主题令牌。
- 未接线：多布局切换、面板可见性反射、工作区窗口 UI（当前产品只有单一
  `MainShell`）。
- 计划：若恢复多布局/多工作区，应在 Flutter 呈现层重新实现，并同步
  `docs/product.md` 与 `docs/architecture.md`。

## 验证

- `ctest -R "ThemeRegistry|LayoutRegistry|UiPanelRegistry|WorkspaceManager"`。
