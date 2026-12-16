# GeoScatter3D 性能推进计划

> 状态：执行中 | 建立：2026-12-16（main@8d6379b）
> 依据：本会话全部实测数据（见 [`docs/workbench-performance.md`](../workbench-performance.md)）
> 原则：**先测量、再动手；每轮都有数字、门禁、干净工作区；失败的尝试也留档**

---

## 一、当前基线（全部实测，可复现）

机器：Intel Core i7-13700K / NVIDIA RTX 4070 / Windows 11 x64 / Release。

### 文件打开

对象：1,000,000 点、58.7 MB CSV（`%.17g` 全精度）。

| 阶段 | 起点 | 现在 | 备注 |
|---|---:|---:|---|
| CSV 解析 | 107 ms | **45 ms** | 单遍读取 + Clinger 快速路径 |
| LOD 建链 | 47 ms | 47 ms | 未优化：decimate 22.7 / dedupe 19.4 / 间距 1.7 |
| GPU 上传 | 6 ms | 6 ms | — |
| **`dataset.load` 合计** | **163–170 ms** | **91–113 ms** | **−40%** |

复现：`tmp/load_probe.exe`（对照 `GS3D_CSV_CACHE_MB=0` 走两遍路径）。

### 交互

| 指标 | 值 | 复现 |
|---|---:|---|
| 每帧原生成本（1196×591 / 1M 点 + 瓦片） | **0.606 ms**（P95 0.788） | `gs3d_ffi_probe` + `GS3D_PROBE_*` |
| 输入延迟 | 3 vsync → **1 vsync** | 代码路径 |
| 松手滑行 | **164 ms**，可打断 | `scripts/verify_camera_inertia.ps1` |
| 全范围区域统计 | 4.78 → **1.79 ms** | `perf_probe` |

### 已知但**未测量**的部分

| 项 | 为什么重要 | 状态 |
|---|---|---|
| GS3D bundle 打开 P95（旧报告 195 / 383 ms） | 尾部延迟比中位数更能毁体验 | 未复测、未定位 |
| Dart 侧 `decodeImageFromPixels` 每帧成本 | 零拷贝能省的另一半 | 完全未知 |
| Android 真机 | 只有模拟器数据 | 无设备 |
| GUI 视觉正确性 | 无法启动窗口 | 环境限制 |

---

## 二、目标（可度量）

| 编号 | 目标 | 判据 |
|---|---|---|
| G1 | 百万点 CSV 打开 | ≤ 80 ms（现状 91–113）—— **未达成**：被 LOD 建链 52 ms 卡住，P1 已关闭 |
| G2 | 百万点 GS3D 打开 P95 | ≤ 250 ms —— **已达成**：实测 61.4 ms（旧报告的 383 ms 是负载噪声） |
| G3 | 每帧原生成本 | 保持 ≤ 1 ms（已达标，防回归） |
| G4 | 交互延迟 | 保持 1 vsync（已达标，防回归） |
| G5 | 全部改动 | 有 A/B 数字 + 逐位/逐字节正确性证据 |

---

## 三、推进顺序与理由

按「**实测剩余空间 × 可验证性**」排序，不按代码量排序：

```
P0 基线固化 ──► P1 LOD 建链 ──► P2 GS3D 打开尾部 ──► P3 Dart 每帧成本
                                        │                      │
                                        └──────► P4 零拷贝 ◄────┘（条件触发）
                                                        │
                                                     P5 Android（需设备）
```

---

## P0 · 基线固化（约 1 轮）

**状态：✅ 已完成（2026-12-16）**

**问题**：本会话的测量散在 `tmp/*.cpp` 和回忆里，下一轮无法直接对照。

**结果**
- `tools/gs3d_perf_bench.cpp`（目标 `gs3d_perf_bench`）：纯 CPU 基准，`--mode csv|lod|stats|all`，不需要 GPU。把原来 `tmp/` 下的三个临时探针合并成一个。
- `scripts/bench_all.ps1`：一条命令跑完 CPU 基准 + 端到端探针，落 `tmp/perf-baseline-<时间戳>.json`，并支持 `-Compare <基线>` 自动列出每个指标的变化百分比、标出回退超过 5% 的项。
- 首次基线：`tmp/perf-baseline-before.json`。

**判据达成**：一条命令复现「一、当前基线」的全部数字。

---

## P1 · LOD 建链 47 ms（约 2 轮）

**状态：❌ 已关闭（2026-12-16）—— 无安全优化空间**

实测拆分（1,000,000 点，`--mode lod`）：

| 阶段 | 耗时 | 每点 |
|---|---:|---:|
| 间距估计 | 1.6 ms | — |
| 体素降采样 `decimate` | 26.0 ms | 19 ns |
| 最小距离抽稀 `dedupe` | 22.0 ms | 53 ns |
| **建链合计** | **51.8 ms** | — |

结论：两者都已贴近哈希探测的算法下限。再快只能改算法（破坏已钉住的输出指纹）或并行（破坏「首次出现顺序」的确定性），两者都被明确排除。

**试过并回退**：粗粒度占用位图（用散列高位预筛「这个格可能有代表点吗」）。判据是「位为 0 一定没有」，只会多判不会漏判，输出逐位不变——指纹测试确实通过。但 `dedupe` 只从 22.3 → 22.0 ms（噪声内），因为**规则栅格数据下几乎每个超级格都非空**，筛选从不触发。按「没有实测收益就不留在仓库」的原则回退。

也复核了分配开销：基准的 7 轮里 median 51.8 / min 51.3，离散度只有 1%，说明重新分配与首次触页并不是瓶颈，跨层复用缓冲不会有收益。

---

## P3 · Dart 每帧成本（约 1 轮）

**状态：✅ 已完成（2026-12-16）**

新增 `ui_flutter/test/frame_decode_cost_test.dart`：1196×591 RGBA（2.8 MB）、预热 10 帧、采样 60 次。

| 指标 | 值 |
|---|---:|
| 中位数 | **0.427 ms** |
| P95 | **1.707 ms** |

口径：计时区间覆盖「像素同步拷贝进 `ImmutableBuffer` → 解码 → `ui.Image` 回调就绪」，**不含** Flutter 合成器上屏。flutter_tester 走软件光栅器，绝对值低于真机，但量级判断成立。

**整条回读通路**：原生侧 0.46–0.61 ms + Dart 解码 0.43 ms ≈ **1.0 ms/帧**（60 Hz 预算的 6%）。

---

## P2 · GS3D 打开 P95 尾部（约 2 轮）

**状态：✅ 已完成（2026-12-16）—— 原问题不可复现，实测健康**

旧报告记录「GS3D 打开中位数 195 ms、P95 383 ms；乱序数据 187 / 267 ms」。本轮用同一份 100 万点数据包重测：

| 场景 | 中位数 | P95 | 说明 |
|---|---:|---:|---|
| 有序包（读 46 MB `lod.gs3dlod`） | **59.2 ms** | **61.4 ms** | GPU 上传 6 层 / 3.88M 点 = 14 ms |
| 乱序包（运行时建链） | **60.9 ms** | **63.2 ms** | 建链 38.9 ms + 上传 2 层 4 ms |

P95 只在**中位数上方 3–5%**，没有任何尾部。旧数字来自一台同时跑构建与模拟器的机器——那份报告自己就写了「系统后台负载未隔离」。

**拆分（有序包 59 ms）**：源文件读取 5.3 ms + 其余（瓦片索引校验、`PointBlockIndex`、LOD sidecar 读入 46 MB、GPU 上传 14 ms）。

**新发现**：GPU 上传 14 ms 占打开的 24%，因为 sidecar 有 6 层、合计 388 万点（62 MB）全部预上传。这是**有意的取舍**——预上传换的是缩放时不出现「先粗后细」的卡顿。改成惰性上传属于行为变更（需要异步上传 + 首帧降级），不在「安全优化」范畴内，未做。

工具：`gs3d_perf_bench --mode open`（只测源文件读取，`gs3d_read.*`）+ `gs3d_ffi_probe` 的 `load_ms`（FFI 全路径，含 LOD 与上传）。两者口径不同，不要混用。

---
## P4 · Windows 零拷贝呈现（进行中）

**状态：🔨 引擎半段 + 宿主判定逻辑完成；宿主实机仍未验证（2026-12-16）**

> 详细推进计划见 [`zero-copy-present-plan.md`](zero-copy-present-plan.md)
> （2026-12-16，main@c9ea45b）：按「直渲正确性 → 消费侧句柄兼容 → GUI 首验 →
> 同步/resize/截图 → 默认开关决策」排序，每阶段带判据与回退。

计划里的触发门槛是「原生 + Dart 解码 > 4 ms/帧」，实测 1.0 ms → 按判据本应不做。但目标条款仍在，因此改为**默认关闭、按需开启**的方式落地，风险可控。

**已完成（Vulkan 侧）**

- `src/render/ExternalPresentTarget`：创建以 `VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT` 导出的 `VkImage`，dedicated 分配，`vkGetMemoryWin32HandleKHR` 取 NT 句柄。
- `VulkanContext`：仅当 `GS3D_PRESENT_ZEROCOPY=1` 且驱动齐全时申请
  `VK_KHR_external_memory{,_win32}` / `VK_KHR_win32_keyed_mutex` /
  `VK_KHR_external_semaphore{,_win32}`。默认启动的扩展清单与行为逐位不变。
- FFI：`gs3d_engine_external_present_{enable,copy,info,read_back}`。
- 扩展名用字符串字面量，避免 `VK_USE_PLATFORM_WIN32_KHR` 污染内核编译单元。

**验证（可复现）**

```powershell
$env:GS3D_PROBE_SIZE = "1196x591"
$env:GS3D_PROBE_BUNDLE = (Resolve-Path tmp/bench-bundle-1m).Path
$env:GS3D_PROBE_ZEROCOPY = "1"
& ./tmp/build-win/src/Release/gs3d_ffi_probe.exe
```

```
[ok]   external present target created
       external_info={"ok":true,"width":1196,"height":591,"format":37,"shared_handle":1068}
[ok]   shared-texture pixels are byte-identical to direct readback
       zero_copy_frame_ms median=0.091 p95=0.233 n=160
       frame_ms          median=0.497 p95=0.715 n=240   # 回读路径对照
PASSED (0 failures)
```

**关键判据**：经共享纹理回来的像素与直接回读**逐字节相同**。内存布局、格式转换、屏障任一环节写错都会让这条变红。

> ⚠️ **这条判据的适用范围被高估了**：它比较的是
> `external_present_copy`（`copy_from`）写进共享纹理再读回的像素，
> **没有经过每帧直渲分支**（`vkCmdCopyImage` + `prepare_destination`）。
> 直渲路径目前没有任何像素证据，见详细计划的 D4。

**收益（诚实口径）**：原生侧从 0.497 降到 0.091 ms（约 5.5×，直渲省掉了
staging 与两次整帧拷贝）。真正的大头仍是**省掉 2.8 MB 主机拷贝与 Dart 侧
0.427 ms 解码**；端到端数字要等详细计划 P7 的 A/B 测量。
注意 `render_frame_external` 内部仍有 `vkWaitForFences`，且是在 UI isolate
上同步调用（D31），所以收益不是“零阻塞”。

**宿主半段（Flutter 侧注册）— 已完成，但只有编译级验证**

- `ui_flutter/windows/runner/zero_copy_texture.{h,cpp}`：在
  `com.geoscatter3d.ui_flutter/surface` 通道上实现
  `attach`/`detach`/`markFrame`，用
  `kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle` 把引擎导出的 NT 句柄注册成
  Flutter 纹理。runner 需要额外链接 `flutter_wrapper_plugin`（`PluginRegistrar`
  的实现在那里）。
- Dart 侧：`WindowsPresentSurfaceBinder` + 服务层接线。**默认不启用**——
  `GS3D_PRESENT_ZEROCOPY=1` 且 `Platform.isWindows` 时才换 binder，否则完全走
  原来的回读通路（零行为变化，已实测 409 项 Flutter 测试全绿）。
  注意：这 409 项里**没有一条**走到 Windows 每帧分支——能力判定写死成
  `is WindowsPresentSurfaceBinder` 具体类型（D29），门禁绿不等于零拷贝被测过。

> ⚠️ **句柄类型未证**：`kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle` 在
> Flutter 引擎里走的是 `IDXGIResource::GetSharedHandle`（legacy/KMT 共享
> 句柄），而引擎导出的是 `D3D11_TEXTURE_BIT`（NT 句柄）。两者是否通用**没有
> 任何证据**——目前只有编译级验证，没有在 GUI 里跑过。这是详细计划 P2 的
> 阻塞项（D1）。
- 每帧由 `gs3d_engine_render_frame_external` 一次调用完成「出帧 + 写进共享
  纹理」，再由平台标记新帧。失败自动 `_fallbackToReadback`。

**验证**

```powershell
./scripts/verify_zero_copy_present.ps1          # 引擎半段，可自动判定
./scripts/verify_zero_copy_present.ps1 -Launch  # 再启动工作台供肉眼确认
```

引擎半段实测（`scripts/verify_zero_copy_present.ps1`）：

```
[ok]   shared-texture pixels are byte-identical to direct readback
       zero_copy_frame_ms median=0.091 p95=0.233 n=160
       frame_ms          median=0.497 p95=0.715 n=240
```

**每帧 0.091 ms 对回读 0.497 ms —— −82%**（早先版本是 0.489，因为复用了回读的
录制代码、顺带做了主机拷贝；现在渲染直接拷进共享纹理，与渲染录在同一条命令
缓冲里，只提交一次）。

**判定逻辑已单元化（新增 5 条用例）**

零拷贝这条通路的三个失败都**不报错**，只表现为黑屏 / 画面停在第一帧 / 红蓝
对调——而本环境启动不了 GUI，靠眼睛发现不了。因此把「描述符怎么填」「什么
时候必须标记」「重建前必须解绑」从 Flutter 类型里剥出来，抽成
`ui_flutter/windows/runner/zero_copy_controller.{h,cpp}`（不依赖 Flutter），
runner 侧只剩字段搬运。

`tests/ZeroCopyControllerTests.cpp`（CTest：`GeoScatter3D.ZeroCopyController`，
29 断言）钉住：句柄原样透传、宽高、**格式必须是 BGRA**、每帧标记、重建前解绑、
非法输入不触达平台层、注册失败后不留「看起来已附着」的假象。

> ⚠️ 其中「格式必须是 BGRA」这条断言**本身是错的**：引擎离屏 framebuffer 是
> `VK_FORMAT_R8G8B8A8_UNORM`（`external_info` 实测 `format=37`），
> `ZeroCopyController::Attach` 的注释也写着 BGRA——与代码相反。
> 正确修法是让 descriptor 格式从 `external_info` 推导，**同时改这 5 条断言**，
> 否则门禁会阻止正确修法（详细计划 D5）。

**仍未验证的部分**

- 宿主半段**只有编译级证据**：本环境无法启动 GUI 进程，所以「纹理注册成功、
  每帧标记送达、画面正确」需要你在有显示器的机器上跑一次
  `-Launch`，看诊断读数是否显示「零拷贝纹理」。
- 窗口尺寸变化会 detach 并退回回读（纹理尺寸由引擎分配，重建整条链路属后续工作）。
- 关键互斥量（`VK_KHR_win32_keyed_mutex`）尚未接入提交，当前靠
  `vkWaitForFences` 保证完成后再交句柄。**而且连规范前置都没满足**：图像
  从未进入 `VK_IMAGE_LAYOUT_GENERAL`，也没有释放到
  `VK_QUEUE_FAMILY_EXTERNAL`（违反 `VUID-VkImageMemoryBarrier-dstQueueFamilyIndex-12331`），
  所以 D3D11 侧能否看到写入本身未证（详细计划 D17）。
- ~~每帧仍多一次主机拷贝~~：已修复。`render_rgba` 现在接受 `VkImage external_target`，
  非空时把 `vkCmdCopyImageToBuffer` 换成 `vkCmdCopyImage`，跳过 staging、
  主机 memcpy 与 host barrier，仍与渲染录在同一条命令缓冲里。

**回退**：不设 `GS3D_PRESENT_ZEROCOPY` 即完全走原回读通路——扩展不申请、
binder 不切换、通道不调用。默认用户零行为变化。

---
## P5 · Android 真机（需设备，1 轮）

**状态**：只有模拟器数据。`GS3D_CAMERA_*` / `GS3D_CSV_CACHE_MB` 等调参入口在 Android 上走 32 MiB / 3 线程的保守默认，未验证。

**动作（有设备时）**：跑 `scripts/test_workbench_android.ps1`，采集冷启动、打开 10 万点、连续旋转的帧时间。

**判据**：有真机数字，或明确记录「无设备，未验证」。

---

## 四、明确不做

| 项 | 理由 |
|---|---|
| 并行化 `decimate_voxel` | 输出必须是确定的「首次出现顺序」，并行会破坏可复现指纹 |
| 动态分辨率（交互时降采样） | 会破坏视觉回归基线（`rotated_sha256` 对照），且收益已被证明只有 3.6% |
| 交错哈希槽位 | 实测更慢，已回退并留档 |
| `MemoryMappedFile` 替代 `ifstream` | 端到端无变化（269.4 → 268.3 ms），已回退 |
| 继续压 CSV 切字段 | 真正的 `find` 只占 9 ms / 1M 点，`memchr` 已不是瓶颈 |

---

## 五、每轮固定交付物

任何一轮结束时必须同时满足：

1. **数字**：改前 / 改后至少一组配对测量；
2. **正确性**：能证明输出没变的证据（逐位指纹 / 逐字节导出 / 断言）；
3. **门禁**：53 项 CTest + 408 项 Flutter 测试 + `check_include_deps.py` + `check_engineering_guardrails.py` 全绿；
4. **干净**：工作区无残留、无残留进程、`main` 与 `origin/main` 同步；
5. **留档**：`docs/workbench-performance.md` 更新，失败的尝试同样记录。

---

## 六、需要用户决策的岔路

| 岔路 | 影响 |
|---|---|
| **要不要为 120/144 Hz 做零拷贝？** | 决定 P4 是否执行。不做则整条计划在 P3 后收尾。 |
| **有没有 Android 真机？** | 决定 P5 是「实测」还是「如实记录未验证」。 |
| **手感参数（滑行 164 ms / 衰减 0.975）是否符合预期？** | 这只能你上手试。改一个环境变量即可（`GS3D_CAMERA_*`）。 |
