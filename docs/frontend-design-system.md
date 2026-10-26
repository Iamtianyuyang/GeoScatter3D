# 前端设计系统：悬浮仪器岛 · Liquid Glass

> **状态：当前有效（2026-10-26 起，第三轮重构后）**。本页是 GeoScatter3D 前台视觉的唯一规范真相。
> 设计来源是外部方案包 `examples/GeoScatter3D_LiquidGlass/`（`DESIGN_SPEC.md` + 4 张参考图 +
> `interactive_prototype.html` 的精确 CSS）。该目录**不入库、也不加忽略规则**
> （AGENTS §5 禁止为了让 `git status` 干净而添加忽略项），因此本页就是它落进仓库的唯一真相载体：
> 稿里每个绝对值都能在 [`app_tokens.dart`](../ui_flutter/lib/src/theme/app_tokens.dart) 找到同名字段。
> 材质绘制在 [`glass_surface.dart`](../ui_flutter/lib/src/widgets/glass_surface.dart)。
>
> 反向规则不变：**只写在页面里、令牌里没有的数字属于文档缺陷**，必须订正而不是照抄进代码。
> 第二轮（§2.2 的可读性预算、§2.3 的构图缺陷 C1–C6）的**结论仍然有效**，但其具体数值已被本轮
> 按稿替换；被替换处下面都写明「口径修正」，不留两套数。

红线出处见根 [`AGENTS.md`](../AGENTS.md)（R1 状态中枢、R2 图形句柄零穿透、R3 单一渲染核心、
R5 无头/善后）。本页只讲呈现层，不改变任何控制面动作语义。

---

## 0. 信息架构：三个工作域，不做假功能

```
视口（唯一底层画布，Positioned.fill，永不被 chrome 挤占）
├── 顶栏胶囊      品牌方块 + 面包屑「工作台 › 当前域 / 数据源」+ 主题 / 诊断 / 检查器
├── 左侧 rail     数据 DATA · 显示 APPEARANCE · 分析 ANALYSIS（图标 + 中文标签）
├── 概览卡        CURRENT DATASET（真读数；宽度 < 1100 收起）
├── 导航球        六向 camera.gizmo_axis（0..5 = -X/+X/-Y/+Y/-Z/+Z）
├── 检查器        右侧悬浮（窄档=底部浮层）；唯一允许实时模糊的面
├── 视口浮层      复位 / 标准视角 / 诊断
└── 状态条        左身份（就绪 + 通路 · GPU）/ 右仪表（FPS·帧耗时·可见点·引擎）
```

域划分**等于「引擎里真有对应能力」的划分**。刻意不做的东西，是因为画出来只能骗人：

| 不做 | 原因 |
|---|---|
| 多图层 / 工程 / 资源库 / 成果页 | 内核只有一个活动数据集（`dataset.*` 没有 list/layer 语义） |
| 属性列名称下拉 | `render.set_height_source` / `set_color_source` 只吃索引，**没有任何接口能列出属性名**（§9-A） |
| 空间包围盒裁切 | 管线里有 `spatial_clip` 位，但控制面**没注册动作**，点了不可能生效 |
| 屏幕拖框做区域统计 | `measure.region_stats` 吃的是**数据平面世界 XY**，透视视口上拖的屏幕矩形不等于它（§9-C） |

第二轮的「项目 / 数据 / 场景 / 成果 + 属性 / 图层 / 显示」七入口骨架已全部删除——
保留空 skeleton 卡片比不出现更糟。

### 1. 五条密度与诚实原则

1. **视口是一等公民**：chrome 全是浮层，面板/诊断/域切换都不得改变
   `center_viewport_panel` 尺寸（`main_shell_test` 断言）。
2. **层级靠字号与透明度，不靠框线**。
3. **控件做小，命中区做大**：视觉 39（手机 35），命中区恒 ≥ `tapTarget` 44。
   稿 §2.2 自己要求 <620 档 44dp 可触达，因此浮层比稿的 39px 视觉盒大 11px 是**合规**而非偏差。
4. **不伪装成功**（本轮新增，见 §7）：显示值只来自原生回读；失败保留旧值并显示原因；
   引擎没给的字段显示 `—`，不显示前端默认值冒充读数。
5. **浮层按内容收缩，浮层之间必须留间隙并共享基线**（第二轮 C1/C2/C6 的结论保留）。

> **口径修正（C1）**：第二轮把「通宽顶栏」列为缺陷并拆成左右两枚胶囊；本轮按稿改回
> **一条通栏胶囊**。这不矛盾——当时的问题是「1652px 长条里只有 2 行字 + 1 个按钮」，
> 稿的版本在条内装了品牌块、面包屑与三枚带选中态的图标按钮，高度也从 48 提到 66。
> 判据是**内容密度**，不是「通宽」本身。

---

## 2. 玻璃四档（L0–L3）与帧预算不变量

| 档 | 表面 | `GlassTier` | 实时模糊 | 令牌依据 |
|---|---|---|---|---|
| **L0** | Vulkan 视口本身 | — | 无（不许任何装饰性 shader） | `ViewportCanvas` |
| **L1 静态 chrome** | 顶栏、rail、概览卡、状态条、视口浮层、面板内卡片 | `chrome` | **禁止** | `glass.blur.chromeSigma = 0`（代码级不变量） |
| **L2 检查器** | 展开中的右侧检查器 / 窄档底部浮层 | `inspector` | 允许，`inspectorSigma = 22`（稿 `blur(22px)`） | 全应用**唯一**常驻实时模糊面 |
| **L3 瞬态浮层** | 诊断 HUD、色表选择弹层 | `lens` | 允许，`lensSigma = 18`，须用户主动展开 | 与 L2 同时存在时**总数 ≤ 2** |
| **降级** | 弱 GPU / 系统「减少动效」/ 单测 | 任意 | 全关 | `glass.blur.realBlur = false` |

不变量（`design_tokens_test` + `main_shell_test` 双重守着）：

- `chromeSigma == 0` 且 `inspectorSigma > 0`、`lensSigma > 0`；
- 非 `chrome` 档的 `GlassSurface` **只允许 `inspector` 一种**出现在主壳静态面里，
  即「除展开的检查器外，任何面都不请求模糊」；
- 打开任一域 + 展开诊断，全树 `BackdropFilter` 数 ≤ 2；
- `resolveMotion()` 在 `MediaQuery.disableAnimations` 为真时把所有 `motion.*` 归零，
  测试断言降级档**一帧到位**（不是「很快的动画」）且读数一条不少。

> 稿里 `saturate(124%)` **无法实现**：`ui.ImageFilter` 只有空间滤镜，色彩矩阵要再叠一层
> `ColorFiltered`（等于多一个合成层）。用更饱和的填充渐变近似，记为有意偏差。

### 2.1 帧预算：成本落在哪

- 静态 chrome 用「渐变底 + 柔光 + 噪点 + 双向镜面描边 + 阴影」模拟玻璃，**不重采样背后内容**；
- L2 检查器是常驻的唯一模糊面：面积有界（340×可用高度），且只在打开期间存在；
- L3 诊断 HUD 默认收起，用户点开才多占 1 层，符合 ≤2 上限；
- 真机帧时读数在状态条/诊断 HUD 上可见（`frame_time_ms` / `gpu_wait_ms` / `to_ui_ms`），
  「玻璃很贵」这件事必须能被用户自己量到，而不是靠文档承诺。

### 2.2 可读性预算（第二轮量出来的，仍是硬判据）

半透明表面按**最坏穿透背景**计算：`chromeFill` 压在点云较亮处（`0xFF1E5F87`）之后再算对比度。

| 判据 | 阈值 |
|---|---|
| `textPrimary` / `textSecondary` / `textMuted` / `accent` / `accentWarm` 压在穿透玻璃上 | ≥ 4.5:1 |
| `error` 作非文本（图标/描边） | ≥ 3.0:1 |
| 就绪圆点（非文本） | ≥ 3.0:1 |
| 骨架条 vs 抬起玻璃（线性感知亮度差） | ≥ 12 |
| 非就绪胶囊：文字 / 容器可辨 | ≥ 4.5:1 / ≥ 2.0:1 |
| 噪点振幅 | ≤ 8 亮度单位，且浅色必须 ≤ 深色 |
| 镜面描边两头 | `specular` 与 `rim` 对比 > 2.5:1 |

**对稿的有意偏差（可读性优先，稿 §9 自己也要求「高亮点云上仍可读」）**：
稿的 `--muted #758FA4` / `--sub #8697A3` 与浅色 `--accent #126E9F` 在上述最坏底色上只有
3.0–4.4:1，因此沿同色相加深为 `#7F97AB` / `#4E6577`（暗）、`#3E5566` / `#4E6577`、
`accent #0F648F`、就绪圆点 `#0E8A44`（亮）。其余色值照稿。

> **暗档 alpha 的测量结论**：用同一 estimator 量**参考图自己**（底图可按 CSS `cover`
> 从 `assets/terrain_dark.png` 精确重建），得到 0.60–0.89，而不是稿标的 0.84——
> 差值来自稿也存在的 137° 白色 sheen 叠加。所以**别拿"实测 alpha ≠ 标称"当缺陷**；
> 配方以令牌为准：暗 `0xD6` = 0.839、亮 `0xD9` = 0.851，与稿 `.84 / .85` 精确相等。

---

## 3. 材质与层级

`GlassSurface` 的绘制顺序：

```
ClipRRect(radius)
  └ (仅 inspector / lens 档且 realBlur) BackdropFilter(sigma)
      └ DecoratedBox: gradient(material) + border(colors.border, hairline) + boxShadow(elevation)
          ├ CustomPaint(IgnorePointer + RepaintBoundary)：柔光 → 噪点 → 镜面描边
          └ child（Padding）
```

| 层 | 深色 | 浅色 | 说明 |
|---|---|---|---|
| 主体渐变 `chromeFill` | `0xD616202C → 0xD6192635` | `0xD9F9FCFE → 0xD9F4F9FC` | 稿 `--surface`（暗 .84 / 亮 .85）；alpha 抬到 0xD6/0xD9 是为了压掉穿透的亮点，见 §2.2 |
| 抬起层 `chromeFillStrong` | `0xD9192635 → 0xD91C2B3C` | `0xE6F9FCFE → 0xE6F2F8FC` | 稿 `--plate`；L2 检查器底 |
| 浮层 `lensFill` | `0xE01B2836 → 0xE016212D` | `0xEBFFFFFF → 0xEBF1F7FB` | L3 用 |
| 输入槽 / 分段轨道 `colors.field` | `0x13FFFFFF`（稿 `--field` .075） | `0x0E1E4255`（.055） | 不模糊的"凹下去"的面 |
| 极细线 `colors.divider` | `0x1FFFFFFF`（`--faint` .12） | `0x1C2D5B6B` | 分区横线 |
| 描边 `colors.border` | `0x33FFFFFF`（.20） | `0x38608497`（.22） | 玻璃边缘 |
| 柔光 `sheen` @ `sheenOpacity` | `0xFFFFFFFF` @ 0.07 | @ 0.28 | 稿 137° 渐变的高光段 |
| 噪点 `noise` @ `noiseOpacity` / `noiseCell` | `0xFFFFFFFF` @ 0.03 / 4 | `0xFF0B1A2A` @ **0.018** / **5** | 浅色更收着（白玻璃上的暗颗粒更扎眼） |
| 上缘高光 / 下缘暗边 | `0x73FFFFFF` / `0xA6000308` | `0xD9FFFFFF` / `0x380B1A2A` | 竖向三段 `_rimStops = [0, .45, 1]`，两头都要有 |

**结构常量**（定义在 `glass_surface.dart` 顶部，属材质算法而非主题值）：
`_sheenStops = [0, 0.32, 0.72]`、`_sheenTailRatio = 0.35`、`_noiseDensity = 0.45`、
`_minNoiseCell = 2`、`_rimStops = [0, 0.45, 1]`。

### 渐变面（`glass.ramps`，全部来自稿的 CSS linear-gradient）

| 令牌 | 深色 | 浅色 | 用在 |
|---|---|---|---|
| `brandMark` / `brandDot` | `#9CE9EF→#1D769B` / `0xCCD5FFFF` | `#BFF0F5→#2B87AE` | 顶栏品牌方块（-12° 旋转 2×2 四点） |
| `gizmoCore` / `gizmoHalo` / `gizmoRim` | `#4BC0EB→#195B83` / `0x2172D2E8` / `0x75B8F6FF` | 同结构加深 | 导航球中心与两圈光晕 |
| `sliderFill` | `#3A90C1→#82D9ED` | `#2E7FAE→#6FC6E2` | 滑标已填充段 |
| `histogram` | `#85DDEB→#2D81AC` | `#6FC6E2→#23688F` | 直方图柱 |
| `actionButton` / `actionButtonText` | `#C2FAFF→#5AB8D8` / `#14445D` | 同结构 | 面板主按钮 |
| `noticeEmphasis` | `#DCB779` | `#A36C1D` | 说明框里的关键提醒（同时进 §2.2 预算） |

### 阴影层级（`glass.elevation`）

| 层级 | 用在哪 | 深色 | 浅色 |
|---|---|---|---|
| `dock` / `panel` | 顶栏、rail、检查器、状态条 | `0x59000000` blur 80 spread -24 dy 24（稿 `0 24px 80px rgba(0,0,0,.35)`） | `0x26253A4F` 同几何 |
| `lens` | 概览卡、视口浮层、HUD | `0x4000050C` blur 30 dy 10 | `0x1A1A2C42` 同几何 |
| `control` | 图标按钮、分段选中块 | `0x3300050C` blur 12 dy 4 | `0x141A2C42` 同几何 |

浅色阴影变淡是刻意的：白玻璃上的重阴影会读成「贴纸」而不是「玻璃」。

---

## 4. 色板（深 / 浅各一份，同一批语义名）

| 语义令牌 | 深色 | 浅色 | 稿出处 |
|---|---|---|---|
| `viewport` | `0xFF09121F` | `0xFFE4EEF2` | `--bg` / `.light background` |
| `border` | `0x33FFFFFF` | `0x38608497` | `--border` |
| `divider` | `0x1FFFFFFF` | `0x1C2D5B6B` | `--faint` |
| `field` | `0x13FFFFFF` | `0x0E1E4255` | `--field` |
| `plate` | `0xD9192635` | `0xE6F9FCFE` | `--plate` |
| `textPrimary` | `0xFFF6F8FC` | `0xFF183041` | `--txt` |
| `textSecondary` | `0xFFA9BACB` | `0xFF3E5566`（稿 `#63798B` 加深） | `--muted` |
| `textMuted` | `0xFF7F97AB`（稿 `#758FA4` 提亮） | `0xFF4E6577`（稿 `#8697A3` 加深） | `--sub` |
| `accent` | `0xFF72D2E8` | `0xFF0F648F`（稿 `#126E9F` 加深） | `--accent` |
| `accentSoft` | `0x2172D2E8` | `0x19126E9F` | `--accent` 13% |
| `accentWarm` | `0xFFDCB779` | `0xFF8F510C` | 说明框 `<b>` |
| `skeleton` | `0xFF354454` | `0xFFC9D7E4` | 空态/未就绪 |
| `pillSurface` / `pillBorder` | `0xFF596C82` / `0x66FFFFFF` | `0x80FFFFFF` / `0xFF7E94A8` | 非就绪状态胶囊 |
| `statusReady` / `…Surface` / `…Border` / `…Text` | `0xFF5CCDAA` / `0xE61B3328` / `0x4D5CCDAA` / `0xFFDCF7E6` | `0xFF0E8A44` / `0xFFE4F7EB` / `0xFFB2E6C6` / `0xFF0A3A22` | 就绪态（浅色圆点加深到 ≥3:1） |
| `error` | `0xFFFF6B70` | `0xFFD93A3F` | 引擎错误态 |

规则（未变）：只有语义名；组件里出现 `Theme.of(context).brightness == Brightness.dark`
即视为**缺令牌**；出现 `Color(0x…)`、`EdgeInsets.*(数字)`、`BorderRadius.circular(数字)`、
内联 `fontSize`、`Duration(milliseconds:)`、裸 `BoxShadow` 一律按缺陷处理（§11 自查）。
唯一豁免是 `Colors.transparent`（无色相，语义为"不画"）。**送进引擎的场景预设**
（如背景色片）不算主题色，集中在 `theme/app_render_presets.dart` 里按名字引用。
按容器命名的旧令牌（`chromeSurface*` / `hudSurface*` / `panelShadow` / `tokens.effects.*`）不得恢复。

---

## 5. 尺度、字阶与动效

### 间距（`spacing`，深浅同值；稿 §3 阶梯 4/8/12/16/24/32）

`xs 4` / `sm 8` / `md 12` / `lg 16` / `xl 24` / `xxl 32`。预算测试要求全部落在 4 点栅格上。

### 圆角（`radii`，深浅同值；稿 §3 + CSS）

| 令牌 | 值 | 稿出处 |
|---|---|---|
| `chip` | 11 | `.tag` / `.chip` |
| `control` | 13 | `.iconbtn` / `.segment` / `.outline-btn` |
| `card` | 18 | `.context-card` / `.notice` / `.metric` / `.status` |
| `topBar` | 23 | `.topbar` |
| `dock` | 24 | `.rail`（窄档 sheet 同为 24） |
| `panel` | 27 | `.panel` |
| `pill` | 999 | 状态胶囊、骨架条 |

**嵌套必须递增**：`chip ≤ control ≤ card ≤ topBar ≤ dock ≤ panel`，否则内角顶破外角露白。

### 尺寸（`sizes`，深浅同值；单位 = 稿 CSS px = Flutter 逻辑 px @dpr 1）

| 令牌 | 值 | 含义 / 稿出处 |
|---|---|---|
| `topBarHeight` | 66 / 62 / 57 | `.topbar` 宽 / 窄 / 手机（`@899`、`@620`） |
| `edgeInset` / `edgeInsetCompact` | 24 / 15 | 左右内缩 |
| `topInset` / `topInsetCompact` | 22 / 15 | 顶栏上内缩 |
| `bottomInset` / `bottomInsetCompact` / `bottomInsetPhone` | 22 / 16 / 13 | 状态条下内缩——**与左右不同值**，混用会让整条状态条偏 2–3px |
| `dockThickness` | **62 = railItemWidth(48) + 2×railPadding(7)** | `.rail width:62`。等式由 `design_tokens_test` 守：面板/概览卡让开的距离必须与 rail 实际宽度同源（第二轮就是漂移过：token 48、实际 56，12px 间隙渲染成 4px） |
| `railItemWidth` / `railItemHeight` / `railPadding` / `railPaddingY` / `railGap` / `railIconSize` | 48 / 58 / 7 / **10** / 7 / 21 | `.rail-btn` 47×58（取 48 对齐栅格）、`.rail padding:10px 7px` |
| `panelWidth` / `panelWidthNarrow` | 340 / 324 | `.panel width:340`，`@1100` 降到 324 |
| `panelPaddingX/Y`、`panelBottomInset`、`panelHeightCompact/Phone` | 21/23、92、345/320 | `.panel` |
| `contextCardWidth` | 252 | `.context-card` |
| `gizmoSize` | 102 / 90 / 80 | `.axis` 三档 |
| `statusStripHeight` | 53 / 47 / 44（折叠 32） | `.status` |
| `controlButtonSize` / `iconButtonPhone` / `controlIconSize` | 39 / 35 / 20 | `.iconbtn` |
| `segmentHeight` / `swatchHeight` / `sliderTrackHeight` / `sliderThumbSize` / `buttonHeight` | 34 / 48 / 6 / 16 / 40 | `.segment`、`.colorswatch`、`.range`、`.outline-btn` |
| `statCardPadding` / `noticePadding` / `rowPaddingY` / `sectionGapY` / `footerPaddingY` | 16 / 12 / 12 / 18 / 13 | `.metric`、`.notice`、`.rowline`、`.line`、`.panel-footer` |
| `histogramHeight` / `grabHandleWidth` / `grabHandleHeight` | 84 / 40 / 4 | `.histogram`、`.panel:after` |
| `brandMarkSize` / `brandMarkSizePhone` / `brandNamePhone` / `brandSubPhone` | 38 / 33 / 14 / 8 | `.mark`、`@620` 字号降级（不降会截成「GeoScatt…」） |
| `floatingGap` | 23 | 顶栏底 → 检查器顶（稿 88 → 111） |
| `railTopGap` / `cardTopGap` / `gizmoTopGap` | 27 / 34 / 40 | 稿 115 / 122 / 128 相对顶栏底 |
| `cardGap` / `sideGapWide` / `sideGapNarrow` | 25 / 33 / 27 | rail→概览卡；检查器→导航球 / →视口浮层 |
| `gizmoInsetExtraCompact/Phone`、`fabInsetExtraCompact/Phone`、`gizmoTopGapPhone` | 10/3、9/3、29 | 稿 `@899`、`@620` 里球与浮层的额外让位 |
| `panelBottomGap` / `fabBottomGap` / `mobileNavGap` / `mobileNavHeight` | 17 / 29 / 9 / 38 | 检查器底→状态条、浮层底→状态条、胶囊间隙 |
| `tapTarget` / `hairline` / `statusDot` / `progressStroke` / `errorIcon` / `placeholderBarHeight` | 44 / 1 / 7 / 2 / 44 / 10 | 无障碍下限与细部 |
| `metricStackScaleThreshold` | 1.3 | 超过则数字组改单行堆叠 |
| `pointSizeMin/Max/Step`、`heightMultMin/Max/Step` | 0.5 / 8 / 0.1、0.1 / 4 / 0.05 | 滑标量程（稿 01 端点标注）；**只是 UI 量程，合法性由原生判定** |
| `narrowBreakpoint` / `compactBreakpoint` / `phoneBreakpoint` / `shortBreakpoint` | 1100 / 900 / 620 / 620 | 见 §7 |

### 字阶（`typography`，`GeoSans`(Roboto) + 回退 `NotoSansCJKsc`，深浅同值）

| 令牌 | 字号 / 字重 / 字距 | 稿出处 |
|---|---|---|
| `panelTitle` | 23 / w700 / -0.7 | `.panel-title` |
| `shellBrand` | 18 / w700 / -0.5（手机 14） | `.brand-name` |
| `metricHero` | 24 / w800 | 诊断 HUD 主指标（稿 HUD 未画，属实现补充） |
| `metric` | 21 / w700（手机 18） | `.metric strong` |
| `crumbCurrent` / `crumb` | 15 / 14 · w600 | `.nav-location strong` / `.crumb` |
| `value` | 13 / w600 | `.control-head`、`.selectline` |
| `status` | 13 / w700 | `.stat strong` |
| `label` / `rowValue` / `body` | 12 / w500、12 / w600、12 / w400 行高 1.7 | `.segment`、`.rowline`、`.context-desc` |
| `sectionTitle` | 11 / w700 / 1.15 | `.sec-title` |
| `micro` | 10 / w700 / 1.8 | `.eyebrow` |
| `brand` | 10 / w700 / 2.3（手机 8） | `.brand-sub` |
| `navLabel` | 10 / w500 / 0.4 | `.rail-btn span` |
| `meta` | 10 / w500 | `.mini`、`.stat span`、`.badge` |
| `metricUnit` | 12 / w600 | 数值后缀、强调角标 |

字阶必须拉开层级：`panelTitle / body ≥ 1.7`、`metric / label ≥ 1.6`（预算测试断言）。

### 动效（`motion`，深浅同值；稿 §4 区间）

| 令牌 | 值 | 稿判据 |
|---|---|---|
| `fast` | 120 ms | hover 亮度 100–140 |
| `press` + `pressScale` | 110 ms + 0.975 | press 90–130 |
| `base` | 240 ms（`damped = easeOutBack`） | 抽屉 220–280，**可中断反向** |
| `slow` | 280 ms | 大面积淡入 |
| `crossfade` | 160 ms | 域切换：容器几何不变，只换内容 |
| `flash` | 180 ms | 拾取命中显现 |
| `railRise` / `panelSlide` | 8 px / `Offset(0,10)` | 位移 ≤ 12 |

**只动 opacity / transform**；每屏不许出现「果冻形变」式的尺寸变化；减少动效 → 全部归 0，
读数完全等价。`AnimatedSwitcher` 承担抽屉开合（入场 `damped`、出场 `standard`），
所以中途反向不会闪；`easeOutBack` 会过冲 > 1，透明度一律 `clamp(0,1)`（踩过断言）。

---

## 6. 组件契约（键名即测试面）

| 键 | 档 | 契约 |
|---|---|---|
| `top_bar` | L1 | 品牌方块 + 面包屑 + `theme_mode_toggle` / `toggle_diagnostics` / `toggle_inspector`（选中态填 `field` + `border`）；手机档隐藏面包屑并降字号 |
| `workspace_dock` → `rail_data\|rail_appearance\|rail_analysis` | L1 | 图标 + 中文标签；选中 = `accent` 前景 + `field` 底 + 一圈内环；顶端 = `topBarHeight + railTopGap` |
| `dataset_context_card` | L1 | 只投影真读数；`<1100` 不出现 |
| `axis_gizmo` → `gizmo_axis_0..5` | L1 | 六个命中位；轴号严格按 native（§8）；`enabled = service.ready`，未就绪不响应 |
| `inspector_panel`（`inspector_eyebrow/title/subtitle/close/scroll`） | **L2** | 容器几何固定；域切换只 crossfade 内容；短内容短面板，超封顶才滚 |
| `viewport_fab` → `camera_reset` / `camera_standard_view` / `camera_diagnostics` | L1 | 三枚真实功能；窄档停在底部浮层**之上**（稿原型此处有 8px 重叠，属 CSS z-index 冲突） |
| `status_strip(_collapsed)` → `telemetry_status_bar` → `stat_*` | L1 | 左身份 / 右仪表；折叠只切密度，字段不丢；窄档不显示 GPU（会被截成半截） |
| `domain_nav` → `nav_*` | L1 | 窄档底部三域胶囊（稿 `.mobile-nav`） |
| `telemetry_hud` | L3 | 全部来自 `diagnostics` 快照 + `diagnostics.get`；无值显示 `—` |
| `slider_点大小` / `slider_高程夸张` | — | 拖动**只改草稿**（显示「（草稿）」），`onChangeEnd` 才提交一次末值 |
| `segment_方形\|圆形\|菱形\|三角`、`swatch_toggle` / `swatch_option_n`、`clip_enabled_switch` / `clip_field_*` / `btn_应用`、`background_深场…` | — | 提交 → 回读 → 才改显示；未就绪/在飞 → 全部禁用 |
| `metric_*` / `row_*` / `histogram` / `notice_box` / `panel_error` / `panel_success` | — | 未就绪用 `—`；`panel_error` 必须带原生原因文本 |
| `pick_marker_<x>_<y>` | — | 只在**命中**时出现，位置由服务给逻辑像素 |
| `viewport_debug_bar` | — | 仅 `--dart-define=GS3D_DEBUG_CONTROLS=true`；生产档视口内**没有任何 chrome 控件**（相机操作只在主壳一份） |

主题切换由 `AppThemeController` + `AppThemeScope` 下发，不持有业务状态；点云 / 相机 /
渲染参数 / 拾取与统计结果全部归 `GeoScatter3dService`（R1）。读数格式化只有
`presentation/readouts.dart` 一份（中文规模、千分位、`ms`、`—` 占位）。

---

## 7. 「不伪装成功」的呈现层规则

稿 §0/§5 的准确性要求，落到可测的三条：

1. **写路径**：唯一入口 `ViewportController.invoke(name, params)`，参数按 JSON 值
   （bool / num / String / List）原样下发；Dart 侧**没有**动作名、参数映射、默认值或夹取。
   返回 `ActionOutcome{ok, code, message, state, warnings, evidence}`，`code ∈
   {unknown_action, invalid_params, rejected, internal, engine_unavailable}`。
2. **显示值只来自回读**：`outcome.state` 合并进本地权威值，其次取 1Hz 的
   `diagnostics` 缓存快照；引擎没给的字段显示 `—`。**不许**在请求成功前改 UI。
3. **三态分开**：成功 / 参数非法 / 引擎拒绝，都必须可见且不同形。未就绪时控件禁用
   （不产生调用）；「未命中」「区域内 0 个点」是**空结果**不是错误（§8、§9）。

`executeAction` 保留为 `invoke` 的抛异常便捷壳（手势/滚轮路径），语义同一份。
非有限数值（含数组元素）拦在 ABI 之前，回报 `invalid_params`。

---

## 8. 导航球与相机方向

native `HeadlessRenderKernel::gizmo_axis(axis)`：`0=-X 1=+X 2=-Y 3=+Y 4=+Z(顶) 5=-Z(底)`，
相机站到该轴方向上看包围盒中心。界面映射（`AxisGizmo.poles`）：上下左右 = `+Z/-Z/-X/+X`，
`±Y` 走稿里那两条 42° 斜线（斜线在稿中就是深度轴的表达）。
**测试逐项对账命中顺序 == [4,5,0,1,2,3]**，不自行交换正负轴（稿 §9）。
稿面只画了四向，但 §5/§9 要求 0..5 全可达，所以实现补了 ±Y 两个命中位——这是**补全**而非改设计。

「标准视角」按钮 = 同一动作的六向循环，不引入第二套相机语义。

---

## 9. 色表固定映射与引擎能力边界

### A. 九张色表（`lib/src/theme/app_colormaps.dart`）

`render.set_colormap_index` 只接受索引，native **没有** `colormap.list` 之类的枚举动作，
所以名字与色条只能存在于 Dart。为了不变成第二份真相：

- 色条**不是手挑颜色**，而是逐条抄自 `native/assets/shaders/point.frag` 同名
  `colormap_*()` 的锚点（索引 8 = 256 级 Jet LUT 的 8 个等距采样）；
- `test/colormap_table_test.dart` 在测试时**重新解析该着色器**，逐通道对账（容差 1/255），
  并核对 dispatch 覆盖的索引集合 == 前端表；
- 这条测试当场抓到过一次抄错（`geo` 末位 `0x6D0D14` 应为 `0x6E0D14`），从此"色条与原生一致"
  是机器判据。

局限如实写明：**引擎改了 LUT 而前端未跟，测试会红**；但索引→**语义**（例如 6 号是不是
"高度"的最佳色表）仍由人决定，稿 §9 的色条预览不代表业务推荐。

### B. 已知引擎/原生缺口与本轮防线（不擅自改 native，逐条待决）

| # | 现状（真机 E2E 实测） | 本轮防线 |
|---|---|---|
| 1 | `dataset.export` 的 `format` **不校验**：`csv/CSV` 之外一律走 PLY 分支，`format:"las"` 也返回 `ok:true` 并写出「扩展名 .las、内容是 PLY」的文件 | 界面只有 csv / ply 两个按钮，永不产生第三种格式 |
| 2 | `pick.point` 声明 `required:[x,y]`，但 handler 用 `read_number(...,0.0,...)` 给缺失值填默认 → 只传 `x` 也 `ok:true` | 服务恒同时下发 `x` 与 `y` |
| 3 | `measure.region_stats` **不校验区间方向**，`min_x > max_x` 静默返回统计结果 | 面板先拦「下界必须小于上界」 |
| 4 | 属性列名称、空间裁切、多图层：无动作 / 无元数据接口 | 不做这些控件（§0 表） |

三处缺口都在 `test/engine_test.dart` 里写成带 **【已知原生缺陷】** 标记的*现状特征测试*——
原生补上校验后这些断言必须翻回 `isFalse`，用测试红来提醒改文档。
（另：`render.set_background` 实测**有**回读 `state.background`，与稿 §8-3 的备注不同，
界面按"有回读"显示「当前背景（原生回读）」。）

### C. 坐标系（稿 §7 的坑）

原生 `pick_point` 拿 `world_to_screen(vp.width, vp.height)` 比较，即**引擎视口像素**；
而引擎视口在零拷贝通路是物理像素、在 RGBA 回读通路是逻辑像素。所以换算只有一处：
`GeoScatter3dService.pickAt`（`scale = 纹理通路 ? presentWidth/逻辑宽 : 1.0`，
`x/y/tolerance` 同乘），widget 侧不再乘 dpr。测试锁的是「dpr 1.0/1.25/1.5/2.0 下画面正中
恒等于引擎视口的 0.5 分数」——不变量是**分数**，不是像素值。
`render.set_view_scale` 由 `presentPixelRatioFor` 管理，不开放为 UI 滑标（避免与 dpr 汇率互架）。

**设备验证项**（本机无法自动化）：真机 150%/200% 显示缩放下点同一物理点必命中同一点。
---

## 10. 三档水位与适配

| 档位 | 判据 | 导航 | 面板 | 其他 |
|---|---|---|---|---|
| 宽屏 | 宽度 ≥ 1100 | 顶栏 + 左 rail（3 项）+ 三枚图标 | 右侧悬浮 340 | 概览卡 252、导航球 102、状态条 53 |
| 中档 | 900 ≤ 宽 < 1100 | 同上 | 324 | **概览卡收起**（稿 `@1100`） |
| 窄档 | 620 ≤ 宽 < 900 | rail → 底部三域胶囊 | 底部浮层 345 + 抓取条 | 顶栏 62、球 90、状态条 47、内缩 15 / 底 16 |
| 手机 | 宽 < 620 | 同上 | 浮层 320 | 顶栏 57（隐藏面包屑、品牌降号）、球 80、状态条 44、内缩 15 / 底 13 |
| 矮窗 | 高 < 620 | — | — | 状态条**默认折叠**（可展开，折叠不丢读数） |

- 三档都必须**无 RenderFlex 溢出**，且浮层**互不重叠**；
- 浮层只覆盖视口、不改变视口尺寸（域切换 / 开诊断 / 开合浮层都断言
  `center_viewport_panel` 尺寸不变）；
- `SafeArea` 含底部：有手势条时整块 chrome 上抬（断言状态条底边 = 屏高 − 13 − 安全区）；
- 200% 文字缩放：顶栏先弃装饰性副行、HUD 数字压缩、面板滚动，不许遮挡；
- **手势优先级**：视口拖 = `camera.input` 旋转（拖拽不算点选）、点视口 = `pick.point`、
  面板内拖 = 滚内容（既不转场景也不触发拾取），三条都有 widget 测试。

---

## 11. 自查命令

```powershell
cd ui_flutter

# 1) 组件层不许有硬编码视觉值（应无输出）
#    唯一豁免：Colors.transparent —— 它没有色相，语义是"不画"，不是设计值。
grep -rn "Color(0x\|EdgeInsets\.[a-z]*([0-9]\|BorderRadius\.circular([0-9]\|fontSize: [0-9]\|Duration(milliseconds\|BoxShadow(\|fontWeight: FontWeight\|Colors\.[a-z]" lib/src/widgets lib/src/layouts lib/main.dart | grep -v "Colors.transparent"

# 2) 不许复活旧命名令牌（应无输出）
grep -rn "tokens\.effects\|hudSurface\|chromeSurface\|chromeText\|panelShadow\|shellHeaderHeight\|shellFooter\|panelMaxWidth\b" lib test

# 3) 令牌 vs 稿值 + 可读性/尺度/动效/材质预算
flutter test test/design_tokens_test.dart

# 3b) 色条必须逐通道等于着色器
flutter test test/colormap_table_test.dart

# 3c) 三档 × 双主题 × 三域 × 诊断遍历 + CSS 盒子钉位 + 手势优先级 + 安全区
flutter test test/main_shell_test.dart

# 3d) 四个面板的「不伪装成功」行为 + 服务侧换算与契约
flutter test test/appearance_panel_test.dart test/data_panel_test.dart test/analysis_panel_test.dart test/geoscatter3d_service_test.dart

# 4) 全量 + 静态检查
flutter test && dart analyze
```

---

## 12. 评审证据与保真探针怎么再生（临时，不落仓库）

渲染证据与探针脚本都是**临时产物**：只写 `tmp/design-evidence-v2/` 与 `tmp/*.py`，
收口即删，**不入库 golden 基线**（用户选定）。本轮三个脚本：
`tmp/crop_sheets.py`（按 manifest 出元素级 crop + 同位并排联系表）、
`tmp/dedup_sheets.py`（把重复元素去重成“当前可见审查宇宙”）、
`tmp/measure_crops.py`（`gate` / `grid` 两种标准）。重跑要避开六个已踩过的坑：

1. 在 `ui_flutter/test/` 放一次性 `zz_tmp_*_capture_test.dart`，把
   `MainShell(service: <FakeViewport>, viewport: <假点云>)` 包进 `AppThemeScope` +
   `MaterialApp`，逐档设 `tester.view.physicalSize` 对齐 4 张参考图
   （1600×1000 暗/亮、860×910 暗、430×932 亮）。
2. **测试 isolate 不加载 app 字体**（默认 Ahem → 中文与图标全是豆腐块）。必须在 `setUp`
   用 `FontLoader` + `rootBundle.load` 注册 `GeoSans`、`NotoSansCJKsc`，图标另加 SDK 的
   `materialicons-regular.otf`（Windows 绝对路径要写成 `C:/…`，`/c/…` Dart 读不到）。
   这**不是**产品缺陷：真机走字体 manifest，中文与图标都正常。
   但它比“豆腐块”严重：**Ahem 把每个字形算成 1em 方块，拉丁文宽度被放大约 2 倍**
   （实测 `iiiiiiiiii` 与 `MMMMMMMMMM` 同宽 200px）。任何“文字宽度 / 是否截断”的
   判据在未注册字体的测试里必然失真（真把 `terrain.gs3d` 判成截断）。
   共用助手：`test/support/app_fonts.dart`；守卫：`test/text_truncation_test.dart`
   里的“M/i 宽度比 > 1.5”，没注册就直接红——**不能靠人眼看图没豆腐块就算通过**。
3. `RenderRepaintBoundary.toImage()` **必须包在 `tester.runAsync()` 内**，否则测试环境里
   永不返回（表现为 `pumpAndSettle` 十分钟超时）；`RepaintBoundary` 要包在 **App 根**上，
   包在视口上只会拍到点云、拍不到 chrome。
4. **一个 `testWidgets` 只拍一张图**：同一 test 内连续 `pumpWidget` 会残留上一张的动画与
   命中状态（曾出现"面板确实打开了却拍不到"）。
5. 字重层级看令牌，别看证据图：`FontLoader` 不能指定 weight。

探针：`tmp/fidelity_probe.py` 按稿 CSS 绝对值量各分区边界（Δpx）、导航球半径与圆心、
以及「有效不透明度」（用同场景去掉 chrome 的纯背景逐像素反解）；
`tmp/material_calibrate.py` 用同一 estimator 反量参考图（其底图可按 CSS `cover`
从 `assets/terrain_*.png` 精确重建），用来区分**产品偏差**与 **estimator 偏差**。
收口删除全部 `zz_tmp_*` 与 `tmp/` 产物后**必须重跑 §11 与四道门禁**。

### 12.1 像素级验收：三种互补标准 + 四条机器判据

三种标准互相补位，缺一种就会漏（本轮实例：D-055 只有网格发现、D-057 只有真字体发现、
D-051/D-054 只有人眼发现）：

| 标准 | 覆盖范围 | 它能拓到而别人拓不到的东西 |
|---|---|---|
| **A 人眼逐张** | 去重后的“当前可见”元素宇宙（本轮 123 格 = 16 张去重表 = 6 张 super 表），每张同时从参考图同位裁一块并排，按颜色/间距/字体/圆角/阴影/对齐六类逐条给结论 | 语义层错误：单位丢了（D-051）、hint 顶掉 label（D-056）、“限制说明该不折叠”（D-052） |
| **B 240px 网格** | 全图**每一块**（不抽样，本轮 244 块），含点云区、浮层交界、元素清单之外的 68 块 | “没人负责”的像素：叠字、露白、阴影断层、背景穿透 |
| **C 程序度量** | 每张 crop 与参考同位块，10 场景 432 格全跑 | 可阈值的偏移/色差/透明度过冲，能当回归门用 |

四条**硬失败**机器判据（均为真代码、真实现，不靠心算）：

1. **度量门禁** `python tmp/measure_crops.py gate` → `EDGE`（边界 Δ > 2px）、
   `COLOR`（主色/强调色）、`OFFFOLD`（格内 ≥ 70% 像素等于纯背景 = 被裁掉看不见）
   三类**必须 0 条**；`ALPHA` / `CONTRAST` 是观察项（它们量的是 estimator 偏差，
   权威判据是第 4 条的令牌级 WCAG）。
2. **网格全块** `python tmp/measure_crops.py grid` → 0 异常。两条口径必须写死在实现里：
   “空块”只罚**表面元素**（有自己的玻璃底的那些）且该 tile 被覆盖面积 ≥ 60%；
   品红异常必须做**同块背景对照**（背景已有就不算玻璃净增）——否则合成点云的紫脊
   会被当成描边异常（真发生过）。
3. **单行宽度截断** `flutter test test/text_truncation_test.dart` → 零命中。
   口径：在**真实外壳 × 三档 × 三域**里遍历 `RenderParagraph`，`maxLines == 1` 且
   `didExceedMaxLines` 即算截断。三个必须：真字体（否则拉丁文假阳）、
   渲染层取文（`text.toPlainText()` 同时覆盖 `Text.data` 与 `Text.rich`，只看 `data`
   会让富文本整条绕过）、真外壳（单独 pump 面板比检查器宽，放过 D-054）。
4. **折叠/裁剪可见性** `main_shell_test`「面板内元素不许落在面板盒外」→ 按域断言
   末元素（`notice_box` / `btn_应用预算` / `btn_统计该区域`）底边 ≤ 面板底边。
   这条曾在 D-052 上“反过来”用过：它通过就证明首屏**真的**放得下说明框，
   “必须折叠才能装下”只是我的假设。**修不下时改实现方式，不得放宽判据**
   （D-057 就是这么解的：同一条基线上做字级/色分层，而不是删信息）。

工具约束（吃过亏）：任何“当前可见 / 面板内”的过滤规则**只允许有一份实现**。
`dedup_sheets.py` 当初没同步 `crop_sheets.py` 的 offPanel 跳过，就造出一个假缺陷 D-050。

### 12.2 不可比区域（参考图未画的态 → 只能自检，不得说“与稿一致”）

432 个元素格里，**只有 84 格在 4 张参考图上有同位**（稿 01：32、稿 02：34、稿 03：9、稿 04：9），
剩下 **348 格是无基准自检**（`crop-index.json` 里 `reference == null`）。名单必须公开，
否则“像素验收通过”会被读成“全都对过稿”。无基准区只按**内部不变量**判：
令牌预算、§2.2 可读性预算、§7 不伪装成功、§10 水位适配。

典型无基准态（参考图根本没画）：诊断展开 HUD（场景 05/06）、区域四界输入框、
浅档窄屏数据面板、手机档数据域、“待接线/未回读”三态展示、高级折叠区（数值裁切背色）。
参考图画了而我故意不同的，进 §12.3 残差清单而不算缺陷（例：±Y 两极、状态条读数位数）。

### 12.3 收敛结论（分区保真 6 轮终态，dpr = 1）

| 分区 | 边界 Δ | 备注 |
|---|---|---|
| 顶栏（三档） | **0 / 0** | 66/62/57 + 内缩 24/22、15/15、15/13 全命中 |
| 左 rail | **0 ×4** | 竖向内缩必须是 10（用 7 会矮 6px） |
| 概览卡 / 检查器 | **0 ×4** | 340×(111→908)、252 宽 |
| 导航球 | 半径 **51.0 / 45.0 / 40.0**，圆心偏移 **0.0** | 曾整体偏左 33px（gap 被加了两次） |
| 状态条（四档） | **0 / 0** | 底部内缩必须独立取值 |
| 底部浮层（窄 / 手机） | ≤ **2 / 1** | 稿原型此处浮层互叠，实现改为不重叠 |
| 视口浮层 | 左 +6 / 上 −4 | 44dp 命中区（稿 §2.2 自定要求）+ 墨迹 vs 容器盒口径；容器盒由测试钉死 |
| 材质（有效不透明度） | 与参考图同尺差 ≤ 0.15，多数 ≤ 0.06 | 配方精确相等 `0xD6`=0.839 / `0xD9`=0.851，对稿 .84/.85 |
| 字体族 | 不一致（**有意**） | 稿用 Inter/SF Pro；仓库资产是 Roboto + NotoSansCJKsc 回退，字号/字重/字距逐项 = 稿值 |

### 12.4 逐 crop 验收的终态（第二轮 5 轮迭代，终止轮 = round-5）

上表是**分区边界**的 6 轮保真收敛（结构尺寸 0px）；§12.1 的三种标准跑的是更细的
**元素级**验收，共 5 轮，新发现 17 / 1 / 17 / 4 / **0** 条，终止轮（round-5）四条判据
与人眼层**同时归零**，且全部基于同一个构建：

| 项 | 终止轮数值 | 口径 |
|---|---|---|
| 度量门禁 | `hard-fail = 0`（432 格） | EDGE / COLOR / OFFFOLD 硬失败；ALPHA 26 / CONTRAST 7 为观察项（§12.1 第 1 条） |
| 网格 | 10 场景 **0 异常**（244 块全算） | 表面元素白名单 + 覆盖 ≥60% + 同块背景对照 |
| 宽度截断 | **0 命中**（真字体 × 真外壳 × 三档 × 三域） | 含字体守卫（M/i 比 > 1.5） |
| 折叠可见性 | 三域末元素均在面板盒内 | `notice_box` / `btn_应用预算` / `btn_统计该区域` |
| 人眼逐张 | **123 / 123 格**，零新缺陷 | 去重后的当前可见宇宙（§12.1 标准 A） |
| 缺陷台账 | 39 个编号：38 已修 + 1 非缺陷（D-050 工具） | 逐轮与残差四类见验收报告 |
| 回归纪律 | 2 条“修 A 引入 B”（D-051 丢单位、D-056 顶掉 label） | 结论：**判据必须自动化**，肉眼复查不能覆盖全部修改面 |

残差四类（已修 / 有意偏差+理由 / 测量口径 / 需真机验证）逐项列在验收报告与
`tmp/design-evidence-v2/ledger.md`，其中"需真机验证"的三条（`height_mult` 无回读、
真实 GPU 名逐机不同、零拷贝纹理像素一致性）**不得**在文档里写成已对稿通过。
