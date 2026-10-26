# 前端设计系统：small & beautiful · 流体玻璃

> **状态：当前有效（2026-10-26 起）**。本页是 GeoScatter3D 前台视觉的唯一规范真相。
> 令牌的实现真相在 [`ui_flutter/lib/src/theme/app_tokens.dart`](../ui_flutter/lib/src/theme/app_tokens.dart)，
> 材质绘制在 [`ui_flutter/lib/src/widgets/glass_surface.dart`](../ui_flutter/lib/src/widgets/glass_surface.dart)。
> 本页出现的**每一个视觉值都能在 AppTokens 里找到同名字段**；反过来，任何只写在
> 页面里、令牌里没有的数字，都属于文档缺陷，必须订正而不是照抄进代码。

红线出处见根 [`AGENTS.md`](../AGENTS.md)（R1 状态中枢、R2 图形句柄零穿透、R5 无头/善后）。
本页只讲呈现层，不改变任何控制面动作语义。

---

## 1. small & beautiful：四条密度原则

1. **视口永远是一等公民。** 所有 chrome 都是浮层，不占据布局：面板开合不改变
   `center_viewport_panel` 的尺寸（由 `test/main_shell_test.dart` 断言）。
2. **信息层级靠字号与透明度，不靠框线。** 一个数字要更显眼就升一档字阶
   （`typography.metricHero` → `metric` → `value`），而不是加边框、加底色。
3. **控件做小，命中区做大。** 视觉尺寸 `sizes.controlButtonSize`(36) 与
   图标 `sizes.controlIconSize`(20)，命中区始终是
   `sizes.tapTarget`(44)——无障碍下限不随密度缩小。
4. **每屏只允许一种玻璃语言。** 同一个浮层里不叠加多种面板风格；相机控制与
   调试读数共用一层材质（见 §6 视口控制条）。

---

## 2. 玻璃三档（帧预算口径）

视口由 `gs3d_engine` 出图，UI 不得抢走引擎帧预算。`BackdropFilter` 会强制其
下方内容逐帧重采样，因此按表面性质分档，档位由令牌决定而不是由组件自行决定：

| 档位 | 用在哪些表面 | 实时模糊 | 令牌依据 |
|---|---|---|---|
| **静态 chrome** | 顶栏、左右/底部 dock、浮动面板、底部状态条、面板内卡片 | **禁止** | `glass.blur.chromeSigma = 0` |
| **浮层 lens** | 遥测 HUD、视口控制条 | 允许，半径 `glass.blur.lensSigma`(18) | `GlassTier.lens` |
| **降级** | 弱 GPU、系统「减少动效」、单测 | 全部关闭 | `glass.blur.realBlur = false` |

- 静态 chrome 靠 §3 的「渐变底 + 柔光 + 噪点 + 镜面描边 + 阴影」模拟玻璃，
  不依赖模糊也能读出「透明材质」。
- 浮层是**面积有界**的（HUD 宽度上限 `sizes.hudMaxWidth`、控制条上限
  `sizes.controlBarMaxWidth`）。当前主壳运行时只有 1 层实时模糊（视口控制条）；
  `TelemetryHud` 作为独立浮层组件保留，二者同时出现时设上限 2 层（单测各自
  断言只存在 1 条 lens 浮层）。
- `GlassSurface` 是唯一入口：`tier == chrome` 时只有 `chromeSigma > 0` 才会挂
  `BackdropFilter`，因此「常量面不模糊」是**代码级不变量**，不只是约定。
- 入场动效同样受降级开关约束：`resolveMotion()` 在
  `MediaQuery.disableAnimations` 为真时把 `motion.*` 全部归零。

### 2.1 帧预算：本轮改了什么、成本落在哪

- **结构性上限**：实时模糊层数与面积都是可审计常量——主壳运行时 1 层（视口
  控制条，宽度 ≤ `controlBarMaxWidth` 560），HUD 存在时再加 1 层（宽 ≤
  `hudMaxWidth` 264）；`test/main_shell_test.dart` 断言静态 chrome 层
  `find.byType(BackdropFilter)` 为空，`test/viewport_canvas_test.dart` 断言视口
  只保留 1 条 lens 浮层。blur 半径 18 不会随内容变大而变贵，但重采样区域越大
  越贵，所以面板一律走 chrome 档。
- **不往 ticker 里加东西**：`ViewportCanvas` 仍然是每个 vsync 一次
  `renderNextFrame()`，本轮没有新增任何逐帧 `setState`、隐式动画或周期定时器；
  `motion.*` 只在面板开合与首次入场时跑一次，且全部只改 opacity/transform。
- **尚未实测的部分（诚实声明）**：`BackdropFilter` 的真实代价落在 Flutter 的
  raster 线程，而 `flutter test` 跑在 headless 光栅器上，拿不到有意义的 raster
  时间；本轮验收只跑四个质量门禁（无头 widget 测试 + 原生构建），没有跑
  `--profile` 真机采样，因此
  **没有**得到 1080p 实机的「UI 叠加后每帧 +X ms」。要拿这个数，在带 GPU 的机器上：
  `./scripts/build_flutter_windows.ps1 -Config Release` 后用 `flutter run --profile`
  跑同一个入口，用 DevTools 的 Frame Timing 对比两份构建——两份只差一行令牌：
  `AppTokens.dark.glass.blur.realBlur` 的 `true` / `false`；同时用控制面
  `diagnostics.get` 回读引擎侧 `frame_time_ms` / `gpu_wait`，确认引擎侧数字不因
  chrome 改动而抬升。记录必须附到本节，否则该缺门保持打开。

### 2.2 可读性预算（细节级评审量出来的，不是拍脑袋）

首轮实现只在整屏缩略图上看过，逐像素放大后才暴露四类缺陷。它们现在都有一条
机器可查的预算，落在 `ui_flutter/test/design_tokens_test.dart`：

| 缺陷 | 首版实测 | 现值 | 预算（测试里断言） |
|---|---|---|---|
| 点云亮点穿透静态 chrome，11px 小字压在斑点上 | chrome 底亮度摆幅 Δ=9.0、std 2.5 | Δ=6.7、std 1.80（深色 alpha 0xD1→0xE6） | 穿透背景仍按 WCAG 计算，见下两行 |
| `textMuted` / 浅色 `accent` 小字 | 深 3.61 / 浅 4.05 / 浅 accent 4.30（<4.5） | 深 5.34、浅 4.95、浅 accent 5.36 | 四组文字色压在「玻璃 × 较亮点云」合成底上 **≥4.5:1** |
| 骨架条与面板同色，等于没画 | 浅色 Δ亮度 = 1.0 | Δ=78（`0xFFC9D7E4`） | 骨架条与抬起层 **Δ亮度 ≥12** |
| 非就绪状态胶囊和玻璃分不开 | 容器 CR = 1.71（浅色 1.11） | 深 2.55；浅色改用 `pillBorder` 撑容器（2.06） | 胶囊文字 **≥4.5**，底或边 **≥2.0** |
| 玻璃只画出「上半厚度」 | 上缘 +110、下缘 +12（下缘等于没收边） | 上缘 +122、下缘 −10（深色 chrome 探针） | 上缘高光与下缘暗边 **CR > 2.5**，描边渐变竖向三段 `_rimStops` |
| 浅色噪点读成脏点 | 白玻璃上 0.03 深色颗粒（Δ≈6.9） | 0.018 / 边长 5 | 噪点振幅 **≤8 亮度单位**，且浅色 **≤** 深色 |

配套预算（同一文件）：命中区 ≥44 且 ≥ 视觉控件尺寸；圆角 `panel ≥ dock ≥ control ≥ chip`；
间距必须是 4 点栅格；动效 ≤320 ms、位移 ≤12 px 且不做横向飞入；就绪圆点等非文本信息
≥3:1；`chromeSigma` 恒为 0、`lensSigma` > 0。

出图与算法：玻璃是半透明的，所以对比度一律按「玻璃压在较亮点云上的合成色」计算，
而不是按令牌原色——这是穿透缺陷能被抓出来的唯一办法。计算用的那个较亮色
`0xFF1E5F87` 是**评审夹具颜色，不属于主题令牌**（真实点云背景由引擎侧
`render.set_background` 决定）；测试里同样以它作为最坏情况背景。


### 2.3 构图缺陷（第二轮：材质修对了还是丑，问题在布局）

把材质缺陷修完之后整屏仍然难看。按「颜色 / 间距 / 字体 / 圆角 / 阴影 / 对齐」六类
逐条对照参考级玻璃 UI 复看，问题全部出在**构图**，而且都不是对比度能测出来的：

| # | 缺陷 | 为什么丑 | 现在 |
|---|---|---|---|
| C1 | 顶栏是一条 **1652px 通宽带**，只装 2 行字 + 1 个按钮 | 视口顶部被永久遮掉一条，重心全散，读成"网页页眉"而不是浮在云上的仪器 | 拆成**左右两枚按内容收缩的胶囊**（品牌 / 动作），中间整片让给点云 |
| C2 | 面板 `left = dockThickness`，与 dock **贴死** | 两块玻璃看着像一块被切开的板，层级消失 | 新增 `sizes.floatingGap`(12)，面板让开 `dockThickness + gap` |
| C3 | 顶栏 / dock / 面板 / 状态条**全是 20–24 大圆角矩形** | 形状无层级，所有面同一个"语气" | dock 与顶栏改**胶囊**（`radii.pill`），面板留 24，卡片 12——不读文字也能分出三类面 |
| C4 | 深色 chrome 与视口同色系，全屏**只有一种蓝** | 发闷、发糊，没有仪器的指针感 | 引入暖色 `colors.accentWarm`（引擎侧数字），与冷色 `accent`（帧率）形成一冷一暖 |
| C5 | 指标 15px、标签 11px、还夹三条竖线 | 像 debug 文本流，不像仪表 | 主指标 `metricHero` 30→**36**；标签降到 `micro`(10 / w700 / 字距 0.8) 并大写；**去掉竖线**，改用 `spacing.xl` 成组 |
| C6 | dock 垂直居中漂在边上，与面板无对齐关系 | "随手放的"，画面没有骨架 | dock 顶端 = `topBarHeight + floatingGap`，与所属面板**共享一条基线**；左身份 / 右仪表 |

`design_tokens_test.dart` 现在也守这几条：`floatingGap >= spacing.sm`、
`dockThickness == tapTarget + 2 × spacing.xs`（这条是实测抓出来的——原来 token 写 48、
rail 实际宽 56，"12 的间隙"渲染出来只剩 4）、胶囊/面板/卡片三级圆角、
`accent` 与 `accentWarm` 色相差 > 60 且饱和度足够、`metricHero / value >= 2`。
另有两个真实溢出被 `main_shell_test` 的跨尺寸×双主题遍历抓住：顶栏品牌在 390 宽
撑爆 `Row`（`Positioned` 只给 `left` 时宽度无界），以及属性面板用 `Expanded`
平铺 3 张卡片在 800×600 摊不平——现在面板内容一律可滚动。


---

## 3. 材质与层级

`GlassSurface` 的绘制顺序（`glass_surface.dart`）：

```
ClipRRect(radius)
  └ (仅 lens 档) BackdropFilter(sigma)
      └ DecoratedBox: gradient(material) + border(colors.border, sizes.hairline)
                      + boxShadow(elevation)
          ├ CustomPaint（IgnorePointer + RepaintBoundary）：柔光 → 噪点 → 镜面描边
          └ child（Padding(spacing)）
```

| 层 | 深色令牌 | 浅色令牌 | 说明 |
|---|---|---|---|
| 主体渐变 | `glass.material.chromeFill`<br>`0xE61A2430 → 0xE6141D27` | `0xF5FFFFFF → 0xE6EEF4FA` | 左上→右下；深色 alpha 0xD1→0xE6 是为压掉穿透的亮点，见 §2.2 |
| 抬起层渐变 | `glass.material.chromeFillStrong`<br>`0xF0273341 → 0xF01C2632` | `0xFAFFFFFF → 0xF2F4F8FD` | 面板内卡片、圆形按钮底 |
| 浮层渐变 | `glass.material.lensFill`<br>`0xB32C3947 → 0xB3202A36` | `0xE6FFFFFF → 0xD9EDF3FA` | 与 `lensSigma` 叠加 |
| 底部遮罩 | `glass.material.scrim` `0x99030A11` | `0x66101A26` | 紧凑档溢出层 |
| 柔光扫掠 | `glass.highlight.sheen` `0xFFFFFFFF` @ `sheenOpacity` 0.07 | `0xFFFFFFFF` @ 0.28 | 浅色靠白色高光更亮一档 |
| 噪点 | `glass.highlight.noise` `0xFFFFFFFF` @ 0.03，边长 `noiseCell` 4 | `0xFF0B1A2A` @ **0.018**，边长 **5** | 单次 `drawPoints`，按尺寸缓存；浅色更收着，见 §2.2 |
| 上缘高光 | `glass.highlight.specular` `0x73FFFFFF` | `0xFFFFFFFF` | 描边渐变的第一段，见下方 `_rimStops` |
| 下缘暗边 | `glass.highlight.rim` `0xA6000308` | `0x380B1A2A` | 描边渐变的第三段；宽度 `rimWidth` 1 |

**结构常量（不属于主题可变视觉值，因此不进令牌）**：`_sheenStops = [0, 0.32, 0.72]`、
`_sheenTailRatio = 0.35`、`_noiseDensity = 0.45`、`_minNoiseCell = 2`、
`_rimStops = [0, 0.45, 1]`（竖向三段：上缘高光 → 中段透明 → 下缘暗边）。它们定义在 `glass_surface.dart` 顶部，改它们等于改材质算法。

### 阴影层级（`glass.elevation`）

| 层级 | 用在哪 | 深色 | 浅色 |
|---|---|---|---|
| `elevation.dock` | 顶栏、dock、状态条 | `0x6600050C` blur 24 spread -2 dy 10 | `0x1F1A2C42` 同几何 |
| `elevation.panel` | 浮动面板 | `0x7300050C` blur 32 spread -4 dy 14 | `0x291A2C42` 同几何 |
| `elevation.lens` | HUD、视口控制条 | `0x5900050C` blur 20 dy 8 | `0x241A2C42` 同几何 |
| `elevation.control` | 圆形图标按钮 | `0x4D00050C` blur 12 dy 4 | `0x1A1A2C42` 同几何 |

浅色主题阴影变淡是刻意的：白玻璃上的重阴影会读成「贴纸」而不是「玻璃」。

---

## 4. 色板（深 / 浅各一份，同一批语义名）

| 语义令牌 | 深色 | 浅色 | 用途 |
|---|---|---|---|
| `colors.viewport` | `0xFF060E16` | `0xFFE9EFF6` | 画布底色 / Scaffold / 系统栏 |
| `colors.border` | `0x26FFFFFF` | `0x1A0F172A` | 玻璃边缘线 |
| `colors.divider` | `0x1FFFFFFF` | `0x170F172A` | 分隔线 |
| `colors.textPrimary` | `0xFFF2F6FA` | `0xFF0C1824` | 主文本、数值 |
| `colors.textSecondary` | `0xFFA7B6C6` | `0xFF4A5A6B` | 次级说明 |
| `colors.textMuted` | `0xFF93A3B6` | `0xFF5E6E7E` | 元信息、禁用 |
| `colors.accent` | `0xFF57C2F5` | `0xFF076CA6` | 选中态、主指标、进度 |
| `colors.accentSoft` | `0x3357C2F5` | `0x240A7CBB` | 选中底色、涟漪 |
| `colors.accentWarm` | `0xFFE8A33D` | `0xFF8F510C` | **第二强调色（暖）**：只给引擎侧数字（`引擎 xx ms`）与次强调 |
| `colors.skeleton` | `0xFF354454` | `0xFFC9D7E4` | 骨架条（专用，见 §2.2） |
| `colors.pillSurface` | `0xFF596C82` | `0xFFE7EDF4` | 非就绪状态胶囊底 |
| `colors.pillBorder` | `0x66FFFFFF` | `0xFF9DB2C7` | 非就绪状态胶囊边（浅色靠边撑出容器） |
| `colors.statusReady` | `0xFF4ADE80` | `0xFF12A150` | 就绪圆点 |
| `colors.statusReadySurface` | `0xE61B3328` | `0xFFE4F7EB` | 就绪胶囊底 |
| `colors.statusReadyBorder` | `0x4D4ADE80` | `0xFFB2E6C6` | 就绪胶囊边 |
| `colors.statusReadyText` | `0xFFDCF7E6` | `0xFF0A3A22` | 就绪胶囊文字 |
| `colors.error` | `0xFFFF6B70` | `0xFFD93A3F` | 引擎错误态 |

规则：

- **只有语义名**。历史上存在过的 `chromeSurface` / `hudSurfaceTop` /
  `panelShadow` 一类的「按组件命名 + 按容器命名」双份真相已合并为
  `border` / `divider` / `text*` / `elevation.*`，不得恢复。
- 组件里出现 `Theme.of(context).brightness == Brightness.dark` 即视为**缺令牌**，
  要补令牌而不是加分支。
- 组件里出现 `Color(0x...)`、`EdgeInsets.*(数字)`、`BorderRadius.circular(数字)`、
  内联 `fontSize`、`Duration(milliseconds:)`、裸 `BoxShadow` 一律按缺陷处理
  （见 §8 自查命令）。

---

## 5. 尺度、字阶与动效

### 间距（`spacing`，深浅同值）

`xs 4` / `sm 8` / `md 12` / `lg 16` / `xl 24`。玻璃面板内边距统一 `lg`，
dock 内边距 `xs`，成组元素间隙 `md`，分组之间 `xl`。

### 圆角（`radii`，深浅同值）

| 令牌 | 值 | 用在哪 |
|---|---|---|
| `radii.chip`（`chipRadius`） | 10 | 图标按钮选中底、状态胶囊内层 |
| `radii.control` | 12 | 面板内卡片、文本点击区 |
| `radii.dock` | 20 | 顶栏、dock、状态条 |
| `radii.panel` | 24 | 浮动面板、HUD、视口控制条 |
| `radii.pill` | 999 | 骨架条、状态胶囊 |

玻璃的圆角必须**成嵌套递增**：外层 `panel 24` 里的卡片用 `control 12`，
不得出现内圆角大于外圆角。

### 尺寸（`sizes`，深浅同值）

| 令牌 | 值 | 含义 |
|---|---|---|
| `tapTarget` | 44 | 命中区下限 |
| `controlButtonSize` / `controlIconSize` | 36 / 20 | 视觉控件尺寸 |
| `hairline` | 1 | 描边与分隔线宽度 |
| `progressStroke` | 2 | 加载指示线宽 |
| `statusDot` | 7 | 状态圆点 |
| `errorIcon` | 44 | 引擎错误态图标 |
| `topBarHeight` | 48 | 顶栏高度 |
| `dockThickness` | 52 | dock 厚度：**必须等于 `tapTarget + 2 × spacing.xs`**；rail 用 `SizedBox` 钉死这个宽度，面板让位距离与状态条预留高度都按它算 |
| `floatingGap` | 12 | 浮层与浮层之间的呼吸间隙（顶栏↔rail↔面板共用一条基线） |
| `statusStripHeight` / `statusStripCollapsedHeight` | 40 / 32 | 状态条展开/折叠 |
| `panelMaxWidth` | 312 | 面板宽度上限 |
| `panelMaxHeightFactor` | 0.52 | 面板最大高度占可用高度比（深浅同值，宽屏与紧凑档共用） |
| `hudMaxWidth` | 264 | HUD 宽度上限 |
| `controlBarMaxWidth` / `debugStatsMaxWidth` | 560 / 360 | 视口控制条与其调试读数上限 |
| `controlDividerHeight` / `metricDividerHeight` | 24 / 40 | 竖线长度 |
| `placeholderBarHeight` | 10 | 骨架条高度 |
| `metricStackScaleThreshold` | 1.3 | 文本缩放超过此值改堆叠 |
| `compactBreakpoint` / `shortBreakpoint` | 900 / 620 | 见 §7 水位 |

### 字阶（`typography`，字体族 `GeoSans` + 回退 `NotoSansCJKsc`，深浅同值）

| 令牌 | 字号 / 字重 / 行高 | 用途 |
|---|---|---|
| `shellBrand` | 17 / w800 / 1.1（字距 -0.2） | 顶栏产品名 |
| `sectionTitle` | 15 / w700 / 1.2 | 面板标题 |
| `navLabel` | 13 / w500 / 1.2 | 顶栏副标题、溢出菜单行 |
| `metricHero` | 36 / w800 / 0.9 | HUD 的 FPS（主指标） |
| `metric` | 20 / w700 / 1.1 | HUD 的帧耗时 |
| `metricUnit` | 12 / w600 / 1.1 | 单位 `FPS` / `ms` |
| `value` | 15 / w700 / 1.15 | 数值 |
| `label` | 12 / w500 / 1.2 | 指标名 |
| `status` | 12 / w600 / 1.1 | 状态文本 |
| `meta` | 11 / w500 / 1.25 | 通路、GPU 名、说明 |
| `micro` | 10 / w700 / 1.2（字距 0.8） | 仪表标签（`FPS`、`帧耗时`），与数字拉开两级 |
| `brand` | 11 / w800 / 1（字距 1.2） | HUD 的 `GEOSCATTER 3D` 字标 |

### 动效（`motion`，深浅同值）

| 令牌 | 值 | 用在 |
|---|---|---|
| `fast` | 120 ms | chrome 入场（顶栏、dock、状态条） |
| `base` | 200 ms | 面板入场、表单类反馈 |
| `slow` | 320 ms | 遮罩淡入等大面积变化 |
| `standard` | `Curves.easeOutCubic` | 常规位移 |
| `emphasized` | `Curves.easeOutQuint` | 面板入场 |
| `railRise` | 6 px | chrome 入/出场位移量 |
| `panelSlide` | `Offset(0, 10)` | 面板入场位移 |

原则：**只动 opacity 与 transform**，不动 size/layout；位移量级 ≤ 10 px，
时长 ≤ 320 ms。「small」意味着动效是提示而非表演。

---

## 6. 组件契约

| 组件 | 令牌档位 | 材质 | 关键令牌 | 契约 |
|---|---|---|---|---|
| 顶栏品牌胶囊 `top_bar` | chrome | `GlassSurface` | `topBarHeight` / **`radii.pill`** / `elevation.dock` / `motion.fast` / `sizes.floatingGap` | **按内容收缩**，不再通宽；`宽 = 视口宽 × 上限`，标题过长用 ellipsis |
| 顶栏动作胶囊 `top_actions` | chrome | `GlassSurface` | 同上 | 只放主题切换；**没有 `AppThemeScope` 时整枚胶囊不渲染**（空玻璃泡比没有更难看）|
| 工作区 dock `dock_*` | chrome | `GlassSurface` | `dockThickness` / **`radii.pill`** / `spacing.xs` / `tapTarget` | **顶端与所属面板对齐**（`panelTop = topBarHeight + floatingGap`），不再垂直居中；选中态 = `accent` 前景 + `accentSoft` 底 |
| 溢出入口 `dock_more` | chrome | 同上 | — | 仅紧凑档出现，开合 `compact_tool_sheet` |
| 浮动面板 `left_project_drawer` / `right_property_drawer` | chrome | `GlassSurface` + `GlassSurface(strong)` 卡片 | `panelMaxWidth` / `panelMaxHeightFactor` / `radii.panel` / `elevation.panel` / `motion.base` / `floatingGap` | 与 dock 之间空出 `floatingGap`，**不许贴死**；可关闭；开合不改变视口尺寸；同一时刻最多一个；内容一律可滚动（卡片不许用 `Expanded` 平铺，矮窗口会摊不平而溢出）|
| 底部状态条 `status_strip(_collapsed)` | chrome | `GlassSurface` | `statusStripHeight` / `statusStripCollapsedHeight` / `spacing.xl` | **左身份 / 右仪表**：状态与通路靠左，LOD 居中，数字组靠右成组；折叠只切密度，遥测字段不丢 |
| 遥测 HUD `telemetry_hud` | lens | `GlassSurface(tier: lens)` | `hudMaxWidth` / `radii.panel` / `lensSigma` / `elevation.lens` | 全部指标在窄容器下改堆叠（`metricStackScaleThreshold`） |
| 视口控制条 | lens | `GlassSurface(tier: lens)` + 圆形 `GlassSurface(strong)` | `controlBarMaxWidth` / `lensSigma` / `elevation.control` | `controlInsets` 由 MainShell 下发，避免压在 dock 上 |
| 状态胶囊 / 状态标签 | — | `DecoratedBox` | 就绪 `statusReady*`；非就绪 `pillSurface` / `pillBorder`；`radii.pill` / `statusDot` | 颜色只表达状态，不表达品牌 |
| 骨架条 | — | `DecoratedBox` | `skeleton` / `placeholderBarHeight` / `radii.pill` | 占位不代表数据 |

**主题切换** 是唯一的呈现层交互状态，由 `AppThemeController`
（`theme/app_theme.dart`）经 `AppThemeScope` 下发；它不持有任何业务状态，
点云 / 相机 / 渲染参数仍归 `GeoScatter3dService`（R1）。

---

## 7. 适配水位

| 水位 | 判据 | 行为 |
|---|---|---|
| 宽屏（Windows 桌面） | 宽度 ≥ `sizes.compactBreakpoint`(900) | 顶栏 + 左右垂直 dock + 底部状态条；面板贴 dock 内侧 |
| 窄窗口 / 平板 | 宽度 < 900 | 左右 dock 合并为底部单条水平 dock，右侧工具进 `compact_tool_sheet`；面板改底部浮层，高度封顶为可用高度 × `panelMaxHeightFactor`(0.52)；**顶栏只显示品牌**（分区名交给面板标题，通宽横幅在竖屏是噪声）|
| 矮窗 | 高度 < `sizes.shortBreakpoint`(620) | 状态条默认折叠（用户仍可展开） |
| 手机竖屏（Android arm64） | 宽度 < 900 且高度 >> 宽度 | 同「窄窗口」；`SafeArea` 让开刘海与手势条，`AnnotatedRegion<SystemUiOverlayStyle>` 按主题给系统栏配色 |
| 大字体 | `textScaler` > 1.3 | 指标改堆叠；面板内容用 `ListView` 滚动而非压缩 |

三档都必须**无 RenderFlex overflow**，由 `test/main_shell_test.dart` 的
1668×944 / 800×600 / 360×640 / 390×844 与 200% 文字缩放用例守着。

---

## 8. 自查命令

```powershell
cd ui_flutter

# 1) 组件层不允许出现硬编码视觉值（应无输出）
grep -rn "Color(0x\|Colors\.[a-z]\|EdgeInsets\.[a-z]*([0-9]\|BorderRadius\.circular([0-9]\|fontSize: [0-9]\|Duration(milliseconds\|BoxShadow(\|fontWeight: FontWeight" lib/src/widgets lib/src/layouts lib/main.dart

# 2) 不允许出现旧的按容器命名的令牌（应无输出）
grep -rn "tokens\.effects\|hudSurface\|chromeSurface\|chromeText\|panelShadow\|shellHeaderHeight\|shellFooter" lib test

# 3) 静态 chrome 不许挂实时模糊
flutter test test/main_shell_test.dart --plain-name "static chrome"

# 3b) 可读性/材质/尺度/构图预算（对比度、穿透、骨架、描边两头、栅格、动效量级、
#     floatingGap、dockThickness 推导、冷暖双强调、hero 跳跃）
flutter test test/design_tokens_test.dart

# 3c) 跨尺寸 × 双主题遍历：每个浮层都开一遍，任何 RenderFlex 溢出都会红
flutter test test/main_shell_test.dart --plain-name "overflow-free across sizes"

# 4) 全量门禁
flutter test && dart analyze
```

---

## 9. 评审证据怎么再生（一次性，不落仓库）

设计评审用的渲染证据是**临时产物**：按 R4 只写进仓库根 `tmp/design-evidence/`，
收口即删（`rm -rf tmp/design-evidence`），**不入库 golden 基线**。要重新出图：

1. 在 `ui_flutter/test/` 放一个一次性 `zz_tmp_visual_capture_test.dart`，把
   `MainShell(viewport: <假点云 CustomPaint>)` 包进
   `MaterialApp(theme: buildAppTheme(AppTokens.light, Brightness.light))`（深色同理），
   用 `tester.view.physicalSize` 逐档设成 1668×944 / 800×600 / 390×844；
2. `expectLater(find.byType(MaterialApp), matchesGoldenFile(Uri.file('<绝对路径>.png')))`
   —— 必须给绝对路径：`LocalFileComparator` 会把相对路径按**测试文件目录**解析，
   结果写进 `ui_flutter/tmp/`（违反 R4）；跑的时候加 `--update-goldens`；
3. 无头测试默认用占位字体（中文全是豆腐块、图标全是方框），所以 `setUpAll` 里要用
   `ui.loadFontFromList` 按同名注册 `GeoSans`(Roboto)、`NotoSansCJKsc`、`MaterialIcons`；
   该 API 不能指定 weight，图里的粗体按常规字重出图——**字重层级看令牌，别看证据图**；
4. 评审结束删除该测试文件与 `tmp/design-evidence/`，然后**重跑 §8 全部门禁**
   （删过文件不许引用删除前的绿色结果）。
