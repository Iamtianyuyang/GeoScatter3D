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
| G1 | 百万点 CSV 打开 | ≤ 80 ms（现状 91–113） |
| G2 | 百万点 GS3D 打开 P95 | ≤ 250 ms（旧报告 383） |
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

**问题**：本会话的测量散在 `tmp/*.cpp` 和回忆里，下一轮无法直接对照。

**动作**
1. 把 `tmp/perf_probe.cpp` / `tmp/load_probe.cpp` / `tmp/csv_bench.cpp` 提升成 `tools/` 下的正式目标（`gs3d_csv_bench`、`gs3d_load_probe`），与 `gs3d_ffi_probe` 同级。
2. 新增 `scripts/bench_all.ps1`：一条命令跑完全部基准，输出 `tmp/perf-baseline-<date>.json`。
3. 在 `docs/workbench-performance.md` 记录基线 JSON 的路径与 SHA-256。

**判据**：干净克隆后，一条命令能复现上面「一、当前基线」的全部数字。

**风险**：低。纯工具化，不改生产代码。

---

## P1 · LOD 建链 47 ms（约 2 轮）

**现状**：`decimate` 22.7 ms（每点 16 ns）+ `dedupe` 19.4 ms（每点 44 ns）+ 间距 1.7 ms。
两者都是哈希探测密集型，`tests/LodBuilderTests.cpp` 的**输出指纹**钉住了每层点数、体素边长与坐标位模式。

**已排除**：交错槽位（16B vs 12B）实测**更慢**（51.1 → 58.0 ms），因为表变大 33%。已回退。

**候选方向**（按风险从低到高）

1. **跨层复用缓冲**（低风险）
   `decimate_voxel` 每层都重新分配 `accumulators`（16 MB）+ 哈希表（8 MB）。层 2 的输入只有层 1 的 1/4，却仍按输入规模分配。改成复用上一层的缓冲区（`clear()` 而非析构）可省首次触页。
   预期：−3～5 ms。
2. **`dedupe_min_distance` 的 8 次探测**（中风险）
   当前每点查 2×2×2 个超级格。可以先用一个**粗粒度位图**（每层一个 bit-per-supercell 的占用图）快速排除不可能命中的格——不改判定，只少查表。
   预期：−4～6 ms。
3. **并行化层内降采样**（高风险，**默认不做**）
   输出顺序必须是「首次出现的键按输入顺序领号」，并行会破坏可复现性。除非能证明某种确定性归约等价，否则不碰。

**判据**
- 单线程 `lod_build_ms` 从 47 ms 降到 ≤ 40 ms；
- `LodBuilderTests` 的**绝对指纹**（点数 / voxel_size / FNV 哈希）逐位不变；
- 全量 CTest 绿。

**回退**：每项独立提交，指纹测试即是回退判据。

---

## P2 · GS3D 打开 P95 尾部（约 2 轮）

**问题**：旧报告里 GS3D 打开中位数 195 ms、**P95 383 ms**，乱序数据 187 / **267 ms**。中位数改善 3.5–9%，但 P95 明显变差，**至今没有定位**。尾部延迟（偶发 400 ms 卡顿）对体验的伤害大于中位数。

**假设**（待证）
- H1：瓦片/层级首次上传的显存分配抖动；
- H2：`PointBlockIndex` 的页表构建在乱序输入下触发大量缺页；
- H3：操作系统文件缓存冷启动（首次读 vs 后续读）。

**动作**
1. 在 `gs3d_ffi_probe` 里加「打开 N 次并记录每次耗时」的模式，先确认 P95 是否可复现。
2. 若可复现：用 `GS3D_LOD_TRACE` + 分段 Stopwatch 切开（读文件 / 建链 / 上传 / 索引）。
3. 按证据修，不按猜测修。

**判据**：P95 ≤ 250 ms，且中位数不回退。

**风险**：中。可能需要动显存分配策略。**若三轮内无法定位，如实记录并关闭该项**，不无限期挂着。

---

## P3 · Dart 每帧成本（约 1 轮）

**问题**：原生侧 0.606 ms 已测，但 Dart 侧每帧还要 `decodeImageFromPixels`（2.8 MB）+ `RawImage` 合成。**这一半从未被测量**，而它可能是零拷贝真正的收益来源。

**动作**
1. 在 `geoscatter3d_service.dart` 的 `_telemetry.onFramePublished` 里增加「解码耗时」分段计时（`Stopwatch` 包住 `readFrame()` 到 `ui.Image` 就绪）。
2. 通过控制面 `diagnostics.get` 暴露该字段。
3. 用 `scripts/verify_camera_inertia.ps1` 的同类驱动方式跑 240 帧，取中位数 / P95。

**判据**：拿到一个确定的毫秒数，写进性能文档。

**为什么排在这里**：它决定 P4 到底值不值得做。**没有这个数字，零拷贝就是凭感觉投入。**

---

## P4 · Windows 零拷贝呈现（条件触发，约 3 轮）

**触发条件**：P3 证明「原生 + Dart 解码」合计 > 4 ms/帧（即 > 24% 的 60 Hz 预算）。

**若未触发**：不做。理由已写在 `docs/workbench-performance.md`——当前每帧 0.6 ms，收益上限 3.6%，不值得 800 行无法用眼睛验证的跨 API interop。

**若触发**，按可回退方式推进：

1. **能力门禁**（已完成）：`gs3d_engine_present_capabilities` 确认本机 `d3d11_import_supported: true`。
2. **开关**：`GS3D_PRESENT_ZEROCOPY=1` 才启用，默认走现有回读通路。任何一步失败自动退回。
3. **实现**：D3D11 共享纹理（`SHARED_KEYEDMUTEX`）→ `VK_KHR_external_memory_win32` 导入 → `VK_KHR_win32_keyed_mutex` 同步 → `FlutterDesktopTextureRegistrarRegisterExternalTexture`。
4. **判据**：同场景下每帧成本下降 ≥ 60%，且截图哈希与回读通路**逐像素一致**。

**风险**：高。跨 API 同步极易出撕裂/死锁，且我无法用眼睛验证。**必须**保留回读通路作为默认。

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
