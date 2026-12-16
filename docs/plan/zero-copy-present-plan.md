# Windows 零拷贝呈现推进计划（P4 续）

> 状态：执行中 | 建立：2026-12-16（main@c9ea45b）
> 上游计划：[`performance-roadmap.md`](performance-roadmap.md) 的 P4 段
> 原则：**先测量、再动手；每个阶段都有数字、判据、回退；宿主半段必须可自动判定，不能只靠“看起来正常”**

---

## 一、结论先行

1. **引擎半段已经过了“像素逐字节相同”这一关**。直渲路径把每帧从
   `frame_ms 0.497` 降到 `zero_copy_frame_ms 0.091`（1196×591 / 100 万点 +
   瓦片）。数字是真的，但它只证明 **Vulkan 写完再读回** 正确，**不证明
   Flutter / D3D11 / ANGLE 能打开这块内存并画对**。
2. **当前最大的风险不是性能，而是跨 API 契约**。Flutter 的
   `kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle` 走 ANGLE 的
   `EGL_D3D_TEXTURE_2D_SHARE_HANDLE_ANGLE`；ANGLE 扩展文档和 Flutter 引擎
   单测用的是 `IDXGIResource::GetSharedHandle` 的 legacy share handle。
   引擎现在导出的是 `VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT`
   （NT handle，`IDXGIResource1::CreateSharedHandle`）。两者大概率不通用。
   **在改任何 UI/性能之前，先用消费者探针证明句柄能被打开；打不开就改用
   `D3D11_TEXTURE_KMT_BIT`。**
3. **直渲路径有四个“在 GUI 里只会表现为黑屏 / 首帧不显示 / 回退后旧画面 /
   关窗崩溃”的缺陷，必须先修再开 GUI**：首帧未创建 `frame_command_` /
   `frame_fence_`、`published_revision_` 跨通路共用、`has_frame_` 被清零、
   runner 成员逆序析构。否则会把产品缺陷误判成“驱动 / Flutter 问题”。
4. **`ExternalPresentTarget` 的生命周期是坏的**：`destroy_gpu_resources()`
   从未调用 `external_target_.destroy()`，`attach_surface` / `detach_surface`
   也不解绑（`HeadlessRenderKernel.cpp:140-189/1399/1431`），而 `create()` 的
   幂等早退又不比对设备身份（`ExternalPresentTarget.cpp:129`）。每次
   attach / detach 都泄漏一个 NT 句柄，并在设备重建后继续拿着上一个设备的
   失效 image。这条比像素格式更靠前——它决定“验证一次之后还能不能再验证”。
5. **跨 API 同步连规范前置都没满足**：外部图像从未进入
   `VK_IMAGE_LAYOUT_GENERAL`，也没有释放到 `VK_QUEUE_FAMILY_EXTERNAL`
   （违反 `VUID-VkImageMemoryBarrier-dstQueueFamilyIndex-12331`）。所以
   “先测撕裂”这一步目前**测不出真相**，GENERAL + 队列族释放必须和
   双缓冲一起设计。
6. **性能门槛不成立**。roadmap 的触发门槛是“原生 + Dart 解码 > 4 ms/帧”，
   实测约 1.0 ms。按现有证据，**默认开启的理由不成立**。本计划的目标是把
   这条通路做成“可验证、可回退、可按需开启”的高刷新 / 4K 选项；默认开关
   的决策放在 P7，用端到端数据说话。

---

## 二、当前基线（HEAD c9ea45b）

### 2.1 已提交、已验证

| 项 | 状态 | 证据 |
|---|---|---|
| Vulkan 导出图像 + NT 句柄 | ✅ | `ExternalPresentTarget::create` |
| 共享纹理 → 回读逐字节比对 | ✅ | `verify_zero_copy_present.ps1` |
| 直渲进共享纹理（跳过 staging / 主机拷贝） | ✅ | `render_rgba(..., external_target)`，提交 2e35f21 |
| 每帧原生成本 | ✅ | 直渲 `0.091–0.176 ms`（p95 `0.233–0.680`）对回读 `0.497–0.774 ms`（p95 `0.715–0.963`），1196×591 / 1M + 瓦片；本机多次运行有负载噪声，但比值稳定在 4–5× |
| 宿主判定逻辑单元化 | ✅ | `tests/ZeroCopyControllerTests.cpp`，5 条用例，CTest `GeoScatter3D.ZeroCopyController` |
| 默认路径行为 | ✅ | 不设 `GS3D_PRESENT_ZEROCOPY` 时扩展不申请、binder 不切换、通道不调用 |

复现（引擎半段）：

```powershell
./scripts/verify_zero_copy_present.ps1
# 或手动：
$env:GS3D_SHADER_DIR = (Resolve-Path tmp/build-win/generated-assets/shaders).Path
$env:PATH = (Resolve-Path tmp/build-win/src/ffi/Release).Path + ";" +
            (Resolve-Path tmp/build-win/src/Release).Path + ";" + $env:PATH
$env:GS3D_PROBE_SIZE = "1196x591"
$env:GS3D_PROBE_ZEROCOPY = "1"
& ./tmp/build-win/src/Release/gs3d_ffi_probe.exe
```

### 2.2 未验证 / 未证明（本计划要补的）

| 项 | 为什么重要 | 现状 |
|---|---|---|
| 宿主半段（注册 / 每帧标记 / 画面） | 只有编译级证据 | 未在 GUI 跑过 |
| **直渲路径的像素正确性** | 自检的逐字节比对走的是 `external_present_copy`（`copy_from`），不是每帧直渲 | **未证明** |
| **句柄类型能否被 Flutter/ANGLE 打开** | NT vs legacy/KMT 不通用会直接黑屏 | 未验证 |
| **像素格式契约** | 引擎实际是 `VK_FORMAT_R8G8B8A8_UNORM`，runner 却固定 `BGRA8888` | 未验证，可能红蓝对调 |
| 首帧 / 回退的首帧 | 共用 `published_revision_` 会跳过“必须画”的那一帧 | 代码层已发现风险 |
| 窗口 resize / DPI | Windows binder 的 `resize` 直接抛异常，3 次后 fallback | 未实现重建 |
| 同步 / 撕裂 | 单缓冲共享纹理，Flutter 不消费 keyed mutex | 未测量 |
| 截图 / PNG / 自动化 | `has_frame_ = to_host` 后 PNG 会报“无帧” | 未定义零拷贝下的语义 |
| 双显卡适配器匹配 | Vulkan 与 ANGLE 可能不在同一块 GPU | 未校验 |

### 2.3 当前已知缺陷（按严重度）

> 这些不是“计划里可能要做的事”，是已经在 HEAD 代码里核实过、会直接影响
> 验收的缺陷。修完一项就在对应阶段的判据里销账。
>
> 来源：2026-12-16 的两轮独立审查（Vulkan 半段 / 跨 API 与宿主半段 /
> Flutter 宿主接线 / 验证手段四个维度，外加对抗验证）。D1–D13 为第一轮，
> D14–D33 为第二轮补充；标注“高 / 致命”的条目都已回到源码逐行核对过。

| 编号 | 缺陷 | 严重度 | 位置 | 用户可见后果 | 归属 |
|---|---|---|---|---|---|
| D1 | 导出 NT 句柄，Flutter/ANGLE 期望 legacy/KMT 共享句柄 | **致命** | `src/render/ExternalPresentTarget.cpp:145/195/219` | 纹理注册失败或黑屏 | P2 |
| D2 | 零拷贝首帧未创建 `frame_command_` / `frame_fence_` | **高（进程终止）** | `src/ffi/HeadlessRenderKernel.cpp` 的 `render_rgba` 入口 | 空 `VkCommandBuffer` 进 `vkBeginCommandBuffer`：loader 先报 `VUID-vkBeginCommandBuffer-commandBuffer-parameter`，随后进程被终止（实测 `0xC0000409`），**不是**能捕获的 -3 | P1 |
| D3 | `published_revision_` 被回读与外部通路共用 | 高 | `src/ffi/EngineHost.cpp:193/306` | 首帧黑屏；fallback 后停在旧画面 | P1 |
| D4 | 直渲生产路径没有像素正确性证据 | 高 | `tools/gs3d_ffi_probe.cpp` 第 8 段 | 自检只证明 `copy_from`，不证明每帧直渲 | P1 |
| D5 | 引擎导出 `R8G8B8A8_UNORM`，runner 固定 `BGRA8888`（注释还写反了） | 中→**高（待证）** | `src/ffi/HeadlessRenderKernel.cpp:103`、`ui_flutter/windows/runner/zero_copy_controller.cpp:26` | 代码与注释自相矛盾；`ZeroCopyControllerTests.cpp:70` 把错误值钉成断言。**两种后果都未证**：轻则红蓝对调，重则 ANGLE 拿 EGL config 的 `renderTargetFormat` 校验共享图像格式、直接拒绝 attach（那就永远进不了零拷贝）。必须用 consumer probe 的已知颜色图案判定 | P1/P2 |
| D6 | `prepare_destination` 从 `TRANSFER_SRC` 转换时 `srcAccessMask` 用了 `TRANSFER_WRITE` | 中 | `src/render/ExternalPresentTarget.cpp:323` | validation 报错 / 未定义行为 | P1 |
| D7 | 外部图像与 framebuffer extent 不一致时无护栏 | 中 | `src/ffi/HeadlessRenderKernel.cpp` 的 `vkCmdCopyImage` 分支 | 越界拷贝。可达路径是控制面 `viewport.resize` 或直接调 kernel resize（Dart 的 `_resizePresentSurface` 在 catch 里会回退视口，反而绕过它） | P1/P5 |
| D8 | `has_frame_ = to_host` 清零后 PNG / 诊断误报“无帧” | 中 | `src/ffi/HeadlessRenderKernel.cpp:2041/2081/2294` | 零拷贝下截图失败、HUD 显示无帧 | P1/P6 |
| D9 | Windows `resize` 直接抛异常，3 次后 fallback | 中 | `ui_flutter/lib/src/ffi/present_surface.dart:288` | 拖动窗口时拉伸 / 闪回读 | P5 |
| D10 | `markFrame` 用 `unawaited` 且恒返回 true；服务层丢弃返回值 | **高** | `ui_flutter/lib/src/ffi/present_surface.dart:302-306`、`geoscatter3d_service.dart:998` | native 的 `no_texture` 错误只落进没人 await 的 Future；`_fallbackToReadback` 永不触发；`FakePresentSurfaceBinder.markFrame` 恒 true，**没有任何用例能制造失败**；验证脚本的宿主判据正是看这行 HUD 文本 | P3 |
| D11 | 扩展门槛要求 5 个，实际只用 2 个 | 低 | `src/render/VulkanContext.cpp:584` | 本可用的机器被整体禁用 | P2 |
| D12 | 未校验 Vulkan / ANGLE 是否同一适配器 | 中 | `src/render/VulkanGpuInfo.cpp:208`、runner | 双显卡笔记本静默黑屏 | P2 |
| D13 | 纹理注册 / 描述符生命周期与异步 unregister 竞态 | 中 | `ui_flutter/windows/runner/zero_copy_texture.cpp` | 重建 / 退出时可能 UAF | P3/P5 |
| D14 | **`external_target_.destroy()` 从未被调用**（`attach_surface` / `detach_surface` 也完全不解绑） | 高 | `src/ffi/HeadlessRenderKernel.cpp:140-189/1399/1431` | 每次 attach / detach **必然泄漏 NT 句柄**；`image_` 与 `valid()` 存活到下一个设备（见 D15）。`~ExternalPresentTarget` 里的 `destroy()` 读 `context_->device()` 时 context 已 `reset()`——`cleanup()` 先把 `device_` 置空，release 下通常读到 0 而跳过 `vkDestroyImage`，但仍是 UB | P1 |
| D15 | `create()` 幂等判断只看 extent/format，不看设备身份 | 高 | `src/render/ExternalPresentTarget.cpp:129` | context 重建后返回上一个设备的陈旧 image + 失效句柄，报错点离现场很远 | P1 |
| D16 | 零拷贝分支对**成员** `external_target_` 做 layout 过渡，却对**入参** `external_target` 拷贝 | 低（潜在） | `src/ffi/HeadlessRenderKernel.cpp:1962-1983` | 目前唯一调用方恰好是同一对象，**没有现网错误**；但这是签名级隐式耦合，双缓冲一上来就是未定义行为且不报错 | P1/P4 |
| D17 | 跨 API 同步缺失：图像从未进入 `GENERAL`，也从不做队列族释放 | 高 | `src/render/ExternalPresentTarget.cpp:310-337` | 第二帧起既不插屏障也不释放所有权，D3D11 消费者能否看到写入**没有任何保证** → 撕裂 / 半帧，且**无任何自动化能发现**（注：当前代码根本不释放队列族，所以严格说并不触发那条 VUID；缺口比“违规”更基本） | P4 |
| D18 | 探针从不启用校验层（`cfg.enable_validation = 0` 硬编码） | 中 | `tools/gs3d_ffi_probe.cpp`、`src/ffi/Gs3dEngineApi.cpp:333` | 计划里“100 帧无 VUID”这条判据**无法执行** | P1 |
| D19 | **runner 析构顺序违反注释保证**：`zero_copy_registrar_` 先于 `zero_copy_texture_` 销毁，`OnDestroy` 又先置空 `flutter_controller_` | **致命** | `ui_flutter/windows/runner/flutter_window.h:35-40`、`flutter_window.cpp:72-82` | `~ZeroCopyTexture` 无条件先调 `channel_->SetMethodCallHandler(nullptr)`——messenger 来自 `flutter_controller_->engine()->messenger()`，而 controller 已在 `OnDestroy` 里先销毁 → 悬垂；随后 `controller_.Detach()` 又碰已析构的 `TextureRegistrar`。**每次正常关窗都触发，与是否 attach 无关**，与“退出无残留”红线直接冲突 | P3 |
| D20 | attach 失败标记不可恢复 | 中 | `ui_flutter/lib/src/ffi/geoscatter3d_service.dart:657` | 一次瞬态失败 = 该尺寸下永久放弃零拷贝，手工验收会误判“平台不支持” | P3 |
| D21 | `copy_from` 把 framebuffer 留在 `TRANSFER_SRC` 且不恢复；`prepare_destination` 的 `srcAccessMask` 映射错；`read_back` 在提交结果未知时就改 `layout_` | 低 | `src/render/ExternalPresentTarget.cpp:240/324/338` | 连续两次 `external_present_copy` 时源屏障与实际布局不符；提交失败后状态机与设备分叉，validation 报一片 VUID | P1 |
| D22 | `external_present_image()` 无锁、无线程契约 | 低 | `src/ffi/HeadlessRenderKernel.cpp:1609` | 目前靠“都在渲染线程”侥幸正确，双缓冲改动会引入竞态 | P2 |
| D23 | 验证脚本判据不合格：`$failed` 只打印不用于退出码、`finally` 不恢复 `$env:PATH`、不检查残留进程 | 低 | `scripts/verify_zero_copy_present.ps1:29/45/57` | 通路崩了脚本仍可能 0 退出（假绿），且违反自动化善后约定 | P1/P3 |
| D34 | `render_frame_to_external` 把**渲染前**读到的 revision 写进 `published_revision_` | 低 | `src/ffi/EngineHost.cpp:322/338` | 记录值 ≤ 实际出帧时刻，下一次只会**多画一帧**（不是跳过）；且所有入口都串行在渲染线程，只有渲染内部的惯性 / 瓦片流式会让它变陈旧 | P1 |
| D35 | Windows 上 Impeller 默认开启，DXGI 共享句柄外部纹理有已知上游问题 | 中 | 上游 `flutter_windows_engine.cc:198` | 同一份代码在 Impeller / Skia 两种后端下表现可能不同；不做 on/off 矩阵就会把上游缺陷记成自己的 | P3 |

**已销账（2026-12-16，P1.0）**

| 编号 | 修复 | 证据 |
|---|---|---|
| D14 | `destroy_gpu_resources()` 在 `context_.reset()` **之前**调用 `external_target_.destroy()`（`HeadlessRenderKernel.cpp:198`） | 新增 `GeoScatter3D.ExternalPresentTarget`：把这一行注释掉重跑，用例立刻红在 `kernel.external_present_image() == nullptr`，并打印 `vkDestroyImage: Invalid device [VUID-vkDestroyImage-device-parameter]` |
| D15 | `ExternalPresentTarget` 只记 `VkDevice`（不再借 `VulkanContext*`）；`create()` 幂等早退比对设备身份；`destroy()` 幂等且清空全部状态 | 同用例的「设备不同即使尺寸格式相同也必须重建」小节；把设备比对去掉后该断言红（37/38 通过 → 1 失败） |
| D2 | 把帧同步对象拆成 `ensure_frame_sync_objects()`；零拷贝分支无条件调用它，`ensure_frame_resources(bytes)` 只在回读时再管 staging | `GeoScatter3D.ExternalPresentTarget` 新增「首帧就零拷贝」用例；探针新增 fresh-engine 段。把零拷贝分支的 `ensure_frame_sync_objects()` 去掉后：用例进程终止，探针在 `fresh engine: first frame` 前打印 `VUID-vkBeginCommandBuffer-commandBuffer-parameter` 并以 `0xC0000409` 退出 |
| D18 | Release 下 `GS3D_VULKAN_VALIDATION=1` 保留校验请求；探针 `GS3D_PROBE_VALIDATION=1` 走带校验的创建路径，并跑 120 帧 soak；验证脚本以「未登记 VUID 数 == 0」为判据 | 开启后**立刻**抓到两条真 VUID（见 D36/D37），关闭时全部静默通过 |
| D36 | 离屏颜色图像创建时缺 `VK_IMAGE_USAGE_TRANSFER_SRC_BIT`（`OffscreenFramebuffer.cpp:258`），回读与 `copy_from` 都在它上面做 `vkCmdCopyImageToBuffer` | 补上后 `VUID-VkImageMemoryBarrier-oldLayout-01212` 与 `VUID-vkCmdCopyImageToBuffer-srcImage-00186` 从 52 条降到 0 |
| D37 | `VkExportMemoryAllocateInfo` 的 D3D11 NT 句柄在其格式/用法下被驱动报告 `EXPORTABLE=0`（`[EXTERNAL] exportable=0 dedicated_only=1 importable=1`），但导出实际可用 | 已登记为校验门的**唯一**允许项；能否真正被 D3D11 打开由 P2 consumer probe 定论（见 2.3 风险 R11 的决策树） |
| D38 | 探针 soak 用 `destroy(engine)` 之后的悬垂句柄（use-after-free） | 改为自建 `soak` 引擎；`path=external` 时走 `render_frame_external` |
| D39 | 新增的 `ExternalPresentTarget` 用例在没有 Vulkan ICD 的 CI 上硬失败 | 三处创建/启用改为「无运行时即 SKIP」，且只把 `-3` 当“驱动不支持”，`-1/-2` 仍是失败 |
| D40 | 零拷贝分支没有 extent 护栏：`resize()` 只重建 framebuffer，之后 `vkCmdCopyImage` 会越界写共享纹理 | 录制前比对 `external_target_.extent()` 与 framebuffer extent、并拒绝 `external_target != external_target_.image()`，返回 -3 |

| D24 | **零拷贝下 `frameNumber` 每 30 tick 才自增**，`ViewportCanvas` 据此判定“没出帧” | **高** | `geoscatter3d_service.dart:989-1011`、`viewport_canvas.dart:57-58/101-142` | 连续 3 个 tick 帧号不变就 `_pausePump`，退到 150 ms 心跳（≈6.7 fps），要等约 4.5 s 才恢复几帧；GUI 首验会看到“卡”，并误判为驱动问题。现有 `geoscatter3d_service_test.dart:757-768` **把 30-tick 行为写成了断言**，修之前先改测试 | P1 |
| D25 | attach 失败路径不复位 `_attachInFlight`，`shutdown()` 直接 return | 高 | `geoscatter3d_service.dart:663/679/1366` | 引擎（渲染线程 + Vulkan 设备）永不释放；视口停在物理像素而 `_viewportPixelScale` 返回 1.0 → 拾取偏移、拖拽速度少乘 dpr。**（注：不会残留 external target——失败分支已自行清理）** | P3 |
| D26 | fallback 的 detach 是异步的，没有完成回执；后续 resize/restore 改 extent 时就会 `CloseHandle`/`vkDestroyImage` | 高 | `geoscatter3d_service.dart:1167` | 跨 API 释放竞态：消费侧可能仍在读就被销毁。**不是“下一 tick 立即重建”**（fallback 不 notify、`_pendingSize` 已消费），但一旦尺寸再变就必然发生 | P3/P5 |
| D27 | platform 线程写 `descriptor_`、raster 线程读描述符，无同步 | 中 | `zero_copy_texture.cpp:52` | 重建 / 退出瞬间偶发花屏或崩溃 | P3 |
| D28 | 无数据集被当致命失败，且 `dataset.load` 后不重新接管 | 中 | `src/ffi/EngineHost.cpp:304` | “先启动后开数据”的正常流程下零拷贝永久失效 | P3 |
| D29 | 409 个 Flutter 用例里 Windows 每帧分支不可达（能力判定写死 `is WindowsPresentSurfaceBinder`） | 中 | `geoscatter3d_service.dart:671` | 门禁绿 ≠ 零拷贝路径被测过 | P3 |
| D30 | 在途 attach 没有代次令牌；native detach 忽略传入 `textureId` | 中 | `zero_copy_texture.cpp:117` | 快速 resize 时可能解绑刚注册的新纹理 | P5 |
| D31 | 零拷贝每帧仍在 UI isolate 上同步等 GPU 栅栏（`vkWaitForFences(UINT64_MAX)`） | 中 | `ui_flutter/lib/src/ffi/gs3d_engine.dart:460` | 不是“零阻塞”；GPU 一慢就卡 UI 线程 | P7 |
| D32 | 出帧失败回退时缺 `notifyListeners`，视口可能继续挂着已 unregister 的纹理 | 中 | `geoscatter3d_service.dart:1004` | fallback 后画面停在最后一帧或空白，直到下一次交互 | P3 |
| D33 | 零拷贝开关没有可核对的运行时状态；Explorer 启动的环境继承未写入文档 | 低 | `present_surface.dart:246` | 用户开没开、为什么没生效，无法从 HUD 判断 | P6/P8 |

**门禁**（2026-12-16，D2/D18/D36–D40 之后）：CTest 55/55、Flutter 409、
`check_include_deps.py`、`check_engineering_guardrails.py` 全绿；
`verify_zero_copy_present.ps1` 引擎半段与 `-Validation` 均 PASSED
（`zero_copy_frame_ms median=0.074 p95=0.092`，120 帧仅有 D37 一条登记例外）。

> ⚠️ 环境注意：本机 `%TEMP%`（`C:\Users\tianyy\AppData\Local\Temp`）对测试
> 子进程不可写，直接跑全量 CTest 会有 9 个写临时文件的用例假红
> （Gs3dV2 / AppConfig / DataFormat / RuntimeLogic / UserPreferences /
> ViewerDatasetSession / ViewerBenchmarkController / Gs3dExporter / RegionStats）。
> 跑门禁前先把 `TMP`/`TEMP` 指到工作区内（例如 `tmp/zc-tmp`）。

---

## 三、目标与判据

| 编号 | 目标 | 判据（必须可自动判定，或明确人工步骤） |
|---|---|---|
| G1 | 直渲路径像素正确 | 同一相机 / 同一场景下，“直渲进共享纹理 → 回读”与“直接回读”**逐字节相同**；首帧（未跑过回读）也相同 |
| G2 | 句柄可被消费侧打开 | 独立 consumer probe 用 D3D11 `OpenSharedResource` / `OpenSharedResource1` 打开句柄，尺寸 / 格式正确，像素哈希与引擎 `read_back` 一致 |
| G3 | 宿主画面正确 | 有显示器机器上连续旋转 10 分钟 + 20 次 resize：不黑屏、不撕裂、红蓝不互换、不冻在第一帧 |
| G4 | 失败可回退 | 任意一步失败（attach / markFrame / render / resize）在 1 帧内回到 RGBA 回读；不崩、不黑、不静默 |
| G5 | 默认路径零回归 | 不设环境变量时像素指纹 / 帧耗时与 HEAD 基线一致；CTest + Flutter 测试 + include-deps + 护栏全绿 |
| G6 | 性能有诚实数字 | 原生、Dart `renderNextFrame`、markFrame 往返、60/120/144 Hz 端到端帧率与掉帧；A/B 同机同数据 |
| G7 | 自动化与红线不受影响 | 零拷贝开启时控制面 `screenshot` / `read_frame_png` 仍有正确语义；不引入 OS 级截屏 |
| G8 | 可运维 | `GS3D_PRESENT_ZEROCOPY` 用法、诊断字段、故障排查写入文档；收尾无残留进程 |
| G9 | 默认开关有结论 | 默认开启 / 保持 opt-in / 关闭，三选一，附数据与理由 |

---

## 四、风险登记与停线条件

| 编号 | 风险 | 触发后的动作 |
|---|---|---|
| R1 | **句柄类型不兼容**（NT vs legacy/KMT） | 停线。先做 consumer probe；改用 `D3D11_TEXTURE_KMT_BIT` 并重跑 G2 |
| R2 | **像素格式不一致**（RGBA vs BGRA） | 停线。先做颜色通道测试；按实际消费路径统一格式，再改测试断言 |
| R3 | **首帧未初始化 GPU 资源**（`frame_command_` / `frame_fence_` 为空） | 停线。首帧零拷贝测试必须先建资源或显式失败 |
| R4 | **首帧 / 回退被 `published_revision_` 跳过** | 停线。通路切换必须强制出一帧 |
| R5 | **撕裂 / 读到半帧**（单缓冲、无 keyed mutex） | 停线。先测量；必要时双缓冲 / 帧节流，并记录残余风险 |
| R6 | **resize / DPI 变化** | 先 fallback 保证可用；再实现 detach → 重建 → attach |
| R7 | **双显卡适配器不一致** | 记录 LUID；不一致时禁用零拷贝并如实提示 |
| R8 | **截图 / 自动化语义破坏** | 停线。零拷贝下截图必须走“按需回读”，不能返回旧帧或空帧 |
| R9 | **设备丢失 / TDR / 睡眠唤醒 / RDP**（`vkWaitForFences(UINT64_MAX)` 无上限，全仓无 `VK_ERROR_DEVICE_LOST` 分支） | 先做检测与有界等待；失败时销毁 target + 纹理、重建 context 并重新 attach，失败则回读并报 `device_lost_count` |
| R10 | **宿主侧没有可合入的自动门禁**（consumer probe 只是开发机命令） | 做成以退出码 + 像素哈希判定的 present gate，有 GPU 的 CI 跑，CPU-only 自动 SKIP |
| R11 | **NT 与 KMT 都打不开**（P2 只定义了 NT→KMT） | 预先写决策树；两者都失败时在固定轮次内评估 `ID3D11Texture2D` surface type，否则正式归档为「保持回读」 |
| R12 | **只变 DPI、逻辑尺寸不变**（`WM_DPICHANGED` → devicePixelRatio → 物理 extent） | 把 dpr 变化也纳入 detach → enable → attach；补 dpr-only 用例与 100/125/150/200% 真机矩阵 |
| R13 | **运行时没有熔断**：逐次失败才回退，没有连续失败计数与会话级禁用 | 定义 present 状态机（连续 N 次失败 → detach + 会话禁用 + 原因可见 + 明确事件才重试） |
| R14 | **慢泄漏**（NT 句柄 / VRAM / 纹理注册数） | 自动 soak：attach/detach/resize 各 100–500 次，周期记录句柄数与显存，断言无单调增长 |
| R15 | **Flutter 引擎版本 / DLL ABI 漂移** | 固定 Flutter engine revision；enable 前探测所需导出符号；打包校验 DLL 与 runner 同源 |
| R16 | **没有支持矩阵**：哪些 GPU / 驱动 / Windows 版本可用，不支持的机器上用户会看到什么 | 文档写清最低配置、已验证矩阵、以及“请求但不可用”时的可见行为（明确提示，而不是静默回读） |

**任何阶段出现以下情况，立即回退到 `GS3D_PRESENT_ZEROCOPY` 不设置的默认路径：**
设备丢失 / GPU 挂起、默认路径像素变化、进程无法干净退出、控制面自动化失败。

---

## 五、推进顺序

```
P0 基线固化（已完成）
  └─► P1 直渲正确性与首帧/回退状态机
        │   P1.0 资源生命周期（D14/D15）—— 必须先做
        │   P1.1–P1.7 首帧资源 / 强制帧 / 直渲像素 / 尺寸护栏 /
        │           布局屏障 / 帧语义 / 帧号语义
        └─► P2 消费侧句柄兼容（NT/KMT + D3D11 探针 + 适配器 LUID）
              └─► P3 GUI 首验（需显示器；先修 D19 关窗 UAF、D25 泄漏）
                    ├─► P4 同步 / 撕裂加固（条件触发）
                    ├─► P5 resize / DPI 重建
                    ├─► P5b 稳健性：设备丢失 / 熔断 / 浸泡
                    ├─► P6 截图 / 自动化语义
                    └─► P7 A/B 与默认开关决策
                          └─► P8 文档 / 发布 / 清理
```

P4 / P5 / P5b / P6 可在 P3 后并行；**P1.0 是 P1 其余部分的硬前置，P2 是 P3 的
硬前置**。D14/D15/D19/D25 这四条“资源生命周期”缺陷会污染后续所有验证
（泄漏、UAF、拿到失效句柄），所以它们不排进“以后再说”。P5b 在“考虑默认
开启”之前必须做完——没有设备丢失与熔断处理的默认开启，失败形态是卡死。

---

## 六、分阶段详表

### P0 · 基线固化（约 0.5 轮）

**目的**：把“已经有什么”变成可复现的数字与证据，避免后续把回归当成噪声。

**任务**
- [ ] 用 `scripts/bench_all.ps1` 落一份 `tmp/perf-baseline-<时间戳>.json`，
      包含默认路径与 `GS3D_PROBE_ZEROCOPY=1` 两组。
- [ ] 在 probe 输出里把 `zero_copy_frame_ms` 与 `zero_copy_direct_frame_ms`
      分开命名（前者历史上混合过 copy 路径，容易误读）。
- [x] 记录 CTest 数量（当前 55，新增 `GeoScatter3D.ExternalPresentTarget`）
      与 Flutter 测试数量（409），作为门禁基线。
- [x] 把 `docs/plan/performance-roadmap.md` P4 的旧数字（0.437 / 0.470）
      更新为当前数字（0.091 / 0.497），并注明数据规模；同时标注
      “逐字节相同”只覆盖 `copy_from`、句柄类型未证、BGRA 断言本身是错的。

**判据**：一条命令能复现第二节的数字；JSON 可对比。

---

### P1 · 直渲正确性与首帧 / 回退状态机（1–1.5 轮）

**目的**：让“每帧直渲”在生产路径上既可证正确，又不会在首帧或通路切换时
静默跳过。

**任务**

0. **外部资源生命周期** —— ✅ 已完成（D14/D15，见 2.3 销账表）
   - 原缺陷：`destroy_gpu_resources()` 从不调用 `external_target_.destroy()`，
     `attach_surface` / `detach_surface` 因此每次都泄漏一个 VkImage、一次
     dedicated 分配和一个 NT 句柄；而 `~ExternalPresentTarget` 里的
     `destroy()` 读的是已 `reset()` 的 `context_`。`create()` 的幂等早退
     又只看 extent/format，设备重建后继续返回上一个设备的失效句柄。
   - 已做：
     - `destroy_gpu_resources()` 在 `context_.reset()` **之前**显式
       `external_target_.destroy()`；
     - `ExternalPresentTarget` 改为只记 `VkDevice`（不再借 `VulkanContext*`），
       `create()` 早退条件加入设备一致性；
     - `destroy()` 先 `CloseHandle` 再 `vkDestroyImage`/`vkFreeMemory`，
       随后清空全部状态，重复调用是空转。
   - 用例 `GeoScatter3D.ExternalPresentTarget`（`tests/ExternalPresentTargetTests.cpp`）：
     - 双设备同尺寸：第二个 `create()` 必须重建（去掉设备比对即红）；
     - `destroy()` 后 `valid()/device()/shared_handle()` 全空，重复调用安全；
     - 内核 create → enable → destroy → 再 create 全链路，
       destroy 之后 `external_present_image() == VK_NULL_HANDLE`
       （去掉那行调用即红，并打印 `vkDestroyImage: Invalid device`）。

1. **首帧 GPU 资源** —— ✅ 已完成（D2，见 2.3 销账表）
   - 原缺陷：`ensure_frame_resources(bytes)` 只在 `to_host` 时调用，
     `frame_command_` / `frame_fence_` 在「新引擎第一帧就是零拷贝」时仍是
     `VK_NULL_HANDLE`。`vkBeginCommandBuffer` 收到空句柄后 loader 报
     `VUID-vkBeginCommandBuffer-commandBuffer-parameter`，进程随即终止
     （实测 `0xC0000409`）——不是能返回 -3 的错误。
     现有 probe 与 Dart 流程都在零拷贝前先做过回读渲染（probe 先
     `render_sync`；service 在 attach 后先请求一帧），所以两条自动化路径
     都测不到这个空窗。
   - 已做：拆出 `ensure_frame_sync_objects()`（命令缓冲 + 栅栏）；
     `ensure_frame_resources(bytes)` 先调它、再按需建 staging；
     `render_rgba` 的零拷贝分支无条件调用 `ensure_frame_sync_objects()`。
   - 用例：`GeoScatter3D.ExternalPresentTarget` 的「首帧就零拷贝」
     （create → load → enable → 连续两帧 `render_rgba(..., target)`，
     全程没有 `render_sync`）；探针新增 fresh-engine 段，
     用 C ABI 验证同一件事（`gs3d_engine_render_frame_external` 作为第一帧）。
   - 后续加固（同日，评审发现）：在 `render_rgba` 里对
     `frame_command_` / `frame_fence_` 做非空检查并返回 -3——否则下一次回归
     依旧是「进程终止」，用例连失败信息都打印不出来（D2 的失败形态本身
     不可捕获）。

2. **通路切换必须强制出一帧**
   - `EngineHost::published_revision_` 同时服务回读与外部两条通路
     （`src/ffi/EngineHost.cpp:193`、`:306`）。回读已经画过当前 revision 后
     再 attach 零拷贝，`render_frame_to_external` 会返回 1（静止跳过），
     共享纹理从未被写入 → Flutter 首帧黑屏。
   - 反向同理：零拷贝画过当前 revision 后 fallback 回读，
     `publish_frame` 会跳过 → 画面停在零拷贝最后一帧。
   - 顺带修 D34：`render_frame_to_external` 目前把**渲染前**读到的
     revision 写进 `published_revision_`（`:322` → `:338`），记录值偏旧，
     下次只会多画一帧、不会跳过——不是黑屏，但会让“静止跳过”的语义在大约
     一帧内失真。渲染完成后重读 `output_revision()` 再赋值即可。
   - 修复：`EngineHost` 增加 `force_next_frame_`（或 reset
     `published_revision_ = 0`），在 `enable_external_present` 成功、
     `render_frame_to_external` 首次调用、以及 fallback 时置位；置位时忽略
     revision 跳过，但仍保留 `has_pending_motion` 的正确惯性语义。
   - 新增用例：回读一帧 → enable → 零拷贝首帧必须返回 0；零拷贝一帧 →
     fallback → 回读首帧必须发布新帧。

3. **直渲像素比对**
   - 现有 probe 的 `shared-texture pixels are byte-identical` 走的是
     `external_present_copy`（`copy_from`），**不是**每帧直渲路径。
   - 在 probe 中增加：固定相机 / 停止惯性 → 直接回读帧 A → 重置同一相机
     （例如 `set_camera_look_at` 精确设置）→ `render_frame_external` →
     `read_back_external_target` → 与 A 逐字节比较。
   - 注意：两次渲染必须使用同一相机、同一 LOD、同一瓦片驻留集；用
     `reset_camera` + 精确 look-at，避免惯性造成差异。
   - **顺序要求**：这一段必须是“先零拷贝、后回读”的独立 engine 用例，
     不能先做一次 `render_sync` 热身——否则会掩盖 D2 的空句柄问题。
     再补**连续两帧**的第二次回读，专门覆盖 `prepare_destination`
     在 `layout_ == TRANSFER_DST` 时的 early-return 分支。

4. **尺寸 / 格式护栏**
   - `render_rgba` 在 `vkCmdCopyImage` 前校验
     `external_target_.extent() == framebuffer_.extent()`（并对入参
     `external_target != external_target_.image()` 直接失败），绝不越界拷贝
     —— **已落地（D40）**。`resize()` 只重建 framebuffer、不碰 external
     target（`HeadlessRenderKernel.cpp:936-953`），所以护栏会让窗口缩放后的
     零拷贝暂时失效；正确做法是在 P5 里检测到尺寸变化就重建 target 并让
     Dart 重新注册（`_resizePresentSurface` 已有重试逻辑可复用）。
   - `ExternalPresentTarget::create` 用
     `vkGetPhysicalDeviceImageFormatProperties2` +
     `VkPhysicalDeviceExternalImageFormatInfo` 查询该格式 / 用法 / 句柄类型
     是否可导出；不可导出时返回 false，让上层回退。
   - **像素格式契约必须用真实消费者钉住**：引擎的离屏 framebuffer 是
     `VK_FORMAT_R8G8B8A8_UNORM`（`src/ffi/HeadlessRenderKernel.cpp:103`，
     `external_info` 实测 `format=37`），而 runner 的
     `ZeroCopyController` 固定 `SurfacePixelFormat::Bgra8888`
     （`ui_flutter/windows/runner/zero_copy_controller.cpp:26`），
     `ZeroCopyControllerTests` 还把 BGRA 写成了断言。两者至少有一处是错的。
     注意 Flutter 的 D3D 外部纹理路径当前固定用 `EGL_TEXTURE_RGBA`
     （`C:/src/flutter/.../external_texture_d3d.cc:95`），可能忽略
     descriptor 的 `format` 字段——因此**不能靠读代码下结论**，必须在
     consumer probe / GUI 首验里做“已知颜色图案”的通道测试。
   - 记录实际导出格式到 `external_present_info`（已有 `format` 字段），
     并让 runner 的 descriptor 格式从该字段推导，而不是硬编码。

5. **布局 / 屏障修正**
   - `prepare_destination`（`src/render/ExternalPresentTarget.cpp:310`）
     在 `layout_ == TRANSFER_SRC_OPTIMAL` 时把 `srcAccessMask` 设成了
     `TRANSFER_WRITE`，应为 `TRANSFER_READ`；补齐
     `UNDEFINED / TRANSFER_DST / TRANSFER_SRC` 三态映射。
   - `read_back` 在 `vkQueueSubmit` 的返回值尚未检查前就写了 `layout_`
     （`ExternalPresentTarget.cpp:338`）。**`layout_` 的写入必须移到
     提交 + 等待成功之后**，否则提交失败后状态机与设备实际布局分叉，
     validation 会报一片难以定位的 VUID。
   - `copy_from` 的源是 `framebuffer_.color_image()`（不是外部图像），
     它把源留在 `TRANSFER_SRC_OPTIMAL` 却不恢复（`:240`），所以连续两次
     `external_present_copy` 时第二帧的源屏障与实际布局不符。
   - 在拷贝到外部图像后，补一个
     `VK_ACCESS_TRANSFER_WRITE → VK_ACCESS_MEMORY_READ` 的可见性屏障；
     仅 `vkWaitForFences` 是否足够要在 validation + 真机两侧都确认。
     （真正的跨 API 释放语义属 P4 的 `GENERAL` + 队列族释放，见 D17。）
   - **解耦成员状态与入参目标**：零拷贝分支对成员 `external_target_`
     做过渡、却对入参 `external_target` 拷贝（`HeadlessRenderKernel.cpp:1962-1983`）。
     要么显式断言 `external_target == external_target_.image()`，不满足时
     返回 -3 并写明确错误；要么把签名改成 `ExternalPresentTarget&`。
     在双缓冲（P4）之前必须完成，否则任何第二个调用方都是静默 UB。

6. **帧语义**
   - `has_frame_ = to_host`（`src/ffi/HeadlessRenderKernel.cpp:2041`）会让
     零拷贝后 `encode_last_frame_png` 直接报“无帧”
     （`:2081`），diagnostics 的 `frame_ready` 也变 false（`:2294`）。
   - 明确策略：零拷贝下 PNG / 截图走“按需回读外部图像”
     （`read_back_external_target`）或强制渲染一帧 host 帧；不要把“没有
     主机像素”误报成“没有帧”。
   - `read_frame_rgba` 在零拷贝下返回的是旧 FrameChannel 内容；要么显式
     返回 `-3` + 说明，要么在诊断里标 `frame_source=external`。

7. **帧号语义（D24，不修 GUI 首验必然看到“卡”）**
   - `renderNextFrame` 的零拷贝分支只在 `refresh` 为真时 `_frameNumber++`
     （`geoscatter3d_service.dart:989-1011`），而 `refresh` 来自
     `_telemetry.onPresentTick()`，默认每 **30** 个 tick 才为真
     （`frame_telemetry.dart:22/129`）。
   - `ViewportCanvas._onTick` 用 `frameNumber` 是否变化判断“这一帧出了没有”
     （`viewport_canvas.dart:105-142`）。于是零拷贝下连续旋转时帧泵会在
     `_idleTicksToPause` 个 tick 后**判定为空转并停表**，退到
     `_idleHeartbeat` 定时器——直接表现为约 6.7 fps 的卡顿，且与驱动无关。
   - 修复：零拷贝分支每帧都要推进“已出帧”的语义（`_frameNumber++`，或
     引入独立的 `presentGeneration` 供 canvas 判断），诊断快照的节流保持
     在 `refresh` 上。**注意 `geoscatter3d_service_test.dart:757-768` 现在
     把“30 tick 才 +1”写成了断言，必须一起改**，否则正确修法会先撞红。
     对应补一条 widget 测试：零拷贝替身连续 60 tick，帧泵不得进入 idle。

**判据**
- 新增的首帧 / 切换 / 直渲像素 / 生命周期用例全绿；
- validation layer 下连续 100 帧无 VUID；
- 默认路径像素指纹不变。

> **前置子任务（否则这条判据无法执行）**：探针当前没有校验层开关，
> `gs3d_engine_create_simple` 里 `cfg.enable_validation` 硬编码为 0
> （`src/ffi/Gs3dEngineApi.cpp:333`，`tools/gs3d_ffi_probe.cpp` 只读
> `GS3D_PROBE_SIZE/BUNDLE/ZEROCOPY` 三个环境变量）。必须先加
> `GS3D_PROBE_VALIDATION=1` → `enable_validation=1`，并在退出时断言
> 无 VUID / `VK_ERROR_VALIDATION_FAILED_EXT`，`verify_zero_copy_present.ps1`
> 才能把“validation clean”当成判据。

---

### P2 · 消费侧句柄兼容（1–2 轮，最高风险）

**目的**：在打开 GUI 之前，证明引擎导出的句柄真的能被 D3D11 / Flutter
消费侧打开，并且格式 / 颜色正确。

**任务**

1. **写 consumer probe**
   - 新增 `tools/gs3d_present_probe.cpp`（或扩展 `gs3d_ffi_probe`）：
     创建与 Vulkan 同一适配器的 D3D11 device；
     用 `OpenSharedResource`（legacy/KMT）与
     `OpenSharedResource1`（NT）分别尝试打开引擎句柄；
     用 Staging texture 回读，算 FNV-1a / SHA-256；
     与引擎 `gs3d_engine_external_present_read_back` 的哈希比较。
   - 输出：哪种打开方式成功、DXGI 格式、宽高、哈希是否一致。
2. **句柄类型决策**
   - 当前 `ExternalPresentTarget` 使用
     `VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT`（NT handle）。
     Flutter/ANGLE 的 `EGL_D3D_TEXTURE_2D_SHARE_HANDLE_ANGLE` 文档与
     Flutter 单测使用的是 `IDXGIResource::GetSharedHandle`（legacy/KMT）。
   - 若 consumer probe 证明 NT 打不开（预期），改用
     `VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_KMT_BIT`：
     - `VkExternalMemoryImageCreateInfo::handleTypes`
     - `VkExportMemoryAllocateInfo::handleTypes`
     - `VkMemoryGetWin32HandleInfoKHR::handleType`
     - **所有权语义必须实测后再写死**：NT 句柄是引用计数对象、由拿到它的
       一方 `CloseHandle`；KMT 是全局共享句柄（spec 原文 “global share
       handle”），引用计数与关闭规则不同。不要照抄现在的 `CloseHandle`
       就当完事——用 consumer probe 验证“生产者关闭后消费者仍能用 / 不能
       用”，并把结论写进注释与测试。无论哪种，Vulkan memory 都必须活得比
       消费侧最后一次读取更久。
   - 若 NT 能打开，则保留 NT，并把结论写进注释与测试，避免下一个人再猜。
   - **NT 与 KMT 都失败时的决策树（R11）**：不要停在“打不开”。依次验证
     （a）consumer probe 是否用了正确的格式 / misc flag，
     （b）`ID3D11Texture2D` 是否能通过 `kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle`
     的变体或 ANGLE 的 `EGL_ANGLE_d3d_share_handle_client_buffer` 变体直接消费；
     固定轮次内（例如 2 轮）拿不到可消费证据，就正式归档为「保持回读」并
     在 roadmap 写明原因，而不是无限期悬置。
3. **适配器匹配**
   - 从 Vulkan `VkPhysicalDeviceIDProperties::deviceLUID` 取 LUID；
     从 DXGI `IDXGIAdapter::GetDesc().AdapterLuid` 取消费侧 LUID；
     不一致时禁用零拷贝并记录原因（双显卡笔记本是主要风险）。
   - 把 LUID / GPU 名写入 `external_present_info` 或诊断快照。
4. **扩展门槛对齐**
   - `VulkanContext` 当前要求 5 个扩展全部存在才申请
     （`src/render/VulkanContext.cpp:584`），但实现只用
     `VK_KHR_external_memory{,_win32}`。keyed mutex / external semaphore
     没有接入提交。把硬要求降到实际使用的两个；其余作为能力探测，
     不要因为无关扩展缺失就禁用整条通路。
   - `ExternalPresentCapabilities` 的 `d3d11_import_supported` 也按实际
     使用的扩展 + 句柄类型重算。
5. **线程契约**
   - `external_present_image()` 是 `const noexcept`、不持 `mutex_`，直接
     返回 `external_target_.image()`（`src/ffi/HeadlessRenderKernel.cpp:1609`）。
     目前两个调用点都在渲染线程，所以侥幸正确；一旦后续双缓冲或控制面
     诊断从别的线程读，就会与 `ensure_external_present_target` / `destroy`
     竞争。在头文件写明 **render-thread-only**，或改成返回带代数的快照
     （device + image + extent），destroy 后快照失效。

**判据**
- consumer probe 在开发机 PASS：句柄能打开、尺寸 / 格式匹配、哈希一致；
- 若 NT 失败 / KMT 成功，引擎已切换且仍保持 G1 的逐字节一致；
- 100 次 attach / detach 无句柄泄漏（句柄数稳定）。

---

### P3 · GUI 首验（需要显示器，0.5–1 轮）

**目的**：在真实 Flutter 合成器上确认“注册成功、每帧标记送达、画面正确”。

**任务**
- [ ] 增加诊断字段并在 HUD / 日志输出：
      `present_path`、`handle_type`（NT/KMT）、`texture_id`、`attach_ok`、
      `mark_frame_count`、`mark_frame_failures`、`last_present_error`、
      `present_extent`、`frame_source`。
- [ ] runner 打开 attach / markFrame / EGL 失败的详细日志；把 stderr
      落到文件，便于无 GUI 环境之外复核。
- [ ] **先修关闭期析构顺序**（D19）：两个独立的悬垂源——
      ① `zero_copy_texture_` 声明在 `zero_copy_registrar_` **之前**，C++ 逆序
      析构 → `registrar_`（`PluginRegistrarWindows` 的 `texture_registrar_`）
      先死，`controller_.Detach() → registrar_->UnregisterTexture(...)` 落在
      已析构对象上；
      ② `channel_` 的 messenger 来自 `flutter_controller_->engine()->messenger()`，
      而 `OnDestroy()` 先 `flutter_controller_ = nullptr`（引擎先死），
      `~ZeroCopyTexture` 无条件执行的
      `channel_->SetMethodCallHandler(nullptr)` 就解引用悬垂 messenger。
      → registrar 声明提前；`OnDestroy()` 按
      `zero_copy_texture_.reset()` → `zero_copy_registrar_.reset()` →
      `flutter_controller_ = nullptr` 的顺序释放。
      **这不是“attach 过才触发”**:任何一次正常关窗都会走到。
      补一条 runner 级 smoke：attach 成功后 `quit`，断言退出码 0、无崩溃、
      `Get-Process -Name GeoScatter3D` 为空。**否则“无残留”的检查会因为
      进程崩溃而不可信。**
- [ ] **attach 失败要可恢复，且不能泄漏引擎**（D20 / D25）：
      - `_tryAttachPresent` 在真正尝试之前就写了 `_presentAttemptedExtent`，
        一次瞬态失败（数据集未加载完、注册偶发失败）会让该尺寸下**永久**
        放弃零拷贝。改为失败时清标记 + 有上限退避重试。
      - Windows 内层 `catch` 直接 `return`，既不复位 `_attachInFlight`，也不
        把引擎视口退回逻辑像素。`shutdown()`（`:1366`）看到
        `_attachInFlight == true` 就 return → **引擎、渲染线程、Vulkan 设备
        与整帧 external target 全部泄漏**；视口停在物理像素还会让
        `pickAt` 偏移、拖拽速度少乘 dpr。用 try/finally 或
        `_attachInFlight` 的代次化保证任何出口都复位。
      - 把失败原因写进诊断，验收时才能区分“平台不支持”与“瞬时失败”。
- [ ] **fallback 的释放顺序**（D26）：`_fallbackToReadback` 的 detach 是
      异步的，下一 tick 就会 enable 重建并 `CloseHandle`/`vkDestroyImage`。
      必须等消费侧确认解绑后再销毁外部图像（或在 detach 完成前禁止重建）。
- [ ] **无数据集不是致命错误**（D28）：`EngineHost::render_frame_to_external`
      在 `!has_dataset_` 时返回 -3（`src/ffi/EngineHost.cpp:304`），
      服务层据此永久标记失败。改成“未就绪”语义，`dataset.load` 之后重新
      尝试接管。
- [ ] **补 Windows 每帧分支的测试可达性**（D29）：能力判定写死
      `_presentBinder is WindowsPresentSurfaceBinder`，409 个 Flutter 用例
      走不到这条分支。抽一个 `supportsExternalPresent` 能力接口，用替身
      覆盖零拷贝出帧 / markFrame / 回退三条路径。
- [ ] **fallback 后要通知 UI**（D32）：出帧失败回退时缺 `notifyListeners`，
      视口可能继续挂着已 unregister 的纹理。
- [ ] 按清单执行 `./scripts/verify_zero_copy_present.ps1 -Launch`：
      1) HUD 显示“零拷贝纹理”；
      2) 不黑屏、不撕裂、红蓝不互换；
      3) 连续旋转 10 分钟、缩放、平移；
      4) 拖动窗口改变尺寸 20 次；
      5) 最小化 / 恢复；
      6) 强制失败（例如临时让 markFrame 返回失败）能回退。
- [ ] 截图必须走控制面 / 引擎回读，禁止 OS 级截屏。
- [ ] **Impeller / Skia 后端矩阵**（D35）：Windows 上 Impeller 默认开启，
      而 DXGI 共享句柄外部纹理在 Impeller 下有已知上游问题。用
      `--enable-impeller=false`（或等价的运行参数）各跑一次首验，
      把“黑屏 / 花屏”归因到后端而不是自己的代码。

**判据**
- 清单全过，或产出可复现的缺陷列表；
- 收尾 `Get-Process -Name GeoScatter3D` 为空。

---

### P4 · 同步 / 撕裂加固（条件触发）

**触发条件**：P3 观察到撕裂、半帧、画面追不上输入，或消费者侧确认没有
keyed mutex。

**任务**
- [ ] 先测量：连续旋转 10 分钟，记录撕裂次数 / 帧时间抖动 / GPU 占用；
      对比“每帧都画”和“只在新帧标记时画”。
- [ ] 方案按证据选择：
      a) 双缓冲（两块共享图像交替，延迟复用）；
      b) 帧节流（生产不超过合成器节奏）；
      c) 若确认 Flutter/ANGLE 使用 keyed mutex，再接
         `VK_KHR_win32_keyed_mutex` 提交；
      d) 以上都不可行时，明确记录残余风险，默认保持 opt-in。
- [ ] 不盲目接 `VK_KHR_win32_keyed_mutex`：消费侧不 acquire 的话，
      只会在 Vulkan 侧空等，反而引入卡顿。

**规范前置（不是可选项，测撕裂之前必须先满足）**

当前 `prepare_destination` 在 `layout_` 已是 `TRANSFER_DST_OPTIMAL` 时直接
early-return（`src/render/ExternalPresentTarget.cpp:310-337`），因此：
- 从第二帧起既不插屏障、也不做队列族所有权转移；
- 图像**从未进入 `VK_IMAGE_LAYOUT_GENERAL`**，而把 D3D11 外部内存释放给
  `VK_QUEUE_FAMILY_EXTERNAL` 时规范**强制**要求 `newLayout == GENERAL`
  （`VUID-VkImageMemoryBarrier-dstQueueFamilyIndex-12331`，已在本地
  `share/vulkan/registry/validusage.json` 核实）；
- 只 `vkWaitForFences` 只保证 Vulkan 队列内部完成，既没有 acquire keyed
  mutex，也没有对 D3D11 消费者做任何可见性约定。

所以“第 N 帧还没被合成器读完，第 N+1 帧就开始写”目前**无法排除**，但
也没有任何 validation 或探针能看见。D17 的修法（每帧
`TRANSFER_DST → GENERAL` + 释放到 `VK_QUEUE_FAMILY_EXTERNAL`，消费者读完后
再 acquire 回来）与双缓冲是**同一个设计决策**，必须一起做；先把这条
补上，P4 的撕裂测量才有意义。

**判据**
- 10 分钟连续旋转无可观察撕裂（或记录可接受的残余风险）；
- 端到端帧率不低于回读路径。

---

### P5 · resize / DPI 重建（1 轮）

**目的**：窗口尺寸 / 显示缩放变化时，零拷贝通路能重建，而不是 3 次失败后
永久退回回读。

**现状**
- `WindowsPresentSurfaceBinder.resize` 直接抛 `UnsupportedError`
  （`ui_flutter/lib/src/ffi/present_surface.dart:288`）。
- 服务层累计 3 次失败后 `_fallbackToReadback`
  （`ui_flutter/lib/src/ffi/geoscatter3d_service.dart:1145`），期间用户会看到
  旧纹理拉伸或闪回读。

**任务**
- [ ] 引擎：`enable_external_present(width, height)` 支持按新尺寸重建，
      返回新句柄；旧句柄在确认消费侧已 detach 后再销毁。
- [ ] Dart：resize 改为 debounce（例如 100 ms）→ detach → enable →
      attach → 强制首帧；失败保留上一确认态并重试。
- [ ] 处理 DPI 变化（125% → 150%）与最小化 / 恢复。**只变 DPI、逻辑尺寸
      不变**（`WM_DPICHANGED` → devicePixelRatio → 物理 extent 变）同样要
      走 detach → enable → attach，不能只在 `resize(width, height)` 的物理
      尺寸变化上触发（R12）。补一条 dpr-only 用例，真机矩阵按 100 / 125 /
      150 / 200% 各跑一次。
- [ ] **在途 attach / detach 需要代次令牌**（D30）：native detach 忽略传入
      的 `textureId`（`ui_flutter/windows/runner/zero_copy_texture.cpp:117`），
      快速 resize 时可能把刚注册的新纹理解绑。attach 与 detach 都带上
      代次，旧代次的完成回调直接丢弃。
- [ ] **descriptor 跨线程可见性**（D27）：platform 线程写 `descriptor_`、
      raster 线程在 `PopulateTexture` 里读，目前没有任何同步。重建 / 退出
      瞬间会读到半写状态。至少用原子指针交换，保证“要么旧描述符、要么
      新描述符”。
- [ ] 测试：FakePresentSurfaceBinder 增加 resize 成功 / 失败 / 在途场景；
      C++ 测试覆盖 extent mismatch（见 D7：不能只是“返回 -3”，正确行为是
      重建 target 并让 Dart 重新注册）。

**判据**
- 20 次 resize 无黑屏超过 1 帧、无泄漏、HUD 仍显示零拷贝；
- DPI 变化后画面清晰且比例正确。

---

### P5b · 稳健性：设备丢失 / 熔断 / 浸泡（0.5–1 轮，可与 P5 并行）

**目的**：零拷贝把“渲染”和“消费”拆到两个 API 之后，失败模式从“返回错误”
变成“驱动复位 / 句柄失效 / 慢泄漏”。这些不会在 happy path 上暴露，但会在
用户机器上变成黑屏或卡死。

**任务**
- [ ] **设备丢失与有界等待**（R9）：`render_frame_external` 内部
      `vkWaitForFences(UINT64_MAX)` 没有上限，TDR / 睡眠唤醒 / RDP 断连后
      会永久挂住 UI 线程；全仓没有 `VK_ERROR_DEVICE_LOST` 分支。改为有界
      等待（例如 1 s）+ 失败即销毁 target / 纹理、重建 context 并重新
      attach；仍失败则回读并计数，把 `device_lost_count` 写进诊断。
- [ ] **运行时熔断**（R13）：现在的回退是“逐次失败才触发”，没有连续失败
      阈值与会话级禁用。定义 present 状态机：连续 N 次失败（建议 3）→
      detach + 本会话禁用零拷贝 + 原因可见；只有明确事件（用户手动重试 /
      重新加载数据集 / 窗口重建）才允许再次尝试。
- [ ] **浸泡与资源账本**（R14）：自动跑 attach / detach / resize 各
      100–500 次，周期性记录 NT 句柄数、`vkAllocMemory` 字节数、Flutter
      纹理注册数；断言无单调增长。挂到 `GS3D_PROBE_VALIDATION=1` 的
      soak 段，开发机与有 GPU 的 CI 都能跑。

**判据**
- 人为触发一次 `VK_ERROR_DEVICE_LOST`（或在探针里注入失败）后，进程不挂、
  自动回到回读、熔断计数 +1；
- 500 次 attach / detach 后句柄数与显存回到基线。

---

### P6 · 截图 / 自动化语义（0.5 轮）

**目的**：零拷贝开启后，截图、PNG、诊断和自动化不能悄悄坏掉。

**任务**
- [ ] 定义语义：零拷贝下 `read_frame_png` / 控制面截图走
      “按需回读外部图像”或“强制渲染一帧 host 帧”，返回真实当前画面。
- [ ] `has_frame_` / `frame_ready` / `readback_bytes_` 的语义按通路区分，
      不再用一个布尔值冒充两条通路。
- [ ] 测试：零拷贝开启时，静止和旋转中分别截图，与回读路径的截图做像素
      对比（允许 GPU 非确定性范围内的差异，或固定相机逐字节）。
- [ ] 保持红线：截图只走控制面 / 引擎，不引入 OS 级截屏。
- [ ] **开关状态必须可核对**（D33）：HUD / 诊断里明确给出
      `present_path=external|readback`、`handle_type`、`attach_ok`、
      `last_present_error`，而不是只有一个环境变量；同时在
      `docs/operations.md` 写清 GS3D_PRESENT_ZEROCOPY 的生效范围
      （Explorer 启动不继承终端环境变量）。

**判据**
- 零拷贝下截图不为空、不为旧帧；自动化 `quit` 后进程干净退出。

---

### P7 · A/B 与默认开关决策（1 轮）

**测量项**
- 原生：`render_frame_external` vs `render_sync + read_frame_rgba`，同机同数据，
  1196×591 / 1M + 瓦片，以及 4K 视口。
- Dart：`renderNextFrame` 总耗时、`markFrame` 往返、解码是否完全消失。
- **UI 线程阻塞**（D31）：`render_frame_external` 内部仍然
  `vkWaitForFences(UINT64_MAX)`，而 Dart 是在 UI isolate 上同步调用它
  （`ui_flutter/lib/src/ffi/gs3d_engine.dart:460`）。所以“零拷贝”省掉的是
  拷贝与解码，**没有省掉 GPU 等待**。必须单独测：GPU 满载时 UI 线程的
  单帧阻塞时长与掉帧，否则会把“GPU 慢”误读成“Dart 慢”。
- 端到端：60 / 120 / 144 Hz 下的实际帧率、掉帧、输入延迟。
- 回归：默认路径的 `frame_ms`、CTest、Flutter 测试。

**决策矩阵**

| 条件 | 动作 |
|---|---|
| 端到端收益 ≥ 1 ms/帧，G1–G7 全过，无残余撕裂 | 考虑默认开启 |
| 收益 0.3–1 ms，或仍有 resize / 撕裂残余风险 | 保持 opt-in，文档写清适用场景 |
| 收益 < 0.3 ms，或默认路径有回归 | 关闭 / 归档，保留代码但默认不启用 |

**说明**：roadmap 的触发门槛是 >4 ms/帧；按当前 1.0 ms 的实测，默认开启
在性能上不成立。若产品目标是 120/144 Hz 或 4K，需重新定义门槛并给出对应
场景的数字。

---

### P8 · 文档 / 发布 / 清理（0.5 轮）

**任务**
- [ ] `docs/plan/performance-roadmap.md` P4：链接本计划，更新状态、数字、
      仍未验证项；删除“每帧仍多一次主机拷贝”等已被推翻的表述。
- [ ] `docs/workbench-performance.md`：把“还没做的 Windows 零拷贝”改成
      当前状态 + 实测数字 + 宿主半段结论。
- [ ] `docs/operations.md`：环境变量、验证脚本、故障排查
      （黑屏 / 撕裂 / 停在第一帧 / 回退）、进程清理。
- [ ] `docs/architecture.md`：补一张“回读通路 vs 外部纹理通路”的逐帧图。
- [ ] `CHANGELOG.md`：按现有格式补条目。
- [x] `scripts/verify_zero_copy_present.ps1`：**先修判据本身**（D23）——
      以探针**退出码**为准（任何 `[FAIL]` 或非零退出即红）、`finally` 恢复
      `$env:PATH` / `GS3D_SHADER_DIR`、收尾检查 `gs3d_ffi_probe` 与
      `GeoScatter3D-Workbench` 残留进程；新增 `-Validation`（校验层 120 帧 +
      未登记 VUID 判红，当前唯一登记例外是 D37）。同时修掉一个**假绿来源**：
      探针原先用 Runner 目录里 staged 的旧 DLL，导致刚修好的 D2 会在验证时
      再次以 `0xC0000409` 复现——现在优先使用刚构建的 DLL。
      `-Launch` 已明确标注为人工步骤，保持现状即可。
      修完再把 consumer probe 纳入自动判定。
- [ ] **把宿主半段做成可合入的自动门禁**（R10）：现在 consumer probe 只是
      开发机命令行。改成以**退出码 + 像素哈希**判定的 present gate，有 GPU
      的机器 / CI 自动跑，CPU-only 环境明确 SKIP（不是假绿）；engine 半段
      与 host 半段各一条命令。
- [ ] **固定 Flutter 引擎 revision 与 ABI 前提**（R15）：在文档与脚本里写死
      本方案验证过的 engine revision / runner DLL 组合；enable 前探测所需
      导出符号（`FlutterDesktopTextureRegistrar*` /
      `kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle`），缺失即回读并给
      明确诊断，不要在缺符号时崩溃或静默。
- [ ] **支持矩阵与不支持时的可见行为**（R16）：列出已验证的 GPU / 驱动 /
      Windows 版本；写明最低配置；说明“用户请求零拷贝但平台不支持”时是
      **明确提示 + 回读**，而不是无提示地退回。
- [ ] 收尾：`git status` 干净；`Get-Process -Name GeoScatter3D` 为空；
      `main` 与 `origin/main` 同步。

**判据**
- 文档与代码一致；没有“未验证却写成已验证”的句子；
- 全部门禁绿。

---

## 七、每轮固定交付物

任何一轮结束必须同时满足：

1. **数字**：改前 / 改后至少一组配对测量（同机、同数据、同口径）；
2. **正确性**：逐位 / 逐字节 / 像素哈希 / 断言之一；
3. **门禁**：CTest（当前 55，2026-12-16 起）+ Flutter 测试（409）+
   `check_include_deps.py` + `check_engineering_guardrails.py` 全绿
   （跑 CTest 前先把 `TMP`/`TEMP` 指到工作区内，原因见 2.3 末尾）；
4. **回退**：默认路径零行为变化；失败能回到回读；
5. **干净**：无残留进程、无脏工作区、文档已更新；
6. **验证本身可信**：验证脚本以**进程退出码**为准（不是 grep 某一行），
   `finally` 恢复 `$env:PATH`，收尾 `Get-Process -Name GeoScatter3D` 为空
   ——见 D23。一条会假绿的判据等于没有判据。

---

## 八、明确不做

| 项 | 理由 |
|---|---|
| 在没有 G2 / G3 证据前默认开启 | 失败形态是黑屏 / 撕裂 / 红蓝对调，不是可安静降级的错误 |
| 盲目接 `VK_KHR_win32_keyed_mutex` | 消费侧不 acquire 就没有意义，可能引入额外卡顿 |
| 多窗口 / 多视图零拷贝 | 当前纹理尺寸 / 句柄与单一视口绑定，属独立工程 |
| 8K / 多 GPU / 跨适配器 | 先保证单 GPU 单视口正确 |
| 改回读通路来“顺便优化” | 零拷贝是可选叠加层，不能动摇默认路径 |
| OS 级桌面 / 窗口截屏 | 违反项目红线；截图只走控制面 / 引擎 |

---

## 九、需要用户决策 / 配合的岔路

| 岔路 | 影响 |
|---|---|
| **有没有带显示器的 Windows 机器跑 `-Launch`？** | 决定 P3 是“实测”还是“如实记录未验证”；这是当前唯一的人眼环节 |
| **目标刷新率 / 分辨率？** | 决定 P7 的门槛与是否值得继续投入（60 Hz 收益约 1 ms；120/144 Hz 或 4K 才有明显价值） |
| **是否接受“保持 opt-in”作为最终形态？** | 若不接受，需要默认开启的验收标准与发布策略 |
| **有没有双显卡笔记本可测？** | 决定适配器 LUID 校验是“实测”还是“代码防御” |
| **窗口 resize 是否必须保持零拷贝？** | 决定 P5 是“必须实现重建”还是“允许 fallback 回读” |

---

## 十、建议的第一批动作（按顺序）

1. 跑 `scripts/verify_zero_copy_present.ps1`，确认 HEAD c9ea45b 的引擎半段数字
   （同时先修脚本判据：退出码 + 进程善后，见 D23）；
2. 修 P1.0 的生命周期缺陷（`external_target_.destroy()` + `create()` 设备
   一致性），并补一条 create→enable→destroy→create 的 C++ 用例——**这是
   后面所有验证的地基**；
3. 给探针加 `GS3D_PROBE_VALIDATION=1`，让“无 VUID”这条判据真的能跑；
4. 修 P1 的三条状态缺陷（首帧资源、通路切换强制帧、`has_frame_` 语义），
   并把直渲像素比对改成“先零拷贝、后回读”的独立 engine 用例；
5. 写 consumer probe，回答“NT / KMT 句柄哪种能被 D3D11 打开 + 通道顺序”；
6. 再做 GUI 首验（含关闭期析构顺序修复）；
7. GUI 过了再谈 resize、同步（GENERAL + 队列族释放）、默认开关。

**不要先做 P4/P5/P7 的任何优化或默认开关改动**——在 P1/P2 的证据出来之前，
那些工作都可能建立在错误的前提上。
