# 引擎运行时与 C-ABI 子系统

> 状态：已实现 | 源码：`native/include/ffi/`、`native/src/ffi/`、
> `native/include/ffi/geoscatter3d_ffi.h`

## 职责

- `HeadlessRenderKernel`：无窗口离屏点云渲染内核，持有全部 Vulkan 对象、
  数据集、相机与渲染参数，提供加载/渲染/拾取/导出/截图等操作。
- `EngineHost`：把内核的全部 Vulkan 调用收敛到**唯一渲染线程**；提供
  `invoke`（同步命令）、`request_frame`（异步、可合并）、`read_frame_rgba`
  （非阻塞读取已发布帧）与耗时读数。
- `FrameChannel`：渲染线程发布 / 任意线程读取的“最近完成帧”，发布为 O(1)
  缓冲置换，读取不触发 Vulkan。
- `Gs3dEngineApi`：纯 C-ABI（`gs3d_engine_*`），供 Dart/其他宿主绑定；
  不暴露任何 Vulkan 类型。
- `LodBuilder`：为内存数据集构建 LOD 层级。
- `AndroidSurfaceJni`：Android 平台 Surface 适配（JNI），把 `ANativeWindow`
  转成引擎可用的 surface 句柄。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `EngineHost::start/stop/invoke/request_frame/read_frame_rgba` | `native/include/ffi/EngineHost.hpp` | 渲染线程生命周期与命令/帧通道 |
| `EngineHost::last_render_ms/last_publish_ms/last_to_ui_ms` | 同上 | 渲染、发布、拷贝到 UI 的耗时 |
| `HeadlessRenderKernel::Config` | `native/include/ffi/HeadlessRenderKernel.hpp` | 尺寸、GPU、shader 目录、点预算、max_gpu_points、LOD/tile 开关 |
| `FrameChannel::publish/copy` | `native/include/ffi/FrameChannel.hpp` | 最近帧发布/拷贝；容量不足返回 -1 |
| `gs3d_engine_create/destroy/load_dataset/load_sample/load_synthetic` | `native/include/ffi/geoscatter3d_ffi.h` §20 | 生命周期与数据加载 |
| `gs3d_engine_request_frame/read_frame_rgba/frame_sequence` | 同上 | 异步帧管线 |
| `gs3d_engine_action_execute` / `actions_list` / `action_describe` | 同上 | 语义动作（见 `action-layer.md`） |
| `gs3d_engine_control_start/stop/endpoint` | 同上 | 控制面生命周期 |
| `gs3d_engine_read_frame_png` | 同上 | 当前帧 PNG 编码 |
| `gs3d_engine_set_surface/clear_surface/present_frame` | 同上 | 窗口呈现（Android 零拷贝） |

## 数据流

```text
Dart: Gs3dEngine.create → gs3d_engine_create
        │
        ├─ loadDataset/loadSample/loadSynthetic → 内核数据集
        ├─ action_execute("camera.*"/"render.*"/...) → EngineHost::invoke
        │        └─ 渲染线程执行 → 回读 result.state
        ├─ request_frame → 渲染线程绘制 → FrameChannel.publish
        └─ read_frame_rgba → 拷贝最近帧 → Dart ui.Image
```

## 状态管理

- 渲染线程是 Vulkan 与内核状态的唯一所有者；`invoke` 会阻塞调用线程直到
  命令完成，但调用线程不触碰 Vulkan。
- `request_frame` 在渲染进行中再次请求会被合并，不排队，避免高刷新率下积压。
- `read_frame_rgba` 只读已发布帧，等待上限是一次 memcpy；返回 `-1` 时仍回填
  实际宽高，调用方扩容重试。
- 内核记录最近错误；`gs3d_engine_last_error` / `gs3d_engine_last_global_error`
  提供诊断，不静默失败。
- 引擎销毁时停止控制面并删除端点文件；`shutdown` 负责线程收尾。

## 依赖关系

- 依赖：`render`、`data`、`camera`、`app`（配置/会话/状态）、`command`、
  `control`、`mcp`（facade 纯逻辑）、`platform`、`util`。
- 被依赖：Flutter `gs3d_bindings.dart`/`gs3d_engine.dart`、C++ 测试、
  `gs3d_mcp.exe`（通过控制面）。
- 构建产物：`gs3d_ffi.dll`（Windows）/`libgs3d_ffi.so`（Android）。

## 已实现 / 计划

- 已实现：上述全部接口、Windows RGBA 回读、Android Surface 呈现、
  控制面与动作、PNG 截图、诊断快照。
- 计划：多宿主复用同一份动作 catalog（`declare` 不 `bind` 的机制已具备）。
- 历史：`gs3d_ffi_execute_command` 是已冻结的旧 JSON-RPC 通道，仓库内无调用方，
  新能力不得经它扩展。

## 验证

- `ctest -R "EngineHost|VulkanCoreContract|RenderThroughput"`。
- 真机：`gs3d_mcp.exe --status` → `reachable: true`；`diagnostics.get` 返回
  `dataset_kind=synthetic`、`source_points=199809`、`viewport=1584×961`。
