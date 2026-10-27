# 性能判据与基线（唯一真相）

> 本页只回答三件事：**什么算优化成功**、**每条保留的优化由哪个测试长期拦住回归**、
> **哪些路径已被实测否证或属功能语义不可动**。
> 红线（R1–R5）、四道质量门禁与新增控制面动作的做法以 [`AGENTS.md`](../AGENTS.md) 为准；
> 视觉与像素契约以 [`frontend-design-system.md`](frontend-design-system.md) 为准；
> 呈现/回读通路的外部方案调研见 [`donors/render-readback-and-present.md`](donors/render-readback-and-present.md)。
> 本页不重复上述任何规则文本。

## 1. 保留门槛（先说清"值得留下"是什么意思）

- 同一环境、**交错**重复 **≥3 次**，取中位数与极差
  （`spread% = (max−min)/median ×100`）。交错的意思是 A/B/A/B，
  不是"上午测 before、下午测 after"。
- 门槛：运行时中位改善 **≥5%**；内存 / 包体 / 构建时间 **≥3%**。达不到就 `git revert`，
  并把数字写进「不留清单」。**门槛是开工前定的，不是看到结果后调的。**
- 每个保留项必须在仓库里落一条**会失败的**机器判据（基准阈值/结构守卫），
  并先做负例证明它在退化时变红。**只有 tmp 脚本的证据不算判据**（临时产物会被删除）。
- 禁止：为了让阈值通过而放宽断言、删断言、或把 `flutter test`(JIT) 的绝对耗时
  当作发布版(AOT)数字（JIT 下字形还是 1em 方块，宽度类判断一律失真）。

## 2. 仪表：怎么把基线重跑出来（脚本本身是临时产物，方法在这里）

| 量 | 数据源 | 怎么跑 |
|---|---|---|
| 引擎每帧分解 | `GeoScatter3D.RenderThroughput` 打印的 `GS3D_BENCH` 行 | `ctest -R RenderThroughput -V`。行内含 `median_*/min_*`、`start_ms`、`load_ms`、`first_frame_ms`、`skip_eligible`；采样规模用环境变量旋钮：`GS3D_BENCH_WARMUP / FRAMES / POINTS / BUDGET`（**不设时与历史行为逐字一致**） |
| LOD 建链内部拆分 | `GS3D_LOD_TRACE=1` 时打印 `[LOD-TRACE] levels/attempts/decimate_ms/dedupe_ms` | 默认关闭，只多两个 `steady_clock` 读数 |
| 真机启动/载入/RSS | 部署版 Runner + 控制面（`GS3D_CONTROL_PORT=auto`） | 动作参数形状是 `{"action": …, "params": {…}}`；`dataset.load` **要求绝对路径** |
| 静止态浪费 | 同上 | 看 `idle_fps` / `idle_cpu_core_pct` / `idle_readback_mb_s` |
| 构建耗时 | `cmake --build` 墙钟 | 与**基线提交配对交错**，每组 n≥5：本机该指标噪声极差有 50–66%，<3% 的差异不可测 |

三条反复踩到的坑（写在这里，别让下一位重犯）：

1. **`flutter build windows` 会用 `tmp/flutter-native/` 的暂存副本覆盖 Runner 里的
   `gs3d_ffi.dll`**。改过 native 之后必须先重编、构建后**再**拷贝，并核对两份 DLL 的
   md5 一致；否则 A/B 量的其实是旧引擎（本轮两次因此得到假结论）。
2. **`Runner` 不实现 `--input/--bundle`**（那行参数表属于已删除的原生 viewer）。
   真路径只有控制面 `dataset.load {path}` / `dataset.load_synthetic {point_count}`。
   曾用 `--input` 载入百万点文件，回读却是默认 1 万点样例，整组数字是假口径。
3. **静止跳帧会让"没画"伪装成"画得快"**：`EngineHost` 跳过渲染时不刷新
   `last_render_ms`，帧耗时读数保留上一帧的正数。因此基准显式 `set_always_render(true)`
   并断言 `skip_eligible == 0`。

## 3. 判据映射（每条保留的优化由谁长期拦回归）

| 优化 | commit | 机器判据（会失败） | 负例怎么验的 |
|---|---|---|---|
| LOD 抽稀扁平开放寻址表 | `a656176` | `LodBuilderTests`「lod chain output fingerprint is fixed」绝对指纹 + 「decimate_voxel keeps a flat hash table」静态形状守卫（剥注释后禁 `unordered_map/set`，必须有 `slot_index`/`slot_of(`） | 回退实现 → 守卫 4 条断言红 3 条；把 `kMinReadBandwidthGBPerSec` 抬到 40 → 吞吐用例 FAILED |
| ~~引擎静止跳帧（scene epoch, B2）~~ | `ae89c4d` → **已回滚 `88d5e8b`** | 见 §3.2：真机把画面冻在第一帧 | 回滚后改钉的不变量见下 |
| 外部改动必须产生新帧（回滚后的硬不变量） | `88d5e8b` | `RenderThroughputTests`「state changes always produce a new frame」：数据集/相机/点大小/背景四类变更每次都必须推进 frames_rendered | — |
| 引擎静止跳帧（scene epoch） | `ae89c4d` | `RenderThroughputTests`「idle frame skip engages… disarms on change」（画完无变更→可跳；再要帧→帧数不前进；数据集/相机/参数/背景四类变更→立即解除且真出新帧）+ `check_engineering_guardrails.py` 的 `check_scene_epoch_guard`（每个公开可变方法必须 `touch_scene();` 或进带理由的豁免表，双向检查） | 删掉某个 mutator 的 touch → VIOLATION；新增一个未表态的公开可变方法 → VIOLATION |
| 静止停掉 Dart vsync 帧泵 | `7c9445c` | `ui_flutter/test/idle_pump_test.dart`：出帧期必须 `hasScheduledFrame`，停发新帧后必须**不再调度**，停表期间外部新帧要在心跳内被拉回 | `_idleTicksToPause = 9999`（永不停表）→ 按预期原因变红 |
| ~~帧发布 / 状态变更分两条通知通道（F3）~~ | `ae9aa7d` → **已回滚 `1a0a928`** | 回滚后保留的是正确性判据 `action_state_notify_test.dart`（见下） | 见 §3.1 |
| 导出共享行写入器 + 并行分块 | `26cbc71` `4187cf8` | `Gs3dExporterTests`：①导出文本绝对指纹 ②「beats the ostream reference」**同机对照**（200k 点逐字节相同 + ≤参考 70%，该用例天然走并行分支）③「FixedSix rows byte identical to the kernel reference」+ `General ≠ FixedSix` | 实现整体退回 `operator<<` → 比值断言红（字节断言仍绿，因为等价改写本该如此）；把 `%.6f` 偷改成 `%.*g` → 2 条字节断言红 |
| 动作必须刷新界面（F3 回滚后保留的正确性） | `18ef421` `1a0a928` | `action_state_notify_test.dart`：①引擎停发新帧时动作仍必须通知 ②8 次连发动作合并为 1 次通知 | 去掉 `invoke()` 里的 `_notifyStateChanged()` → 两条各按预期原因变红 |
| 删除零调用点 `MetricCard` | `77158c7` | `readout_card_single_source_test.dart`（重解析源码：禁 `hint ?? label` 互斥写法、读数卡只一份、`metric_*` 键契约仍在） | 塞回互斥写法 + 一个重复类 → 红 |

### 4.1 读数诚实性（性能优化不得污染语义）

- **"多久没出帧"是读数的时效依据，不是把 0 重载成两种意思。**
  静止跳帧（B2）之后画面不动时引擎**根本不出帧**，而 fps 估计只在出帧时更新——
  照原样读就会在"一帧都没画"的时候显示"39 fps"（真机实测：帧计数停在 83，
  `fps` 冻结 38.97 达 8 秒）。规则：
  - 引擎 `HeadlessRenderKernel::report_fps(estimated, last_tick, now, window=500ms)`：
    超过一个窗口没有新帧 → 报 **0**；从没出过帧 → 报 **0**。
  - `FrameTelemetry` 记"最近一次确实出帧的证据时刻"：回读通路 = `onFramePublished`，
    零拷贝通路 = **`frame_sequence` 是否推进**；超过两倍窗口 → 报 0。
  - `diagnostics.fps == 0` 在 present 通路**仍表示"本次没给数据"**（既有契约：
    一次空读数不许把 HUD 打回 0）。静止由"证据过期"判定，不由 0 判定。
- 判据与负例见 `EngineHostTests`「reported fps decays to zero…」与
  `frame_telemetry_test`「静止后 fps 必须报 0…」「present 通路用 frame_sequence 判静止…」。

### 3.1 反模式：把"少刷新"当性能优化（本轮真实发生的一次）

F3 曾把每帧 `notifyListeners()` 拆成帧通道 + 节流状态通道，第一轮测得交互态
`cpu/frame +12.2%` 并据此保留。用户随后反馈"界面逻辑非常混乱"——根因正是这次拆分：
`invoke()` 从不通知，此前 UI 刷新**靠"动作必然产生新帧、帧通知顺带刷新"这条隐式依赖**；
静止跳帧之后动作只产生 1 帧、又凑不满节流窗口 → 点了控件读数不动。

补上"动作必须通知"之后重测（8 轮配对交错）：A 中位 17.41ms、B 16.78ms，
**中位改善只有 +3.6%**（配对中位 +4.3%，95%CI 跨 0）→ 低于自定 5% 门槛，**已回滚**（`1a0a928`）。

三条长期规则：
1. **收益必须来自"少做必要的工作"，不能来自"少做必要的通知/正确性工作"。**
   一旦某个优化的收益在补上正确性后蒸发，说明它原本就是在拿正确性换数字。
2. **不依赖隐式副作用刷新界面**：状态变了就通知，连发用微任务合并（既有正确性，又不退回逐次重建）。
3. 端到端判定一律 **≥8 轮配对交错**；本轮 n=3 曾给出假阳性 +18.8%（同一批数据加到 8 轮后是 +12.2%，修正确性后 +3.6%）。


### 3.2 渲染时序类改动：单测通过不算数，必须真机端到端复验（本轮最贵的一课）

B2「无变化就不重画」在引擎侧单测里完全自洽（无变化可跳、四类变更各自解除），
ctest 35/35 也绿，部署版 App 上却把画面**冻在第一帧**：控制面动作全部 `ok=True`、
`state` 回读正确，但 `frames_rendered` 永不前进、PNG 采集恒为同一张。
把停表(B2b)关掉复测现象不变，才定位到 B2 的门控。用户看到的就是"窗口卡死/点了没反应"。

单测为什么拦不住：它自己按自己的节奏 `request_frame()`，
没有复现 App 的真实帧泵（Ticker + 心跳 + `frameSequence` 消费 + 控制面线程并发下发）。
**渲染时序类改动的正确性只存在于交互处，隔离测试天然看不见。**

因此规则：
1. 任何改变"何时出帧/是否出帧"的改动，必须在**部署版 AOT Runner** 上做端到端复验，
   复验内容是"每类变更都产生新帧且画面真的变"（用 `frame.capture_png` 哈希比对），
   而不是只看 `ok`/`state`。
2. 保留的不变量测试是「state changes always produce a new frame (no frozen viewport)」：
   一旦将来再引入跳帧，这条必须仍然为绿。
3. 已知未结：回滚后静止成本比本轮开工基线更差（`idle_cpu 151%` vs 基线 `92.9%`，
   `idle_fps 131` vs `119.9`），原因未查明；仪表会打 WARNING，禁止把这组数字
   当作任何前后对比结论。

### 3.3 已撤回的两条断言（写在这里，防止再被当成事实引用）

- **「控制面动作与渲染不是同一个 kernel 实例」——已否证。** 同一条控制面连接实测：
  `dataset.load_synthetic(1_000_000)` 后 `diagnostics` 报 `source_points=1000000`
  且视口是 App 真实尺寸 1264×681，`dataset.export` 产物头部是 `element vertex 1000000`。
  控制面、诊断、导出、渲染是同一个实例。
- **E-001「load_synthetic 之后导出的是启动默认样例」——已撤回，无法复现。**
  当初那条读数极可能来自上一次运行残留的导出文件或"导出早于载入完成"的竞态；
  探针没检查文件是否为本次新写。**教训：跨动作取证必须删旧产物 + 校验产物 mtime/长度**，
  否则会把陈旧文件当成新结果。
- 仍然成立的两条：**E-002** 同一个"导出"存在两种字节格式（工具带 comment 行、`%g` 9 位、CRLF；
  内核无 comment、fixed 6 位、LF）——两份实现的代码与测试都在，属真实重复且语义分叉；
  **E-003** `native/tools/ui_acceptance.py` 说已废弃协议且全仓库无引用。
- B2 冻结的根因**仍未定位**，但主要假设（双实例）已被上面的实验否证；
  用环境变量重新装上门控后，动作能正常推进帧数（scene 7→8、frames 1→2），
  即该现象目前**不可复现**。在不可复现且无端到端测试保障的前提下，B2 继续留在回滚状态。


## 4. 当前基线（本机：RTX 4070 / Windows / Release AOT，round4 复现值）

| 指标 | 值 | 极差 |
|---|---|---|
| 引擎无头每帧（1280×720，200 帧） | `median_total_ms 0.439`、`min_total_ms 0.411`、`read_gbps 19.95` | 1.37% |
| 静止态（round-5 最终 HEAD） | `idle_fps 0`、`idle_readback 0 MB/s`、`idle_cpu_core_pct 0.0%`，且 `fps` 读数归 0 不冻结 | — |
| 启动 | `Popen→Dart main 1014ms` + `main→首帧 133ms`；`t_first_frame 1110ms` | 4.23% |
| 载入 | `dataset.load_synthetic(1M) 110ms`；`dataset.load` 10M 纯文件 797ms、**bundle 目录 281ms** | 13.6% |
| 导出 1M 点 | ply `110 → 78ms`、csv `125 → 94ms`（同机对照 ratio **0.12**） | <15% |
| 导出 10M 点（真机，376.5MiB） | **1.58–2.33s**（约 190 MiB/s） | — |
| 峰值 RSS | 1M 点 243.6MB；10M 文件 673.5MB | 0.12–0.57% |
| 包体 | `gs3d_ffi.dll` 1.28MB；Runner 目录 62.6MiB | — |
| 增量构建 | 空构建 5.3s；touch 3 个高频 TU 12.9s | 8% / 50–66% |

## 5. 已被实测否证或按红线不动的路径（防止重复劳动）

- **顶点/绘制通路**：`choose_lod_index` 按屏幕投影密度选层，1280×720 下 `drawn` 恒
  ~162k；把预算抬到 4,000,000 仍不变 → 该分辨率下没有可测收益。
- **"每帧成本随源点数上升"**：10M 的 `median_total_ms` 0.438 < 200k 的 0.461 → 噪声。
- **`cache.clear` 773ms**：实现就是 `rebuild_lod_locked()`，语义即"清掉并重建"。
- **`measure.region_stats` 282ms / `decimate_voxel` 并行 / `dedupe_min_distance` 预分桶**：
  并行会改变浮点结合顺序或贪心保留集合 → 改变读数末位或抽稀结果 = **改功能语义**，不做。
  （`dedupe` 尤其注意：同一个半径 r 格内两点欧氏距离可达 r√3 > r，预分桶只留一点是错的。）
- **`pick.point` 47–63ms**：优化前后持平，属拾取通路自身的 GPU 往返。
- **启动 1014ms（Popen→Dart main）**：OS 加载器 + `flutter_windows.dll`(21MB) +
  引擎/isolate 引导；`windows/runner` 是官方模板 + 一个 Job Object，我方可动区间只有 133ms。
- **Windows 零拷贝 present**：`present_surface.dart` 用 `Platform.isAndroid` 门控，
  桌面侧属**跨平台新功能**（无既有通路可测 before/after），不是优化任务。

## 6. 待用户决定的原生事实（按 AGENTS §4 只登记不擅改）

- **E-001 合成数据集不会成为导出对象**：`dataset.load_synthetic(1_000_000)` 后
  `diagnostics.lod.source_points = 1,000,000`，但 `dataset.export` 产物头是
  `element vertex 10000` —— 内核 `dataset_` 在合成路径未更新，导出的是启动默认样例。
  影响面：Agent/MCP 用合成数据做验证时，"导出的数据"与"看到的数据"不是同一份。
- **E-002 同一个"导出"存在两种字节格式**：工具路径带 `comment Exported by GeoScatter3D`、
  `%g` 9 位有效、text 模式 CRLF；内核路径无 comment、fixed 6 位小数、binary LF。
  本轮只共享了行写入器（记法用 `Gs3dExportNotation` 显式建模），**没有统一格式**——
  统一会改变导出字节，属产品决定。
- **E-003 死工具说旧协议**：`native/tools/ui_acceptance.py` 调用
  `ping/list_components/get_state/toggle`，而现行面是 `actions.list` / `actions.invoke`；
  全仓库除它自己无人引用。删除属工具去留决定。

## 7. 复现命令速查

```powershell
ctest --test-dir tmp/build-win -C Release -R "RenderThroughput|LodBuilder|Gs3dExporter" -V
python scripts/check_engineering_guardrails.py            # 含 scene epoch 守卫
cd ui_flutter
dart test 2>$null; flutter test test/idle_pump_test.dart test/frame_notify_scoping_test.dart test/readout_card_single_source_test.dart
GS3D_ENGINE_E2E=1 flutter test
```
