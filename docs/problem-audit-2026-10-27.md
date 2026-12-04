# GeoScatter3D 问题清单（2026-10-27）

> **2026-10-28 处置回写（本轮集中修复）**：下列 7 项**全部核实为真并已全部修复**，
> 其中第 1/3/4/5 项的实际后果比本页描述更严重（逐项实测结论、常驻判据、负例与设备证据见
> [`problem-audit-fixes.md`](problem-audit-fixes.md)）。本页原文不改写，
> 只在每节顶部加一行状态标注；「环境与验证缺口」四项在本机全不复现（见文末「处置结果」）。

| # | 条目 | 状态 | 实测偏差 |
|---|---|---|---|
| 1 | 后台 Surface 清理销毁重建所需对象 | **已修 + 两台 AVD 实测** | 根因是清理**自己置空了 `presentProducer` 并清零 `presentEngine`**，使重挂守卫永假 → 必然失败，非偶发时序 |
| 2 | attach 在途时 shutdown 提前释放引擎 | **已修（假通道判据）** | 成立；真机窗口仅几毫秒无法稳定注入，如实记为未做设备验证 |
| 3 | 纹理 resize 失败被当作已完成 | **已修 + 旋转实测** | **Kotlin 侧同构且是主因**（本页只写了 Dart）；失败注入需产品调试开关，未擅自加 |
| 4 | 数据集文件名提取替换了空字符串 | **已修（12 条表格判据）** | 空模式在**每个字符之间**插入 `/`，导致标签**从未**显示过文件名，一直是整条路径 |
| 5 | 外部控制面换数据集后标签滞后 | **已修（三层判据）** | 确定性发生；且本页未覆盖：**`has_dataset` 键在真引擎 C-ABI 快照里从来不存在**，「未加载」分支从未生效 |
| 6 | 拾取标记不短暂消失、原位不重播 | **已修（5 条判据）** | 成立；实测 `motion.flash` ≈ 70ms 而非 150-220ms。⚠ 4 张像素基线固化了驻留态，**等用户裁决** |
| 7 | 控制面测试 socket 泄漏 | **已修（运行时 + 静态守卫）** | 成立；同意「不等于产品控制面缺陷」 |

本清单供集中修复使用。审查覆盖 Flutter 服务、视口、Android Surface 生命周期、控制面测试及本机质量门禁；不是对整个仓库的穷尽审计。未修改产品代码。下列代码问题主要由静态阅读发现，除特别注明外尚未运行针对性复现测试。优先级反映潜在影响，不代表已经在真机重现。

## P1：可能导致失效画面或原生生命周期错误

### 1. 后台 Surface 清理会销毁重建所需的对象

> **状态（10-28）：已修。** 失效与最终释放拆成两个转移（`PresentSurfaceStateMachine`），`onSurfaceCreated` 重挂成功后带 `textureId` 通知 Dart 认领。两台 AVD 实测：HOME → 退回回读，回前台 → 重新接管，5 次循环 1:1 无漏。


- 位置：`ui_flutter/android/app/src/main/kotlin/com/geoscatter3d/ui_flutter/MainActivity.kt:189-199, 291-305`；`ui_flutter/lib/src/ffi/geoscatter3d_service.dart:613-626`。
- 触发：Android 的 `resetInBackground` 触发 `onSurfaceCleanup`。
- 证据：清理回调调用 `detachPresentSurface()`，后者将 `presentProducer` 清空并释放 producer；而 `onSurfaceCreated` 只有在 `presentProducer === producer` 且引擎句柄有效时才重挂。Dart 侧仍保留 `_textureId`，继续按纹理通路请求帧，不会主动转回读或重新 attach。
- 影响：前后台切换后可能继续显示失效纹理或黑屏；具体设备上的回调时序需要真机复现。
- 建议：区分 Surface 暂时失效与最终释放；建立平台到 Dart 的失效/恢复通知或可靠的重新绑定状态机，覆盖后台、恢复和重建失败。

### 2. attach 尚未完成时 shutdown 会提前释放引擎

> **状态（10-28）：已修。** `_attachInFlight` 跟踪在途 attach；`shutdown` 在途时不再释放引擎，改由 continuation 先解绑纹理再释放。代价（平台 future 永不返回则引擎泄漏）已写进注释。判据是假通道 `Completer` 确定性判据，**真机未验证**。


- 位置：`ui_flutter/lib/src/ffi/geoscatter3d_service.dart:358-385, 843-865`；`ui_flutter/android/app/src/main/kotlin/com/geoscatter3d/ui_flutter/MainActivity.kt:177-185, 205, 291-296`。
- 触发：平台异步 `attach` 尚未返回纹理 ID 时关闭服务。
- 证据：`shutdown` 仅以已记录的 `_textureId` 决定是否 detach；此时它仍为 null，便可能释放引擎。attach 完成后 `_disposed` 分支直接返回，没有解除已建立的纹理；平台侧又保存并使用传入的原生引擎句柄。
- 影响：纹理泄漏，以及平台回调或后续清理使用已释放引擎句柄的风险；是否出现崩溃取决于平台消息时序。
- 建议：跟踪正在进行的 attach，关闭时等待其完成并解除绑定，再释放引擎；为延迟完成的 attach 加可控测试。

### 3. 纹理 resize 失败后被当作已完成，后续同尺寸不会重试

> **状态（10-28）：已修（两侧）。** Kotlin 只在 `nativeAttachSurface` 返回 0 之后 `commitResize`；`isSameSize()` 额外要求 `surfaceValid`；Dart 失败时连同引擎视口退回上一确认态，连败 3 次明确退回回读并 detach。旋转实测 `2400x1017 → 1080x2337`，0 条失败痕迹。


- 位置：`ui_flutter/lib/src/ffi/geoscatter3d_service.dart:703-725`；`ui_flutter/android/app/src/main/kotlin/com/geoscatter3d/ui_flutter/MainActivity.kt:249-275`。
- 触发：旋转、分屏或缩放时平台重新附加 Surface 抛错或返回失败。
- 证据：Dart 在 await 之前写入 `_presentWidth/_presentHeight`，失败只打印日志。Kotlin 也在 `nativeAttachSurface` 成功前写入 `presentWidth/presentHeight`，且相同尺寸直接返回成功。Dart 保留纹理 ID，下一次相同尺寸因 `unchanged` 提前返回。
- 影响：失败后状态与实际 Surface/交换链可能不一致，出现旧尺寸、黑边或画面停滞，且同尺寸恢复不自动重试。
- 建议：仅成功后提交尺寸；失败时明确退回回读或标记失效并重试。补充失败后同尺寸重试测试，覆盖 Dart 和 Kotlin 两层。

## P2：显示错误和交互问题

### 4. 数据集文件名提取替换了空字符串

> **状态（10-28）：已修。** 分隔符统一用字符类（同时认 `\` 与 `/`），并补了尾分隔符退回上一段目录名。`baseName` 标 `@visibleForTesting`；`test/dataset_label_test.dart` 12 条表格判据，字符类改回空模式即 12 条全红。


- 位置：`ui_flutter/lib/src/ffi/geoscatter3d_service.dart:260-269, 806-810`。
- 证据：`_baseName` 使用 `path.replaceAll(r'', '/')`，空字符串替换会在字符串边界插入分隔符；最后一个分隔符在末尾，随后回退返回原始路径，而非文件名。
- 影响：数据集标签会暴露完整路径，长路径占用界面空间；Windows 路径也无法正确提取文件名。
- 建议：正确处理 `\\` 和 `/` 两种路径分隔符，并覆盖 Windows、POSIX、尾部斜杠和空字符串的测试。

### 5. 外部控制面更换数据集后，界面可能继续显示旧名称

> **状态（10-28）：已修（按本页建议的第一条）。** 原生一致性快照新增**只读** `dataset_name` / `dataset_kind`（C-ABI 与动作两份快照都发，并补 `has_dataset`），`datasetLabel` 以原生身份为唯一真相，认不出来时显示未知。**额外发现（本页未覆盖）**：真引擎 C-ABI 快照此前只发 `ready`，所以「未加载」分支从未生效，`dataset.unload` 之后界面继续显示被卸载数据集的名字。


- 位置：`ui_flutter/lib/src/ffi/geoscatter3d_service.dart:260-269, 754-758`。
- 触发：先通过 UI 加载数据集 A，再经 TCP/MCP 加载数据集 B；或启动样例后经外部控制面加载数据集。
- 证据：`_datasetPath` 仅在本 Dart `invoke` 收到带 path 的结果时更新，`_bootLoadedSample` 仅在启动时设置；`datasetLabel` 在 `has_dataset` 仍为 true 时优先使用这些缓存。外部动作不会经过该 Dart 调用。
- 影响：画面和数据集名称可能不一致，用户可能误认当前数据来源。
- 建议：让原生一致性快照提供当前数据集身份，并用它更新标签；若无法确认身份，显示未知而不是沿用旧名称。测试 UI 与外部控制面交替加载/卸载。

### 6. 拾取标记不会按注释所述短暂消失，重复命中相同位置也不重播

> **状态（10-28）：已修（语义取本页「动画结束后消失」这一支）。** `pickMarkerOpacity()` 前 35% 淡入、后 65% 淡出；key 改为 `pick_marker_<命中序号>_<x>_<y>`；新增 `invalidatePickMarker()` 只抹屏幕标记、保留世界坐标读数，相机交互与数据集身份变化都会触发。**⚠ 待裁决**：4 张拾取类金样是在驻留态下采集的，即基线固化了这个缺陷本身，我没有擅自重生成基线（量化差异见修复记录 §4）。


- 位置：`ui_flutter/lib/src/widgets/viewport_canvas.dart:411-445`；`ui_flutter/lib/src/ffi/geoscatter3d_service.dart:141-176`。
- 证据：注释要求标记短暂显现，但动画透明度从 0 到 1，结束后保持 1；服务只在另一次拾取或显式 `clearPick` 时清除标记。动画 key 仅取坐标，连续命中相同位置时 key 不变。
- 影响：相机移动后标记仍停留在旧屏幕位置，容易让用户误以为那里仍是命中点；重复点击同位置也缺少预期反馈。
- 建议：明确标记生命周期，按需求在动画结束后消失或随目标重新投影；以命中事件序号而非仅坐标重播动画。

## P3：测试诊断和资源清理

### 7. 控制面测试的 socket 失败路径泄漏句柄

> **状态（10-28）：已修。** 失败路径先记 `g_last_connect_error` 再 `test_socket_close()`；`socket == kTestInvalidSocket` 取代 `if (!socket)`。运行时判据 = 400 次失败 connect 后句柄增量 < 50（修复前实测 delta = 400）；另有 `check_socket_helper_guard` 静态形状守卫（剥注释后只看 connect 失败分支）。


- 位置：`native/tests/ControlPlaneTests.cpp:322-334`。
- 证据：`connect` 失败时直接返回无效值，没有关闭刚创建的 socket；并且 `if (!socket)` 不符合 Windows `INVALID_SOCKET` 的判定方式。
- 影响：失败测试会泄漏句柄，错误环境下重复执行会干扰后续诊断；这项是测试辅助代码的问题，不等于产品控制面连接缺陷。
- 建议：统一使用平台无效句柄常量判断，使用 RAII 或在连接失败时关闭 socket，并保留系统错误码供诊断。

## 环境与验证缺口（不计作产品缺陷）

1. 默认临时目录拒绝访问，首次 CTest 的 `RuntimeLogic` 和 `UserPreferences` 失败；将 `TEMP`/`TMP` 改到仓库 `tmp/` 后两项通过。
2. CTest 的 `ControlPlane` 在连接失败后报告异常退出；独立 Python 回环连接也得到 `WinError 10013`。该环境受限，无法判断正常开发环境中控制面是否通过，也未分析测试进程异常退出的独立根因。
3. `flutter test` 约 20 秒无输出，`flutter --version` 约 10 秒无输出，均被主动中断；Flutter 测试结果未知。Windows Release 打包和真机 E2E 未运行。
4. `python scripts/check_include_deps.py`、`python scripts/check_engineering_guardrails.py` 均为 `OK`。首次 CTest 为 32/35 通过，三个失败如上所述；重跑的两个临时目录相关测试通过，控制面仍因连接失败而失败。
5. 完整 `git status` 无法读取 `third_party/catch2` 子模块的 Git 元数据，忽略子模块后显示原有未跟踪目录 `examples/GeoScatter3D_LiquidGlass/`；不能确认整个工作树 clean。

## 建议的集中修复顺序

先验证并修复 Android Surface 生命周期和异步关闭（1–3），再处理数据集标签与拾取反馈（4–6），最后修复测试辅助代码（7）。在允许本地回环和可写临时目录的正常环境中重跑 Flutter 测试、全部 CTest、两项护栏和 Windows Release 打包；涉及 Surface 的改动另需 Android 前后台切换、旋转、失败注入和关闭时序测试。

## 处置结果（2026-10-28 本机复跑）

1. 默认临时目录：把 `TEMP`/`TMP` 指到仓库 `tmp/` 后全量 ctest 见
   [`problem-audit-fixes.md`](problem-audit-fixes.md) §1；`RuntimeLogic` / `UserPreferences`
   在本机不失败。
2. `ControlPlane` / `WinError 10013`：本机 `GeoScatter3D.ControlPlane` **通过**。
   本页作者遇到的限制在本机表现为另一件事：**loopback 连「没人监听的端口」要 2000ms/次**
   （防火墙/AV 对拒绝做重试），而连端口 0 只 0.1ms 返回 `WSAEADDRNOTAVAIL` —— 第 7 项的
   泄漏用例因此改用端口 0：同一条 connect 失败路径，但不拖死 ctest。
3. `flutter test` / `flutter --version` 无输出：本机不复现。默认 353 通过 / 7 跳过 / 4 失败
   （4 条全是待裁决的像素基线）；`GS3D_ENGINE_E2E=1` 同源。
4. 两项护栏本机均 `result = OK`；Windows Release 打包与真机 E2E 已跑。
5. 工作树：跟踪文件 0 脏。未跟踪只剩 `examples/GeoScatter3D_LiquidGlass/`（用户提供的参考稿）
   与本页；`third_party/catch2` 子模块元数据在本机可读，未复现「无法读取」现象。
