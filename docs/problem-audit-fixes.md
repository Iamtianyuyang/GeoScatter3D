# 问题清单集中修复记录（2026-10-28）

> 输入：[`problem-audit-2026-10-27.md`](problem-audit-2026-10-27.md)（外部审查产出的 7 项清单）。
> 本页是**处置真相**：每项是否成立、根因、常驻机器判据在哪、负例是否真红、设备上验到什么、
> 以及清单描述与实测不符的地方。规矩：**没有"看着对了"这一说**，每条都要有会红的判据。
> 状态：七项全部核实为真并全部修复；`ctest` 35/35、两道护栏 OK、`dart analyze` 无问题；
> 唯一未完成项是 **4 张像素基线等用户裁决**（见 §4）。

## 1. 逐项账目

| # | 清单条目 | 核实 | 根因（实测） | 常驻判据 | 负例 | 设备/真机 |
|---|---|---|---|---|---|---|
| 1 | 后台 Surface 清理销毁重建所需对象 | **成立，且比描述更绝对** | `detachPresentSurface()` 把 `presentProducer` 置空 + `presentEngine` 清零，使 `onSurfaceCreated` 守卫 `presentProducer === producer && presentEngine != 0L` **永假** → 前台恢复永远不重挂 | `audit_repro_surface_label_test.dart` 4 条（失效退回回读 / 失效**不得** detach / restored 重挂一次且仅一次 / 带 id 认领不重挂）+ `PresentSurfaceStateMachineTest` 2 条 | 不订阅事件→3 红；失效路径也 detach→1 红；restored 不重置尺寸→1 红；Kotlin「失效即清空」→JVM 红 | **两台 AVD 实测闭环**：HOME→`Surface 暂时失效，已退回 RGBA 回读`；回前台→重新接管；5 次循环 1:1 |
| 2 | attach 在途时 shutdown 提前释放引擎 | **成立** | `_tryAttachPresent` 在 `await attach` 返回后走 `if (_disposed \|\| id == null) return;`，新建纹理既不记录也不解绑；`shutdown` 只按已记录的 `_textureId` 决定 detach | 同上「attach 在途时 shutdown：完成后必须解绑，且不得提前释放引擎」（假通道 `Completer` 确定性卡住窗口） | 在途 attach 完成后不解绑 → 该判据红 | **真机无法稳定注入**（窗口仅几毫秒），如实记为未做设备验证 |
| 3 | 纹理 resize 失败被当作已完成 | **成立，两侧同构**（清单只写了 Dart） | Kotlin `resizePresentSurface` 在 `nativeAttachSurface` 返回码检查**之前**写 `presentWidth/Height`；Dart `_resizePresentSurface` 在 `await` 之前写 `_presentWidth/Height` 且 `catch` 只打日志 → 同尺寸命中"提前成功"分支，永不重试 | 「resize 失败后同尺寸必须能重试」+「连续失败到上限必须退回回读并正经 detach」+ `isSameSize` 必须要求 `surfaceValid`（JVM） | await 前提交尺寸→2 红；`isSameSize` 去掉 `surfaceValid`→JVM 红 | 旋转实测：`2400x1017` → `1080x2337` 两次真实 attach，0 条 `attach_failed/尺寸更新失败`。**失败注入做不到**：需产品级调试开关，未擅自加 |
| 4 | 数据集文件名提取替换了空字符串 | **成立，且后果比描述严重** | `replaceAll(r'', '/')` 是**空模式**，实测在**每个字符之间**插入 `/`（`C:\data\demo.gs3d` → `/C/:/\/d/a/t/a/…`）→ 末尾必是 `/` → 名字为空 → 回退返回**整条原始路径**：每个标签都在显示完整路径。本意几乎肯定是 `r'\'`，而 `r'\'` 在 Dart 里是**未终止字符串**（编译不过），大概因此被"改成能编译" | `dataset_label_test.dart` 12 条表格（Windows/POSIX/混用分隔符/中文与空格/UNC/多点号/无分隔符/空串/尾分隔符/根路径 + 结果不得含分隔符与盘符冒号） | 字符类改回空模式 → **12 条全红** | 真引擎无关（纯 Dart）；16 项金样不受影响（金样名是替身固定串） |
| 5 | 外部控制面换数据集后标签滞后 | **成立 + 清单没写到的更严重形态** | `_datasetPath` 只在本 Dart `invoke` 带回 `state.path` 时更新；**并且** `datasetLabel` 读的 `diagnostics['has_dataset']` 在真引擎 C-ABI 快照里**从来不存在**（它只发 `ready`）→ "未加载"分支从未生效，`dataset.unload` 后界面继续显示被卸载数据集的名字 | 三层：`datasetLabel` 3 条（A→B 跟随 / 叫不出名字降级为未知 / 卸载回"未加载"）、`EngineHostTests` 真机 19 断言（含 `dataset_display_name() != "source.gs3d"` 的 bundle 退化守卫）、`engine_test` 真引擎 E2E（C-ABI 快照必须同时有 `ready` 与 `has_dataset` + kind 转移） | 标签退回"缓存路径优先" → 2 红；装旧 DLL → 真引擎 E2E 红（实测到过） | 语义树取证 `就绪` / `零拷贝纹理`（非 OS 截屏） |
| 6 | 拾取标记不短暂消失、原位不重播 | **成立** | `Tween(begin:0,end:1)` 的进度被直接当不透明度 → 实测 ~70ms 到 1.0 后**永久停留**；key 只编坐标 → 原位重复命中不重播；相机/数据集变化后旧屏幕位置继续冒充命中点 | `audit_repro_pick_marker_test.dart` 5 条（淡出后不残留 / 原位重播 / 相机交互后失效且**保留**世界坐标读数 / 身份变化走同入口 / `pickMarkerOpacity` 两端为 0 峰值为 1） | 不透明度改回 `value` → 红；key 去序号 → 红；删 `invalidatePickMarker()` → 红 | ⚠ 4 张金样变红，**等用户裁决**（见 §4） |
| 7 | 控制面测试 socket 失败路径泄漏句柄 | **成立** | `if (!socket)` 对 Windows `INVALID_SOCKET`（`(UINT_PTR)~0`）**永假**；`connect` 失败直接 return 不 `closesocket` | 运行时：400 次失败 connect 后 `GetProcessHandleCount` 增量 < 50（修复前实测 **delta = 400**）；静态：`check_socket_helper_guard` 剥注释后定位 **connect 失败分支**，要求不用 `!socket`、用哨兵值、分支内关闭、分支内留系统错误码 | 三条负例各 VIOLATION；另有两条**判据自身缺陷**被负例逼出（见 §3） | n/a |

## 2. 与清单描述不符之处（实测修正，已全部回写）

| 项 | 清单说法 | 实测 |
|---|---|---|
| 4 | "空字符串替换会在字符串**边界**插入分隔符" | 在**每个字符之间**插入 → 必然回退成整条原始路径，标签**从未**显示过文件名 |
| 1 | 只说"onSurfaceCreated 有条件才重挂" | 根因是清理**自己销毁了自己的恢复条件**（置空 + 清零），是必然失败而非偶发时序 |
| 3 | 主要描述 Dart 侧 | Kotlin 侧同构成立且是**主因**（Kotlin 先提交尺寸，Dart 的 `unchanged` 只是跟着失效） |
| 5 | "画面和数据集名称可能不一致" | 确定性发生；且 `has_dataset` 键在真快照里根本不存在 → 卸载后也显示旧名（清单未覆盖） |
| 6 | 淡入到 1 后保持 | 成立；实测 `motion.flash` ≈ **70ms**（稿上写 150-220ms） |
| 7 | "不等于产品控制面连接缺陷" | 同意。本机 `GeoScatter3D.ControlPlane` 一直通过 |
| 环境 1/2/3 | TEMP 拒绝访问、`WinError 10013`、`flutter test` 无输出 | 本机**全不复现**：干净环境下 ctest 全绿、控制面用例通过、flutter test 正常输出。`10013` 与"refused connect 要 2000ms"是审查环境限制（本机 loopback 拒绝走防火墙重试，改用端口 0 的 `WSAEADDRNOTAVAIL` 0.1ms 同路径） |

## 3. 本轮我自己犯的、值得写下来的错

1. **用 `git checkout --` 恢复负例，滚掉了未提交的修复**（第 4 项那次），只能重施一遍。
   纪律改为：**先提交 / 先做 tmp 备份，再注入**；恢复一律用内存备份逐字节写回并校验一致。
2. **把"仪表没生效"当成产品结论**：`refresh()` 空转 32 帧却从未刷新诊断快照
   （`FakeEngine.readFrame()` 无 `render` 钩子返回 null → `_frameNumber` 不增 → `%30` 不触发）。
   现在 `refresh()` 末尾带**仪表自检**断言：快照没真的刷新就先炸。同类：`FakeViewport` 默认
   不算命中、`TweenAnimationBuilder` 建出来那一帧值为 begin=0、BACK 之后 App 已不在前台
   所以"旋转无 attach"是无效数据（重跑才拿到真数据）。
3. **判据在负例下不红 = 判据本身有缺陷**，共抓到三次：`restored` 里的尺寸重置无人覆盖
   （补"接管失败后无前置 lost 也要救回"）；守卫只查"函数体里出现过变量名"被成功路径满足；
   守卫把分支截到函数尾同样漏。两轮修完负例才真红。
4. **注释写错也要认**：我曾断言"`shutdown` 不让出微任务就看不到 detach"，负例实测为否
   （async 函数体在首个 await 前同步执行），注释已按实测改正。
5. **未登记就改了实现范围之外**：无。相邻发现一律登记（X-101~X-108 保持不动、
   jniLibs so 陈旧与"成功路径 socket 也从不关"都只记录不顺手改）。

## 4. 等用户裁决的两件事

**(A) 4 张像素基线（阻塞 task-5 收口）**。第 6 项把标记改成"一闪而过"，而拾取类金样是在
**驻留态**下采集的 —— 基线里固化着这个缺陷本身。差异已量化（`tmp/surface-audit/golden-diff-marker-3scenes.png`，6× 放大 + 差异掩膜）：

- `03-narrow-dark-analysis` / `07-wide-dark-analysis`：521 / 507 个像素差 >16，变化区落在拾取点
  ±40px 内（07 处基线均色 `[22,73,105]` → 新图 `[27,88,125]`，即标记环消失露出下面的点云）
- `04-phone-light-analysis`：25×29px = 标记直径（`controlButtonSize×0.6`），580 像素全在拾取点±40px
- `10-phone-dark-analysis-collapsed`：拾取点两图**逐像素相同**，全图仅 1372 个像素 **±1**、
  散布 121×135 区域；连跑两轮 testImage md5 相同 → **确定性**合成位移（标记层不透明度归 0
  后玻璃层采样变化），肉眼不可见

我**没有**重新生成任何基线。选项：A) 重生成这 4 张（承现金样固化了缺陷，采用设计稿"短暂显现"）；
B) 保留常驻外观（终点 opacity=1），只保留"相机/数据集变化即失效"——3 张可见差异恢复绿，
但与设计稿 §4 及第一条判据冲突，需改判据；C) 其它语义（需重新对稿）。

**(B) Android `jniLibs` 里两颗 so 都是上月产物**：`arm64-v8a` 09-13、`x86_64` 09-12 且
**缺 `gs3d_engine_load_synthetic`** —— 本月全部原生改动都没进 Android 包，x86_64 直接在
模拟器上报"Vulkan 渲染引擎启动失败 / undefined symbol"。我用 NDK 28.2 重建 x86_64
（93/93 链接，新符号与四个 JNI 导出齐全）临时替换跑完设备测试，测完**逐字节还原**。
是否把两颗 so 重建到最新并入库（以及 `build_android_*.ps1` 是否该自动重建），请你定。

## 5. 判据索引（改坏即红，都在这里）

| 层 | 位置 | 覆盖 |
|---|---|---|
| Dart 行为 | `ui_flutter/test/audit_repro_surface_label_test.dart`（13 条） | 清单 1/2/3/5 全部失效模式 + 认领路径 |
| Dart 行为 | `ui_flutter/test/audit_repro_pick_marker_test.dart`（5 条） | 清单 6 淡出 / 重播 / 失效 / 曲线端点 |
| Dart 纯函数 | `ui_flutter/test/dataset_label_test.dart`（12 条） | 清单 4 文件名与边界 |
| Dart 仪表自检 | `ui_flutter/test/audit_surface_lifecycle_test.dart`（9 条） | 有序流水本身可信（漏事件/错序即红），四场景轨迹存档 |
| 静态守卫 | `ui_flutter/test/render_timing_contract_test.dart` | 时序契约不许被删弱 |
| 真引擎 | `ui_flutter/test/engine_test.dart`（E2E） | C-ABI 快照身份键与 kind 转移（装旧 DLL 即红） |
| C++ 内核 | `native/tests/EngineHostTests.cpp` | `dataset_leaf_name` 与四类身份转移（真机 19 断言） |
| C++ 测试辅助 | `native/tests/ControlPlaneTests.cpp` | 400 次失败 connect 的句柄增量 |
| 静态守卫 | `scripts/check_engineering_guardrails.py::check_socket_helper_guard` | socket 失败路径四条形状 |
| JVM | `PresentSurfaceStateMachineTest.kt`（7 条） | 失效≠释放、成功才提交、释放交还所有权、非法登记拒绝 |

## 6. 提交序列

`5690f7d`（复现先行）→ `aa88cd3`（测试地基）→ `3d23e08`（第 4 项）→ `a43d5de`（第 5 项 + 原生身份）
→ `b15a5f2`（第 6 项，金样待定）→ `7d3b6c8`（第 1/2/3 项 Dart 侧）→ `3292e91`（第 1/2/3 项 Kotlin 侧）
→ `1d476b3`（第 7 项 + 静态守卫）→ `365d91f`（认领纹理 id，设备实测驱动）。
