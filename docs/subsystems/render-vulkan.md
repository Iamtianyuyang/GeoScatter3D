# Vulkan 渲染子系统

> 状态：已实现 | 源码：`native/include/render/`、`native/src/render/`

## 职责

- 管理 Vulkan 实例/物理设备/逻辑设备/队列与内存类型选择。
- 管理离屏颜色/深度目标、渲染通道、帧缓冲与命令缓冲。
- 编译并执行点渲染管线（点大小/形状、色表、高程夸张、数值裁切）。
- 管理全量点、LOD 层级与 Tile 三种 GPU 数据路径，以及瓦片选取、上传预算、
  设备端缓存。
- 提供窗口呈现目标（`PresentSurface`，由平台注入 `VkSurfaceKHR`）与帧回读。
- 提供 GPU 信息、帧计时、最近点查询等辅助设施。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `VulkanContext` / `VulkanLogicalDevice` | `native/include/render/` | 实例、设备、队列、内存属性 |
| `OffscreenFramebuffer[N]` / `VulkanRenderPass` / `VulkanFramebuffer` | 同上 | 离屏渲染目标 |
| `PointPipeline` | `native/include/render/PointPipeline.hpp` | 点着色器管线与 push constants |
| `PointCloudGpu` / `PointCloudLodGpu` / `PointCloudTileGpu` | 同上 | 三种点数据路径 |
| `LodSelector` / `TileSelection` | 同上 | 按屏幕空间/预算选层与选瓦片 |
| `FrameUploadBudget` / `TileDeviceArena` / `TileStagingPlan` | 同上 | 每帧上传限流与设备内存 |
| `ViewportManager` | `native/include/render/ViewportManager.hpp` | N 个（离屏目标, 相机）槽位与统一 render pass |
| `PresentSurface` | `native/include/render/PresentSurface.hpp` | 交换链生命周期、acquire/present、回读 |
| `NearestPointQuery` / `GpuFrameTimer` / `VulkanGpuInfo` | 同上 | 拾取、计时、设备信息 |

## 数据流

```text
Gs3dDataset / Lod / Tile
      │ 上传（受 FrameUploadBudget 限流）
      ▼
PointCloudGpu / LodGpu / TileGpu ──▶ PointPipeline ──▶ OffscreenFramebuffer
                                                          │
                                   ┌──────────────────────┴──────────────┐
                                   ▼                                     ▼
                         FrameChannel（RGBA 回读）            PresentSurface（窗口）
```

## 状态管理

- 所有 `Vk*` 对象只由 `EngineHost` 的渲染线程创建/销毁/使用；其他线程不碰。
- 视口尺寸变化经 `viewport.resize` 动作提交；`ViewportManager::resize` 对
  相同 extent 直接 no-op，多视口 resize 合并为一次 `vkDeviceWaitIdle`。
- 瓦片缓存有字节预算与每帧上传上限；`cache.clear` 触发重建上传。
- 回读 staging 缓冲优先选择 `HOST_VISIBLE|HOST_COHERENT|HOST_CACHED`，
  不可用时退回 coherent（Intel 核显实测无 cached 类型，必须支持回退）。
- 离屏目标的颜色格式统一，保证一份 `PointPipeline` 可复用于多视口。

## 依赖关系

- 依赖：`core`（点/瓦片/包围盒）、`camera`（视图投影矩阵）、Vulkan SDK。
- 被依赖：`ffi`（内核渲染/拾取/截图）、`app`（帧钟/相机系统）。
- `render -> camera` 是依赖检查脚本中唯一豁免的跨层边（相机是渲染输入）。

## 已实现 / 计划

- 已实现：离屏多视口能力、LOD/Tile 流式、呈现面、回读、拾取、GPU 信息。
- 计划：前端多视口 UI（引擎能力已具备，产品未开放）。

## 验证

- `ctest -R "VulkanCoreContract|PresentSurface|RenderThroughput|TileStreaming"`。
- 真机运行：状态条显示 `RGBA 回读 · NVIDIA GeForce RTX 4070`，
  `diagnostics.get` 返回视口 1584×961、`copy_out_ms≈0.48`（2026-12-04）。
