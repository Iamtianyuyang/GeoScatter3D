# 呈现/回读通路：外部方案调研与瓶颈记录

> 用途：记录 2026-10-26 性能轮次的**实测瓶颈**、**候选外部方案（含否决理由）**与
> **剩余排序**，避免下一轮重新调研或重复造轮子。所有结论均可用文末命令复现。

## 1. 已定位并修复的两个瓶颈（实测，非推断）

| 瓶颈 | 证据 | 修复 | 修复后 |
|---|---|---|---|
| CPU 读 write-combined 映射内存做回读 | 枚堆探针：RTX 4070 上旧规则选中 `type2=VISIBLE\|COHERENT`（**无 CACHED**），而 `type3=VISIBLE\|COHERENT\|CACHED` 存在；`copy_read` 14.6–15.8ms / **0.20–0.40 GB/s** vs 普通内存 7–19 GB/s | `choose_staging_memory_type()` 优先 CACHED、**保留无 CACHED 时的回退**（本机 Intel UHD 770 无「非 device-local cached」类型，返回 -1） | read 0.15–0.17ms / **15–22 GB/s**；1080p fps 30 → 85–111（`a4a3b00`） |
| 每帧多一份整帧自留副本 | `keep` 0.56–0.69ms @1080p，仅服务偶发的 `frame.capture_png` | 删除 `last_rgba_`，取证改读 staging 当前帧，并在 staging 重建/销毁/清缓存时置 `has_frame_=false` | keep ≈ 0.0000ms；1080p 稳态 total 2.7–3.1 → **1.2–2.0ms**（`5ce64d5`） |

## 2. 候选外部方案与判决（GitHub API 实测，非印象）

先记录一次反面教材：直接猜的 14 个仓库名里 **9 个 HTTP 404**（`can3w14/vkdt`、
`nikitakrym/splat`、`judge-gg/splatnik`、`WuZongWei6/SplatSTL`、
`renderdoc/renderdoc` 等），改用 Search API / `repos/<确认名>` 才拿到真数据。

| 候选 | 实测元数据 | 判决 |
|---|---|---|
| `GPUOpen-LibrariesAndSDKs/VulkanMemoryAllocator` | **MIT**，3529★，pushed 2026-10-26，`include/` 仅 `vk_mem_alloc.h` | **暂缓采纳**：本两轮缺陷都是"属性谓词写错"，10–15 行即对症；VMA 的价值在 tile 流式上传堆与 defrag，等那条线要做时再引入。它是社区默认轮子（Vulkan-Samples 自身就 vendor 它） |
| `wolfpld/tracy` | 17018★，pushed 2026-10-23，**vcpkg 有 `tracy` 端口** | **可用**：需要 GPU 侧细粒度计时时优先接它，别自研 profiler 前端 |
| `jaesung-cs/vkgs` | **MIT**，164★，pushed 2026-07-17 | **可读不可依赖**：license 干净的 Vulkan 泼溅渲染器，可参考其呈现/剔除组织 |
| `harry7557558/spirula-studio`(GPL-3.0, 1901★)、`shg8/3DGS.cpp`(LGPL-2.1, 791★)、`chrylt/VPCR`(AGPL-3.0)、`dh-epfl-students/eratosthene-stream`(GPL-3.0) | — | **不适用**：与本项目 MIT 许可不兼容（硬红线） |
| `KhronosGroup/Vulkan-Guide`(CC-BY-4.0, 2288★)、`KhronosGroup/Vulkan-Samples`(Apache-2.0, 5406★) | 2026-10-22/23 仍在推 | **文档参考**：host memory / staging 惯用法来源 |

## 3. 桌面零拷贝呈现：被 Flutter embedder 的类型集合卡住

取自**本项目实际编译用的那份头文件**
`<FLUTTER_ROOT>/bin/cache/artifacts/engine/windows-x64/flutter_texture_registrar.h`：

```c
typedef enum {
  kFlutterDesktopGpuSurfaceTypeNone,
  kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,  // Windows only
  kFlutterDesktopGpuSurfaceTypeD3d11Texture2D     // Windows only
} FlutterDesktopGpuSurfaceType;                   // ← 没有任何 Vulkan 图像类型
```

- 结论：Windows 侧零拷贝**必须**把帧内存经 `VK_EXT_external_memory_d3d12` 导出为
  DXGI 共享句柄（同 LUID，跨 API 同步要 keyed mutex），再经
  `FlutterDesktopRegisterGpuSurfaceTexture` 交给合成器；格式需落到
  `...PixelFormatBGRA8888/RGBA8888`。
- `ui_flutter/windows/runner/*` 目前**未注册任何外部纹理**（grep
  `GpuSurface|TextureRegistrar` 为空）；`present_surface.dart` 的
  `defaultPresentSurfaceBinder()` 在非 Android 返回 `UnsupportedPresentSurfaceBinder`
  （注释："桌面/测试等没有 Flutter Texture 通路的平台：始终不可用"）。
- 因此 Windows 上 `diagnostics.get` 的 `viewport.present_surface` **恒为 false**，
  这是构造决定，不是运行期故障；也是 AGENTS.md R10 里"由平台适配器提供 Surface"
  尚未实现的那一半。
- 收益上界：消除 `read + keep + toUI` ≈ 1.1–1.7ms/帧（1080p）与全部每帧
  7.9MB CPU↔GPU 往返。代价与风险：新架构通路、无现成库可复用、触及呈现模型。

## 4. 剩余候选排序（截至 5ce64d5）

1. **桌面零拷贝呈现**（见 §3）——收益最大，需要一次架构决策与 R10 边界确认。
2. **脏帧门控**（静止不重画）：静止时每帧仍在付 ~1.2ms 并搬 7.9MB；
   **交互帧率 0 收益**，属功耗/发热优化；风险是漏唤醒导致画面冻住，
   现成唤醒信号只有 `tileResidentCount/tileTotalCount` 与 `frameSequence`。
3. **VMA 接管 tile 流式上传堆**（§2）。
4. **Tracy** 补 GPU 侧细粒度计时（当前只有 fence 等待总时长）。

## 5. 复现命令

```powershell
# 无头吞吐卡点（打印 GS3D_BENCH 机器可读行；无 Vulkan 运行时的机器会主动跳过）
ctest --test-dir tmp/build-win -C Release -R RenderThroughput --output-on-failure

# 真机读数（需先跑 scripts/build_flutter_windows.ps1 -Config Release）
$env:GS3D_CONTROL_PORT='auto'; Start-Process .\ui_flutter.exe -WorkingDirectory C:\Windows
.\gs3d_mcp.exe --status
.\gs3d_mcp.exe --invoke dataset.load '{"path":"C:/.../tmp/bench-bundle-1m"}'
.\gs3d_mcp.exe --invoke diagnostics.get '{}'   # viewport: fps/frame_time_ms/gpu_wait_ms/
                                               # copy_read_ms/copy_keep_ms/to_ui_ms/
                                               # readback_bytes/present_surface
```

阈值更新方式与"禁止为保绿放宽容忍"见 `native/tests/RenderThroughputTests.cpp`
文件头与 `docs/operations.md` §2.1。
