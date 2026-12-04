# 应用支撑子系统（配置 / 会话 / 状态 / 系统）

> 状态：已实现（部分能力仅测试覆盖，未接入当前 Flutter UI）|
> 源码：`native/include/app/`、`native/src/app/`

## 职责

为引擎与工具提供与 UI 无关的应用层支撑：

- **配置**：`AppConfig` / `ViewerAppConfig`（TOML 投影与校验）、
  `ResourcePath`（相对路径搜索根）、`UserPreferences`、`RecentProjects`。
- **会话/数据**：`PreprocessedBundle`（manifest、analysis.toml）、
  `TileLoadCommit`、`TilePointCache`（CPU 侧瓦片缓存）、`BenchmarkSession`。
- **状态**：`ViewportInteractionState`、`ViewportPresentationState`、
  `ViewerWorkbenchLayout`、`AppState`（领域状态投影与面板可见性）。
- **系统**：`MeasurementManager`（测量持久化）、`ViewerFrameClock`（帧钟/
  FPS 统计）、`ViewportCameraSystem`（相机动作映射）、
  `ViewportResizeScheduler`（resize 防抖合并）。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `load_config` / `AppConfig` | `native/include/app/AppConfig.hpp` | 读取 `viewer.toml` 并校验 |
| `ResourcePath::resolve_existing_file` | `native/include/app/ResourcePath.hpp` | 相对路径按搜索根解析 |
| `UserPreferences` | `native/include/app/UserPreferences.hpp` | `%APPDATA%/geoscatter3d/preferences.toml` |
| `RecentProjects` | `native/include/app/RecentProjects.hpp` | 最近工程读写（C-ABI 已暴露，Flutter 未接线） |
| `PreprocessedBundlePaths` / `load_bundle_manifest` | `native/include/app/PreprocessedBundle.hpp` | bundle 路径推导与 manifest |
| `TilePointCache` | `native/include/app/TilePointCache.hpp` | CPU 瓦片缓存（字节预算/LRU） |
| `MeasurementManager` | `native/include/app/MeasurementManager.hpp` | 测量项增删与持久化 |
| `ViewerFrameClock` | `native/include/app/ViewerFrameClock.hpp` | 帧率/帧耗时统计 |
| `ViewportCameraSystem` | `native/include/app/ViewportCameraSystem.hpp` | 相机动作到控制器 |
| `ViewportResizeScheduler` | `native/include/app/ViewportResizeScheduler.hpp` | 多视口 resize 合并 |

## 数据流

```text
viewer.toml / 用户偏好 / 最近工程
        │
        ▼
   AppConfig / ResourcePath
        │
        ├─ preprocess：输入/输出路径、CSV 列映射
        ├─ bundle：manifest + source/lod/tiles 路径
        └─ 引擎：TilePointCache 命中 → 上传 GPU
```

## 状态管理

- 配置在启动时解析并校验；非法键/值显式报错，不静默使用默认值。
- 用户偏好写入独立文件，不回写 `viewer.toml`；最近工程有数量/时间戳管理。
- `TilePointCache` 有字节预算与淘汰策略；`TileLoadCommit` 保证“读入—提交—
  淘汰”的一致性。
- `AppState` 是只读投影/面板可见性容器；当前 Flutter 前端不直接持有它。
- `ViewportInteractionState` / `ViewportPresentationState` /
  `ViewerWorkbenchLayout` 目前由单测覆盖，未接入 Flutter 多视口/多工作区 UI。

## 依赖关系

- 依赖：`core`、`data`、`platform`、`util`、toml++。
- 被依赖：`preprocess_main`（配置/bundle）、`ffi`（偏好/最近工程/瓦片缓存/
  测量/相机系统）、`ui`（AppState 类型）、测试。
- 不依赖 `render`/Vulkan；配置与缓存逻辑可无 GPU 单测。

## 已实现 / 计划

- 已实现：配置解析/校验、bundle/manifest、瓦片缓存、偏好与最近工程、
  测量持久化、帧钟、相机系统、resize 合并。
- 未接线：最近工程 UI、多工作区/多视口 UI（能力存在，前端未使用）。
- 计划：无独立路线图项；接线时需补 Flutter 侧测试与文档。

## 验证

- `ctest -R "AppConfig|BenchmarkSession|UserPreferences|ViewerFrameClock|ViewportCameraSystem|ViewportInteraction|ViewportPresentationState"`。
- 样例：`GeoScatter3DPreprocess --config config/sample-viewer.toml` 使用
  `AppConfig`/`PreprocessedBundle` 生成 manifest 与 tiles（2026-12-04）。
