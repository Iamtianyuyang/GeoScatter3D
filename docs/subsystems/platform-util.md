# 平台与基础设施子系统（core / platform / util）

> 状态：已实现 | 源码：`native/include/core/`、`native/include/platform/`、
> `native/include/util/` 及对应 `native/src/`

## 职责

- **core**：跨模块共享的纯数据契约——`PointData`、`TileData`、
  `DatasetDescriptor`、`SceneState`、`TextureHandle`、包围盒。
- **platform**：与操作系统相关但不涉及图形窗口的设施——CPU 信息、
  内存映射文件。
- **util**：通用工具箱——线程池、分级日志、计时器。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `core::PointData` / `TileData` / `Bounds3f` | `native/include/core/` | 点/瓦片/包围盒 POD |
| `core::DatasetDescriptor` | `native/include/core/DatasetDescriptor.hpp` | 数据集展示元数据 |
| `core::TextureHandle` | `native/include/core/TextureHandle.hpp` | 不透明纹理句柄（禁止 Vulkan 类型穿透） |
| `platform::CpuInfo` | `native/include/platform/CpuInfo.hpp` | CPU 特性/核数 |
| `platform::MemoryMappedFile` | `native/include/platform/MemoryMappedFile.hpp` | 只读内存映射 |
| `util::ThreadPool` | `native/include/util/ThreadPool.hpp` | 工作池；`shutdown()` 取消未开始任务 |
| `util::Log` | `native/include/util/Log.hpp` | 分级日志（UTF-8 中文） |
| `util::Stopwatch` | `native/include/util/Stopwatch.hpp` | 计时 |

## 数据流

```text
文件 ──MemoryMappedFile──▶ data 读取器 ──▶ core::PointData/TileData
                                            │
                              ThreadPool（预处理/加载并行）
                                            │
                                        Log/Stopwatch（诊断）
```

## 状态管理

- `core` 只含值类型，无全局状态。
- `MemoryMappedFile` 拥有映射生命周期；移动/拷贝语义显式，避免悬空指针。
- `ThreadPool::shutdown()` 取消未开始工作并让对应 future 抛
  `TaskCancelled`；池必须比它返回的每个 future 活得更久（红线 #7）。
- 日志线程安全；不静默吞错误。

## 依赖关系

- `core` 不依赖任何其他模块；`platform` 依赖 `core`；`util` 独立。
- 被所有原生模块依赖；不得反向依赖 `render`/`app`。
- 已删除：GLFW `Window`、原生文件对话框（随 ImGui 前端迁移移除）。

## 已实现 / 计划

- 已实现：上述全部设施。
- 计划：无独立路线图项。

## 验证

- `ctest -R "CpuInfo|ThreadPool|Log|VulkanGpuInfo"`。
