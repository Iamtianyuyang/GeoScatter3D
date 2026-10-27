# 前端逐控件点击测试（穷尽审计）

> 状态：**当前有效**。方法、判据、缺陷账目与越界待决项都以本页为准。
> 关联：[frontend-design-system.md](frontend-design-system.md)、
> [performance-criteria.md](performance-criteria.md)、[architecture-target.md](architecture-target.md)

## 1. 为什么"每个按钮都点"要先做枚举器

"每个按钮"如果由我手写清单定义，那这份清单本身就是失效点——本轮要查的恰恰是
"我以为覆盖全了，实际漏在接缝处"。所以覆盖的**唯一**定义是
**运行时从 widget 树枚举出的全部可交互元素**（`test/support/interaction_enumerator.dart`），
按「控件类型 + 回调非空」结构化匹配，新增按钮不改枚举器也会被抓到。

四道穷尽性证明（`test/interaction_inventory_test.dart`）：

| 判据 | 内容 |
|---|---|
| 主题不变性 | 同断点明暗两套主题的控件集合必须完全相同 |
| 断点差异白名单 | 宽屏只允许多 `rail_*`，窄屏只允许多 `nav_*` + `region_toggle`，其余差异必须逐条解释 |
| 不可寻址 = 0 | 每个控件都必须有可定位地址（没有 key 就等于"无法证明真点到了它"） |
| 地址歧义 = 0 | 同一快照里一个 key 不得被两个控件声称 |

外加**双向差集**：46 个静态回调赋值点全部可解释（`R1` key 直接对齐 /
`R1` 插值前缀 / `R5` 模板 key / `R3` 实现体转发 / `R2` 同控件附加回调），
未解释 0；运行时 62 个元素全部能追溯到源码回调，无来源 0。

结论：**button 52 / field 8 / gesture-surface 1 / scroll-listener 1 = 62**，
开 `--dart-define=GS3D_DEBUG_CONTROLS=true` 再 +2（`camera_zoom_in/out`，编译期门控）。

## 2. 覆盖账目（宽屏暗色全量必点）

`test/interaction_click_coverage_test.dart`：**每个控件一个独立 `testWidgets`**，
新起现场 → 按清单记录的展开状态回放 → 命中测试确认后按**元素自己的框**驱动 →
记录「动作名+参数 / 回读 state / UI 变化」三元组。

判定分布：`ok-action+ui 30 / ok-ui-only 26 / ok-action-camera-deferred 2`，
`no-effect = drive-error = missing = 0`。
硬断言：处理数 == 清单数，且 `no-effect / drive-error / missing-after-replay /
exception / ok-action-no-ui` 必须全空。

**为什么必须"每控件一个用例"**：实测在同一个 `testWidgets` 里第二次 `pumpWidget`
之后，chrome 上的按钮点了全部不生效（探针证据：首次 pump 时 `camera_reset`
发出 `camera.reset`，第二次 pump 后同控件同坐标 0 调用）。共享现场测出来的
"点击无反应"是假的——会把仪表问题报成产品缺陷。

### 2.1 表单提交的正常路径（`interaction_form_flow_test.dart`）

覆盖账目里 6 个提交按钮判成 `ok-ui-only`，原因是**字段空着被本地校验拦下**——这是正确
行为，但"填了合法值 → 真的发出动作、而且发的是我填的那个值"这条路就没被走过。补了 8 条
场景（每场景一个独立用例，现场一律取清单里该元素首次出现的状态回放，不另写一套展开逻辑）：

| 按钮 | 填什么 | 断言 |
|---|---|---|
| `btn_导出 PLY` / `btn_导出 CSV` | `path_field` | 发出 `dataset.export`，且 `path` **以我填的文件名结尾** |
| `btn_打开数据` | `path_field` | 发出 `dataset.load` 且路径透传（此前我误以为它只是定位） |
| `btn_应用预算` | `budget_field=250000` | 发出 `dataset.set_point_budget`，`max_points == 250000` |
| `btn_应用` | 裁切下界 10 / 上界 90 | 发出 `render.set_value_clip`，`min==10 && max==90`（顺序不反） |
| `btn_统计该区域` | 区域四界 | `min_x/max_x/min_y/max_y` **逐一等于我填的值** |
| 反例守卫 | 下界 90 > 上界 10 / 区域四界倒置 | **不许发出请求**，且必须留下可读的校验文案 |

负例：拆掉裁切的 `min >= max` 守卫 → 守卫测试按预期变红
（`Expected: empty  Actual: [ActionCall]`）。

## 3. 真引擎动作往返

`tmp/click-audit/engine_roundtrip.py`（收口前产出 `engine-roundtrip.md`）：
25 项动作逐项查四件事——成功语义、`diagnostics` 回读是否等于提交值、
画面哈希是否按预期变/不变、非法参数被拒后**状态必须不变**（禁止静默夹取）。

结果：**20/25 PASS**，1 项真缺陷（X-101），4 条实证注记；
非法参数 18/22 PASS，4 条发现（X-102/103/104）。

采样证据链本身先被验真（`capture_truth.py`）：零动作连采 5 次哈希一致（PNG 稳定）、
改背景色必变（正对照）——否则"哈希不变"毫无意义。

## 3.1 三类失效的常驻测试（task-6）

| 失效类 | 常驻测试 | 模式 |
|---|---|---|
| 点击无反应 | `interaction_click_coverage_test.dart` 的闭合硬断言（`no-effect`/`drive-error`/`missing-after-replay`/`exception`/`ok-action-no-ui` 必须全空） | 默认可跑 |
| 状态不刷新 | `action_state_notify_test.dart`（动作后必须通知界面，微任务合并） | 默认可跑 |
| 画面不更新 | `frame_freshness_test.dart`：12+ 类变更逐帧比对**必须不同**；3 类只读动作**必须逐字节相同**；`requestFrame()` 后 `frameSequence` 必须推进 | `GS3D_ENGINE_E2E=1`（跳过原因写在用例名里） |
| 契约被删弱 | `render_timing_contract_test.dart`：文件存在性 + 双向性 + 覆盖面计数 + skip 原因留痕 + X-101 钉桩存在 | 默认可跑 |

**为什么必须双向**：只断言"该变的必须变"，那么"每帧都重画"就能冒充正确，判据退化成永真——
这轮已经反复遇到"绿得没有意义"的判据，所以这条写死。

**为什么用计数而不是跨行字面量**：`dart format` 会把 `mustNotChange('x', …)` 拆成多行，
字面量匹配假红（实测踩过）；只查动作名又会被 `_settle` 的 `diagnostics.get` 轮询误满足
（负例就是这样暴露的漏判）。

**已知缺陷钉桩**：`dataset.unload` 不进 `mustChange` 名单，而是单独钉住当前缺陷行为
（卸载后 `renderFrame` 抛 `rc=-2 render prerequisites missing`）。原生修好后这条会失败，
迫使回来把 unload 加回名单并关掉 X-101——既不静默吞缺陷，也不拿"测试是绿的"给错误行为背书。

**负例注入纪律**（本轮血的教训）：注入回归做负例时**必须先备份**，
且**绝不用带 `re.S` 的跨行贪婪正则**改源码——我用它"删掉几条断言"时把整个
`frame_freshness_test.dart` 吞掉了（当时还没提交，只能重写）。

## 4. 缺陷账目

### 4.1 已修（全部在表现层，零像素改动）

| 提交 | 覆盖 |
|---|---|
| `0ad0860` | D-101 / D-102 / D-103 + 枚举器与四条自检 |
| `f9aa305` | D-104 / D-105 / D-106 + 逐控件覆盖账目与三条负例 |
| `ad7b48d` | 压力与 6 组矩阵 + I-14 + 判据可证伪化 |
| 本次 | D-108 + 表单正常路径 8 条 |

| ID | 位置 | 现象 | 根因 | 判据 / 负例 |
|---|---|---|---|---|
| D-101 | `inspector_kit.dart` `AdvancedToggle` | `region_toggle` 整条从清单消失；`find.byKey('advanced_toggle')` 同时命中两实例 | build 内部硬编码 `key`，遮蔽调用方实例 key | 清单"必存在入口"+"地址歧义=0"；负例：放回硬编码 → `Expected: ['gizmo_axis_4'] Actual: []` 类红 |
| D-102 | `telemetry_hud.dart` `StatusPill` | `viewport_status` 一个 key 命中 2 个元素 | 内部硬编码 key，却实例化两处 | 同上；改 `hud_status` / `status_bar_pill` |
| D-103 | 外壳测试 pump 骨架 | 真 `ViewportCanvas` 从未进入测试树（`viewport:` 被占位覆盖） | 可选覆盖参数被传了占位值 | 并集元素数变化即暴露（62→64 含门控） |
| D-104 | 执行器首版 | 10 个 `missing-after-replay` + 6 个 `drive-error` | 同一用例内重复 pumpWidget | 覆盖闭合断言（现在 0/0） |
| D-105 | `main_shell.dart` `_resetCamera` | 复位成功后导航球仍声称停在上一次那根轴 | 未清 `_lastAxis`；`letterFor(4)==letterFor(null)=='Z'` 使谎报在像素上不可见 | `gizmo_axis_state_test`「相机复位后不再声称停在某一根轴」；负例：删该行 → `Expected: null Actual: 'gizmo_axis_4'` |
| D-106 | `axis_gizmo.dart` `_GizmoPole` | 当前轴在语义层完全不可见（连 `active` 参数都没有） | 状态只体现在自绘制 | `_GizmoPole.active` + `Semantics.selected`；负例：摘掉 `selected` → `Expected: ['gizmo_axis_4'] Actual: []` |

| D-108 | `appearance_panel.dart` 裁切「应用」 | 下界 90 > 上界 10 照样把 `render.set_value_clip` 发给引擎 | 原生不校验方向（区域表单的注释早就写明这点并做了前端拦截），但**裁切没有做** → 同一个 App 两套校验标准 | 补 `min >= max` 本地拦住 + 与区域同款文案；守卫测试两条 |
| D-107（**未修，需批准**） | `shell_chrome.dart` `toggle_status_strip` | 三个可见性开关里只有两个把开合状态暴露到语义层 | 该按钮没传 `selected`，而 `selected` 会影响图标颜艃 → 补上会动已验收像素 | 测试侧用显式名单 `exposing={toggle_diagnostics,toggle_inspector}` 当变更探测器：谁丢语义会抓，谁新增语义会要求更新名单 |

### 4.2 越界待决（需改原生/动作表或已验收视觉契约，未动）

| ID | 侧 | 事实（全部有实测证据） | 影响 | 建议 |
|---|---|---|---|---|
| **X-101** | 原生渲染 | `HeadlessRenderKernel::render_rgba` 在 `!has_dataset_ ‖ lod_.empty()` 时 `return -2`，`EngineHost::render_pending_frame` 见 `rc!=0` 就 `set_error(); return` → **卸载数据集后不再发布任何帧**：`frames_rendered` 冻结（28946 之后一动不动）、`fps=0`、改背景色红/绿都不重绘，`frame.capture_png` 与屏幕都停留在**卸载前那张旧点云**，直到重新载入数据集 | 用户可见"视口卡死/点了没反应"；且 `capture_png` 在无数据集时给出**谎报的图像证据** | 无数据集时画一帧纯背景并发布（清掉残留），错误与"没数据"分开，不要每帧 `set_error` |
| **X-102** | 原生契约 | `measure.region_stats` 缺 3 个 required 参数 → `ok=true`，按 0 计算返回 `count=0/mean=0`；`pick.point` 缺 `y` → `ok=true, screen=[10,0]` | **产出看似合理的假读数**，违反 AGENTS §3 规则 2（必须 `invalid_params`） | handler 校验 required；被拒后状态不变 |
| **X-103** | 原生契约 | `render.set_background` 的 schema 声明 `r/g/b ∈ [0,1]`，但 `r=2.0` 被接受并提交 `background=[2,0,0,1]` | 越界值进 shader；契约上属"静默接受" | 越界 → `invalid_params`，禁止夹取 |
| **X-104** | 原生可诊断性 | `dataset.load` 载入不存在的路径 → `code=internal` 且 `message` 为空 | 排障时无法区分"引擎坏了"与"路径写错" | 改 `invalid_params`/`not_found` + 带路径信息 |
| **X-105** | 原生功能 | `dataset.set_point_budget` 改到 20000，`lod.budget` 回读 20000，但 `drawn_points` 仍 62871，**连 `cache.clear` 重建也不变** | UI 的"点预算"输入框与 `dataset.set_point_budget` 动作是**假设置** | 让预算真正参与 LOD/瓦片选择，或显式回报"当前数据集不支持手动预算" |
| **X-106** | 原生回读面 | `render.set_view_scale` 实测对画面与 `drawn_points` 无可测影响；且 `diagnostics.render` 不含 `view_scale/color_source/height_source` | 设置无效果、面板也无法回显当前值 | 要么落地效果，要么在 `diagnostics` 回读并让 UI 标注"仅影响后续重建" |
| **X-108** | 原生一致性 | 旧 C-ABI setter `engine.setColormap()` 在首帧之后改色标**对画面无效**，而 `render.set_colormap_index` 动作有效（两者都返回成功） | 两条写入路径行为不一致：谁哪天改用 setter 就静默无效 | 要么让 setter 也标脏/生效，要么删掉 setter 只留动作路径 |
| **X-107** | 视觉契约 | 导航球中心字母 `letterFor` 把 6 轴压成 3 字母，且**未点击时也显示 `Z`**（相机其实在 32°/18°） | 中心字母不能代表当前朝向；初始态读数即是错的 | 改字母会动到已验收像素基线，**需你批准**再改（建议初始/复位显示 `·`） |

## 5. 仪表反模式清单（这些错都会产出"假的产品缺陷"）

| ID | 反模式 | 后果 |
|---|---|---|
| I-1 | `tapKeySafe(warnIfMissed:false)` 不做命中测试 | 滚动区外/被遮挡的控件"点了空气却报成功" |
| I-2 | 断言在证据落盘之前抛出 | 读到上一次运行的旧 JSON，把已修好的问题当成现存缺陷 |
| I-3 | 去重"取最深" | 一切控件被报成 `Listener`，82 个假"按钮" |
| I-4 | 固定步数滚动；用拖拽"回顶部" | `ListView` 惰性项扫不全；向下 drag 会把 `showModalBottomSheet` 直接 dismiss |
| I-5 | 只在折叠/最终两态采样 | 中间导航域的控件整族漏掉 |
| I-6 | 用"key 在不在树里"判断抽屉开合 | 抽屉关着时也在树里，`sheet:true` 整族漏掉 |
| I-7/8 | 去重不并回调；同一地址多条命中先到先得 | 按钮被误判成"手势面"，执行器对着按钮拖拽 |
| I-9 | 回放哨兵不覆盖"初始态" | 回放跑过头，在别的现场点控件 |
| I-10 | 点之前不 `ensureVisible` | 窗口外的控件被判成死控件 |
| I-11 | UI 指纹不含选中语义与滚动偏移 | 形状四档、滚动条被误报"点了没反应" |
| I-12 | 按 key 取中心 ≠ 按元素取中心 | 点到的不是被测控件 |
| I-13 | 用 `ok=true` 当生效证据 | 上一轮 E-001 就是这么来的（陈旧产物 + 假成功） |

**共同点**：红的是仪表，不是产品。任何"发现缺陷"的断言，先问一句
**"这条判据的取材点被验证过了吗"**。

## 6. 怎么复跑

```powershell
# 清单（写 tmp/click-audit/inventory.json）
cd ui_flutter
$env:GS3D_INVENTORY_OUT='../tmp/click-audit/inventory.json'; flutter test test/interaction_inventory_test.dart
# 编译期门控那一档
flutter test --dart-define=GS3D_DEBUG_CONTROLS=true test/interaction_inventory_test.dart
# 逐控件点击覆盖账目
flutter test test/interaction_click_coverage_test.dart
# 双向差集（未解释必须为 0）
python tmp/click-audit/completeness.py
# 真引擎往返（需先起 App：$env:GS3D_CONTROL_PORT='auto'）
python tmp/click-audit/engine_roundtrip.py
```
