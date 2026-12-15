---
name: "GeoScatter3D"
description: "Windows 和 Android 共用的 Mac 风格浅色点云工作台"
colors:
  viewport: "#F1F3F7"
  plate: "#F8F9FB"
  bar: "#F4F5F7"
  field: "#FFFFFF"
  divider: "#DEE0E5"
  border: "#CACDD4"
  text-primary: "#1D1D1F"
  text-secondary: "#444750"
  text-muted: "#606570"
  accent: "#0064D3"
  on-accent: "#FFFFFF"
  accent-soft: "#DCEBFF"
  accent-warm: "#984B00"
  status-ready: "#177658"
  error: "#B52222"
  dark-viewport: "#181C1F"
  dark-plate: "#242529"
  dark-bar: "#202125"
  dark-field: "#323338"
  dark-divider: "#3B3C40"
  dark-border: "#51535B"
  dark-text-primary: "#F5F5F7"
  dark-text-secondary: "#C9CBD2"
  dark-text-muted: "#AEB2BD"
  dark-accent: "#83BDFF"
  dark-on-accent: "#0A203D"
  dark-accent-soft: "#1F3A5A"
  dark-accent-warm: "#F2C181"
  dark-status-ready: "#55D6BF"
  dark-error: "#FF9994"
typography:
  micro:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "0.08px"
  meta:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "0px"
  status:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "0px"
  nav-label:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "13px"
    fontWeight: 700
    lineHeight: 1.35
    letterSpacing: "0px"
  label:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "0px"
  body:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.45
    letterSpacing: "0px"
  row-value:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "0px"
  value:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "14px"
    fontWeight: 700
    lineHeight: 1.35
    letterSpacing: "0px"
  section-title:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "15px"
    fontWeight: 700
    lineHeight: 1.28
    letterSpacing: "0px"
  panel-title:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "18px"
    fontWeight: 700
    lineHeight: 1.24
    letterSpacing: "-0.25px"
  shell-brand:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "16px"
    fontWeight: 700
    lineHeight: 1.2
    letterSpacing: "0px"
  crumb-current:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "0px"
  metric-unit:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "0.08px"
  metric:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "18px"
    fontWeight: 700
    lineHeight: 1.25
    letterSpacing: "0px"
  metric-hero:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "21px"
    fontWeight: 700
    lineHeight: 1.25
    letterSpacing: "0px"
  gizmo-label:
    fontFamily: "GeoSans, NotoSansCJKsc"
    fontSize: "12px"
    fontWeight: 700
    lineHeight: 1.1
    letterSpacing: "0.08px"
rounded:
  chip: "6px"
  control: "9px"
  segment: "7px"
  card: "12px"
  panel: "0px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
  xxl: "32px"
components:
  button-primary:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.on-accent}"
    typography: "{typography.nav-label}"
    rounded: "{rounded.control}"
    padding: "0px 12px"
    height: "34px"
  button-empty:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.on-accent}"
    typography: "{typography.value}"
    rounded: "{rounded.control}"
    height: "48px"
    width: "136px"
  button-outline:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.body}"
    rounded: "{rounded.control}"
    padding: "4px 12px"
    height: "34px"
  button-outline-dense:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.label}"
    rounded: "{rounded.control}"
    padding: "4px 8px"
    height: "34px"
  button-outline-disabled:
    backgroundColor: "{colors.bar}"
    textColor: "{colors.text-muted}"
    typography: "{typography.body}"
    rounded: "{rounded.control}"
    padding: "4px 12px"
    height: "34px"
  tool-selected:
    backgroundColor: "{colors.accent-soft}"
    textColor: "{colors.accent}"
    rounded: "{rounded.control}"
    size: "36px"
  field-number:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.row-value}"
    rounded: "{rounded.control}"
    padding: "8px 12px"
  nav:
    backgroundColor: "{colors.plate}"
    textColor: "{colors.text-secondary}"
    typography: "{typography.label}"
    height: "56px"
  nav-selected:
    backgroundColor: "{colors.accent-soft}"
    textColor: "{colors.accent}"
    typography: "{typography.nav-label}"
    rounded: "{rounded.card}"
  segment:
    textColor: "{colors.text-secondary}"
    typography: "{typography.label}"
    rounded: "{rounded.segment}"
    height: "32px"
  segment-selected:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.nav-label}"
    rounded: "{rounded.segment}"
    height: "32px"
  status-tag:
    textColor: "{colors.accent}"
    typography: "{typography.metric-unit}"
  map-selector:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.value}"
    rounded: "{rounded.control}"
    padding: "8px 12px"
    height: "38px"
  slider-track:
    backgroundColor: "{colors.accent}"
    height: "4px"
  slider-inactive:
    backgroundColor: "{colors.border}"
    height: "4px"
  legend:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.meta}"
    rounded: "{rounded.control}"
    padding: "8px 12px"
    width: "248px"
  selection:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.value}"
    rounded: "{rounded.control}"
  inspector:
    backgroundColor: "{colors.plate}"
    textColor: "{colors.text-primary}"
    typography: "{typography.panel-title}"
    rounded: "{rounded.panel}"
    padding: "12px 16px"
    width: "348px"
  diagnostics:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.body}"
    rounded: "{rounded.card}"
    padding: "{spacing.lg}"
    width: "288px"
  notice:
    backgroundColor: "{colors.field}"
    textColor: "{colors.text-primary}"
    typography: "{typography.body}"
    rounded: "{rounded.card}"
    padding: "8px 12px"
    width: "480px"
---

# Design System: GeoScatter3D

## Overview

**Creative North Star: "浅色制图工作台"**

GeoScatter3D 的 Flutter 界面采用 Mac 风格的浅色工具栏和检查器。雾白画布衬出地形，深灰文字标清参数，系统蓝标明操作和当前位置。宽屏把文件名与源点数放在窗口中轴，用户调整参数时仍能确认正在看的数据。

Windows 和 Android 共用一套字阶、读数和操作顺序。手机把常用工具移到拇指可及的底部，平板和宽窗口在视口两侧安排导航与检查器。用户可切换深色外观。经典 Windows 多视图模式单独维护。

**Key Characteristics**

- 工具栏以浅灰渐变和细线划分边界，等高线标记与打开操作共用蓝色。
- 检查器在同一块浅色底板上排列分组，白色分段选择面和滑块提示可调位置。
- 数值使用等宽数字，视口色标与检查器共用着色字段和范围。

## Colors

`ui_flutter/lib/src/theme/app_tokens.dart` 定义两套颜色。上方无前缀的名称对应默认浅色，`dark-` 对应深色。组件示例采用浅色。切换主题只改变界面颜色，控件尺寸和文字排版保持一致。

### Primary

- **系统蓝**（`accent`）用于等高线标记、主操作、键盘焦点、已选方向和滑杆有效区间。实心蓝底配专用前景色（`on-accent`）。
- **选中底色**（`accent-soft`）托住已选的导航项和工具图标。检查器里的分段选择用明亮的底面和加粗文字，蓝色留给工具导航。

### Secondary

- **就绪绿**（`status-ready`）配合状态文字或成功图标。**琥珀色**（`accent-warm`）提示诊断中的引擎耗时。
- **错误红**（`error`）用于图标和轮廓。行内错误用 12% 的红色铺底，正文保留主文字色。

### Neutral

- **雾白画布**（`viewport`）用于视口占位和缺少有效背景回读时的填充。**浅灰栏**（`bar`）承载固定工具，**面板底色**（`plate`）承载检查器和底部导航，**字段底色**（`field`）承载输入、常规按钮和浮动读数。
- **分隔线**（`divider`）划分区域，**轮廓线**（`border`）勾勒控件。**主字、次字与注释**（`text-primary`、`text-secondary`、`text-muted`）依次用于标题和数值、字段名称、刻度与说明。

**The 界面与场景分色 Rule.** 切换外观时保留场景背景、色表与数值范围。筛选只改变点的可见性，色标沿用全局范围。

Flutter 启动引擎时单独设置雾白背景、地形色表（索引 9）和点大小（2.0 px）。雾白与浅色画布同色。视口边缘跟随引擎回读的背景色。背景预设依次为雾白、石墨、深场、中性和纯黑，定义见 `ui_flutter/lib/src/theme/app_render_presets.dart`。

## Typography

GeoSans 配合 NotoSansCJKsc 中文回退。仅使用常规（400）与粗体（700）。下文 px 为 Flutter 逻辑像素，尺寸按默认文字缩放列出。数值样式启用等宽数字（`tnum`），字距为零。

| 用途 | 字阶 | 使用方式 |
| --- | --- | --- |
| 文件与品牌 | `crumb-current`、`shell-brand` | 文件名用 14 px 数值样式加粗，下方排源点数。产品名为 16 px 粗体。 |
| 面板与分组 | `panel-title`、`section-title` | 面板标题为 18 px，字距收紧 0.25 px。分组标题为 15 px。 |
| 正文与导航 | `body`、`label`、`nav-label` | 14 px 正文行高为字号的 1.45 倍。13 px 标签在选中时加粗。 |
| 字段与统计 | `row-value`、`value`、`metric`、`metric-hero` | 字段与当前参数均为 14 px，当前值加粗。点数和帧耗时用 18 px，诊断帧率用 21 px。 |
| 刻度与状态 | `meta`、`status`、`micro`、`metric-unit`、`gizmo-label` | 均为 12 px。前两种使用等宽数字，其余字距增加 0.08 px，轴向标签加粗。 |

**The 读数可核对 Rule.** 分开标注源点数与当前绘制点数。缺少读数时显示“—”，正在拖动的参数标明“草稿”。

## Layout

按安全区内的宽高排布。顶栏至少高 56 px。常规布局左右留 16 px，紧凑布局留 8 px。放大文字时，顶栏和状态条可增高，侧栏可加宽。

| 条件 | 布局 |
| --- | --- |
| 宽度至少 720 px，或宽度至少 560 px 且高度低于 540 px | 左栏宽 68 px，工具项高 48 至 64 px。右侧检查器宽 320 px，窗口达到 1100 px 后宽 348 px，始终不超过窗口宽度的 47%。 |
| 其余窗口 | 底部导航高 56 px。检查器从下方展开，通常占去除顶栏、导航和状态条后高度的 54%，空间紧张时最多占 59%，最高 496 px。 |
| 高度低于 600 px | 状态条默认收起。紧凑布局可在状态条切换色标显示。 |
| 键盘打开或高度低于 320 px | 已打开的检查器向上扩展至安全区顶部，下沿避开键盘。 |

Android 和紧凑布局的状态条至少高 48 px。其他布局展开高 34 px，收起高 32 px。常规布局按文字缩放折算后，在宽度达到 620 px 时显示产品名和“打开点云”，达到 870 px 时居中显示文档名。较窄时文件名靠左，过长时省略，工具提示保留完整名称。

检查器的固定标题栏在侧边至少高 48 px，在底部至少高 52 px。正文独立滚动，左右留 16 px，上下留 12 px。分组线两侧各留 12 px，组内间距用 8 px，标签与读数间用 4 px。字段行折算后不足 238 px，或允许换行的值超过 24 个字符时，改为上下排列。

## Elevation & Depth

固定检查器采用实底和细线。顶栏上沿在栏底色中混入 55% 的字段底色，向下过渡至栏底色。投影集中在可按下的控件和浮动读数。下表列出黑色投影的纵向偏移、模糊半径与不透明度。

| 对象 | 偏移 | 模糊 | 不透明度 |
| --- | --- | --- | --- |
| 工具按钮组 | 1 px | 3 px | 4.5% |
| 常规按钮与色表选择器 | 1 px | 2 px | 16/255 |
| 分段选择面 | 1 px | 3 px | 34/255 |
| 视口色标与拾取摘要 | 2 px | 10 px | 7.5% |
| 性能诊断 | 4 px | 16 px | 14% |

滑块用圆形柔影，模糊标准差为 1.4 px。按下时偏移由 1 px 增至 1.5 px，不透明度由 16% 增至 21%。顶栏主按钮、浮动消息、工作台通知和桌面色表菜单分别使用 Material 层级 1、3、4 和 8。

**The 浮动读数实底 Rule.** 色标、拾取摘要和性能诊断使用不透明的字段底色，保持文字在明暗地形上都清晰。

## Shapes

固定面板用直角（`panel`）。色带预览与提示用 6 px 圆角（`chip`），分段选择面用 7 px（`segment`），输入框、按钮和色标底板用 9 px（`control`），导航选中底板、错误提示和诊断用 12 px（`card`）。工具按钮组用 11 px 圆角。常规边线宽 1 px。

等高线标记共用 `ContourMark` 的矢量路径，常规顶栏用 28 px，紧凑顶栏用 26 px，宽度不足 350 px 的紧凑顶栏省略标记。工具图标在 24 单位网格内用 1.8 单位圆头线条绘制。

## Components

### 打开与导出

顶栏“打开点云”用蓝色轻渐变和 18 px 文件夹图标，悬停时上沿提亮，按下时整体加深。按钮默认可见高度为 34 px，紧凑时只显示文件夹图标。空视口保留“选择文件”。带边框的导出按钮在 Windows 至少高 34 px，在 Android 至少高 48 px。禁用时改用栏底色与注释色，并撤去投影。

“数据与导出”区分本地文件、数据包与内置示例。点云导出保留全部源点和原始坐标。单点命中或得到区域结果后显示“导出分析 CSV”。

### 工具和检查器

工具按钮在 48 px 触控区内放置 36 px 底板和 19 px 图标。导航图标为 23 px，名称随选中态加粗。Windows 支持 Ctrl+O 打开文件、Ctrl+1 至 Ctrl+3 切换工具。Esc 和 Android 返回键可关闭诊断或检查器。

检查器从右侧或下方滑入并淡显（190 ms）。视口同步平移，必要时等比缩小，拾取区域跟随变换。切换分区时正文淡换（140 ms），从首行开始。启用系统减少动效后，检查器、视口、分段和命中标记的过渡时长归零。

### 分段、滑杆与输入

着色字段和点形状共用灰色分段底槽。内缩 2 px，单元在 Windows 至少高 32 px，在 Android 至少高 48 px。切换时只有选择面滑动（110 ms），文字和触控区保持原位。浅色选择面为白色，深色选择面在字段底色中混入 15% 白色。

滑杆以 4 px 轨道连接两端。白色滑块带 0.75 px 柔边，Windows 直径为 16 px，Android 为 20 px。点大小范围为 0.5 至 8 px，高程夸张范围为 0.1 至 4 倍。拖动时在右侧显示草稿，松手提交后再显示回读值。

数值框在框外标注上下界，聚焦时用 1.5 px 蓝色轮廓，文本选区用 28% 蓝色。Android 输入区至少高 48 px。高对比度下加强数值框、常规按钮、滑块和分段选择面的边界。

### 色表与色标

色表选择器并列显示预览、名称和索引，内容区折算宽度不足 230 px 时分两行。Android 和宽度低于 720 px 的窗口使用底部列表，最高占屏幕的 78%。其余窗口弹出与选择器同宽的菜单。选中项有蓝色文字和勾选标记。

色标和预览共用 `ui_flutter/lib/src/theme/app_colormaps.dart` 的十组色锚点。色标最大宽度为 248 px，紧凑时为 202 px。优先显示字段和端点，有余地再显示色表名和中间刻度。上下界相等时仅显示一种颜色和一个读数。打开显示设置后，若视口放不下色标，有效范围移至色表下方。

紧凑布局中，检查器或诊断面板展开、视口空间不足、画布为空或色阶无效时，底栏的色标按钮灰显，提示“当前视图不显示色标”。收起面板且显示条件恢复后，沿用用户上次选择的显示或隐藏状态。

### 视角、拾取与反馈

拖动旋转视角。鼠标右键或中键拖动平移，滚轮缩放。双指可平移和缩放。六向导航保留正负号，Windows 占 124 px 见方，Android 占 152 px 见方。

命中时蓝色圆环收缩并淡出（180 ms）。点按拾取摘要可查看完整坐标。区域统计按 X、Y 上下界成对输入，底部检查器默认折叠该组。工作台通知不拦截取点，成功提示显示 2 秒，错误提示显示 5 秒。

## Do's and Don'ts

### Do

- **Do** 保持“数据、显示、分析”的顺序，空间不足时保留图标和可访问名称。
- **Do** 在导出操作附近写明文件内容，区分全部源点和分析结果。
- **Do** 用文字区分“未命中”和“查询失败”，失败时给出原因。

### Don't

- **Don't** 不要用界面蓝色替换数据色带，或随主题切换场景背景。
- **Don't** 不要把未回读的数值写成零，或把内置示例标作用户文件。
- **Don't** 不要为适应窄屏而拉伸点云或压缩数字字宽。
