import 'package:flutter/material.dart';

/// GeoScatter3D 的语义视觉令牌（「悬浮仪器岛 · Liquid Glass」）。
///
/// Widget 只描述结构；颜色、间距、圆角、材质、渐变、阴影、动效时长与字体统一
/// 从这里读取。数值基准是 `examples/GeoScatter3D_LiquidGlass/` 的设计方案
/// （`DESIGN_SPEC.md` §3/§4 + `interactive_prototype.html` 的 CSS），规范正文见
/// `docs/frontend-design-system.md`。
///
/// 与设计稿的两处**有意偏差**（都写进了 `design_tokens_test` 的预算）：
/// 1. 稿中 `--muted/--sub`（`#758FA4`/`#8697A3`）与浅色 `--accent`（`#126E9F`）
///    在「半透玻璃 + 背后深色点云」的最坏合成底色上只有 3.0–4.4:1，不满足
///    设计稿 §9「大面积高亮点云上文本可读」；这里沿同色相加深到 >=4.5:1。
/// 2. 稿中 47px 的 rail 按钮与 39px 的图标按钮低于无障碍 44dp 下限，命中区
///    用 [AppSizeTokens.tapTarget] 兜底（视觉尺寸照稿，触摸热区不小于 44）。
///
/// 令牌按主题各一份：[dark] 与 [light]，由 `ThemeMode` 在调用时解析。
/// Widget 不允许出现 `Theme.of(context).brightness == Brightness.dark` 分支。
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.colors,
    required this.spacing,
    required this.radii,
    required this.sizes,
    required this.typography,
    required this.glass,
    required this.motion,
  });

  /// 间距阶梯：设计稿 §3 推荐 4 / 8 / 12 / 16 / 24 / 32。
  static const AppSpacingTokens _spacing = AppSpacingTokens(
    xs: 4,
    sm: 8,
    md: 12,
    lg: 16,
    xl: 24,
    xxl: 32,
  );

  /// 圆角层级：卡片 18 < rail 24 < 顶栏 23?? 见 [AppRadiusTokens] 注释。
  static const AppRadiusTokens _radii = AppRadiusTokens(
    chip: 11,
    control: 13,
    segment: 9,
    card: 18,
    dock: 24,
    topBar: 23,
    panel: 27,
    pill: 999,
  );

  /// 与主题无关的几何量（设计稿 CSS 像素 = Flutter 逻辑像素，dpr 1）。
  static const AppSizeTokens _sizes = AppSizeTokens(
    hudMaxWidth: 264,
    controlBarMaxWidth: 560,
    debugStatsMaxWidth: 360,
    tapTarget: 44,
    statusDot: 7,
    hairline: 1,
    progressStroke: 2,
    errorIcon: 44,
    controlDividerHeight: 24,
    controlButtonSize: 39,
    controlIconSize: 20,
    metricDividerHeight: 40,
    metricStackScaleThreshold: 1.3,
    topBarHeight: 66,
    topBarHeightCompact: 62,
    topBarHeightPhone: 57,
    edgeInset: 24,
    edgeInsetCompact: 15,
    topInset: 22,
    bottomInset: 22,
    bottomInsetCompact: 16,
    bottomInsetPhone: 13,
    topInsetCompact: 15,
    dockThickness: 62,
    railItemWidth: 48,
    railItemHeight: 58,
    railPadding: 7,
    railPaddingY: 10,
    railGap: 7,
    railIconSize: 21,
    contextCardWidth: 252,
    gizmoSize: 102,
    gizmoSizeCompact: 90,
    gizmoSizePhone: 80,
    gizmoCoreSize: 31,
    panelWidth: 340,
    panelWidthNarrow: 324,
    panelHeightCompact: 345,
    panelHeightPhone: 320,
    panelBottomInset: 92,
    panelPaddingX: 21,
    panelPaddingY: 23,
    panelMaxHeightFactor: 0.62,
    placeholderBarHeight: 10,
    compactBreakpoint: 900,
    phoneBreakpoint: 620,
    narrowBreakpoint: 1100,
    shortBreakpoint: 620,
    floatingGap: 23,
    railTopGap: 27,
    cardTopGap: 34,
    gizmoTopGap: 40,
    cardGap: 25,
    sideGapWide: 33,
    sideGapNarrow: 27,
    // 稿 @899 与 @620 的导航球/浮层比通用内缩再多让几 px（right:25/18 与 24/18）。
    gizmoInsetExtraCompact: 10,
    gizmoInsetExtraPhone: 3,
    fabInsetExtraCompact: 9,
    fabInsetExtraPhone: 3,
    gizmoTopGapPhone: 29,
    fabBottomGap: 29,
    panelBottomGap: 17,
    mobileNavGap: 9,
    mobileNavHeight: 38,
    statusStripHeight: 53,
    statusStripHeightCompact: 47,
    statusStripHeightPhone: 44,
    statusStripCollapsedHeight: 32,
    statusStripPaddingX: 18,
    statusGap: 20,
    statusGapCompact: 12,
    iconButtonPhone: 35,
    segmentHeight: 34,
    swatchHeight: 48,
    sliderTrackHeight: 6,
    sliderThumbSize: 16,
    statCardPadding: 16,
    noticePadding: 12,
    rowPaddingY: 12,
    sectionGapY: 18,
    footerPaddingY: 13,
    buttonHeight: 40,
    fabPadding: 6,
    // 稿 `.viewport-fab` 按钮 pitch 43 = 39 视觉 + 4；命中盒已 44，
    // 间隙取 0 才最接近（pitch 44，Δ+1），原来的 4 会累计到 Δ+5/枚。
    fabGap: 0,
    iconGap: 2,
    brandMarkAngleDegrees: -12,
    statusDividerHeight: 19,
    topBarPadding: 17,
    topBarPaddingPhone: 11,
    brandMarkSize: 38,
    brandMarkSizePhone: 33,
    brandNamePhone: 14,
    brandSubPhone: 8,
    pointSizeMin: 0.5,
    pointSizeMax: 8,
    pointSizeStep: 0.1,
    heightMultMin: 0.1,
    heightMultMax: 4,
    heightMultStep: 0.05,
    histogramHeight: 84,
    grabHandleWidth: 40,
    grabHandleHeight: 4,
  );

  /// 字体阶梯同样与主题无关（颜色由 [AppColorTokens] 提供）。
  static const AppTypographyTokens _typography = AppTypographyTokens(
    micro: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 10,
      fontWeight: FontWeight.w700,
      height: 1.2,
      letterSpacing: 1.8,
    ),
    brand: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 10,
      fontWeight: FontWeight.w700,
      height: 1,
      letterSpacing: 2.3,
    ),
    metricHero: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 24,
      fontWeight: FontWeight.w800,
      height: 0.95,
    ),
    metric: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 21,
      fontWeight: FontWeight.w700,
      height: 1.1,
    ),
    metricUnit: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 12,
      fontWeight: FontWeight.w600,
      height: 1.1,
    ),
    value: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 13,
      fontWeight: FontWeight.w600,
      height: 1.15,
    ),
    label: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 1.2,
    ),
    meta: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 10,
      fontWeight: FontWeight.w500,
      height: 1.3,
    ),
    status: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 13,
      fontWeight: FontWeight.w700,
      height: 1.1,
    ),
    shellBrand: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 18,
      fontWeight: FontWeight.w700,
      height: 1.1,
      letterSpacing: -0.5,
    ),
    sectionTitle: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 11,
      fontWeight: FontWeight.w700,
      height: 1.2,
      letterSpacing: 1.15,
    ),
    navLabel: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 10,
      fontWeight: FontWeight.w500,
      height: 1.2,
      letterSpacing: 0.4,
    ),
    panelTitle: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 23,
      fontWeight: FontWeight.w700,
      height: 1.05,
      letterSpacing: -0.7,
    ),
    body: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.7,
    ),
    rowValue: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 12,
      fontWeight: FontWeight.w600,
      height: 1.2,
    ),
    contextTitle: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 19,
      fontWeight: FontWeight.w700,
      height: 1.1,
      letterSpacing: -0.6,
    ),
    gizmoLabel: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 10,
      fontWeight: FontWeight.w700,
      height: 1.1,
    ),
    gizmoCore: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 12,
      fontWeight: FontWeight.w800,
      height: 1,
    ),
    crumb: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 1.2,
    ),
    crumbCurrent: TextStyle(
      fontFamily: 'GeoSans',
      fontFamilyFallback: <String>['NotoSansCJKsc'],
      fontSize: 15,
      fontWeight: FontWeight.w600,
      height: 1.2,
    ),
  );

  /// 动效：设计稿 §4 的时长区间（hover 100-140 / press 90-130 / 抽屉 220-280 /
  /// 域切换 140-180 / 拾取标记 150-220），全部落在「提示」量级内。
  static const AppMotionTokens _motion = AppMotionTokens(
    fast: Duration(milliseconds: 120),
    base: Duration(milliseconds: 240),
    slow: Duration(milliseconds: 280),
    press: Duration(milliseconds: 110),
    crossfade: Duration(milliseconds: 160),
    flash: Duration(milliseconds: 180),
    standard: Curves.easeOutCubic,
    emphasized: Curves.easeOutQuint,
    damped: Curves.easeOutBack,
    panelSlide: Offset(0, 10),
    railRise: 8,
    pressScale: 0.975,
  );

  /// 深色主题：视口为暗场，chrome 为低明度玻璃（稿 `--surface/--plate`）。
  static const AppTokens dark = AppTokens(
    colors: AppColorTokens(
      viewport: Color(0xFF09121F),
      border: Color(0x33FFFFFF),
      divider: Color(0x1FFFFFFF),
      field: Color(0x13FFFFFF),
      plate: Color(0xD9192635),
      textPrimary: Color(0xFFF6F8FC),
      textSecondary: Color(0xFFB4C4D4),
      textMuted: Color(0xFF8CA4B8),
      accent: Color(0xFF72D2E8),
      accentSoft: Color(0x2172D2E8),
      accentWarm: Color(0xFFDCB779),
      skeleton: Color(0xFF354454),
      pillSurface: Color(0xFF596C82),
      pillBorder: Color(0x66FFFFFF),
      statusReady: Color(0xFF5CCDAA),
      statusReadySurface: Color(0xE61B3328),
      statusReadyBorder: Color(0x4D5CCDAA),
      statusReadyText: Color(0xFFDCF7E6),
      error: Color(0xFFFF6B70),
    ),
    spacing: _spacing,
    radii: _radii,
    sizes: _sizes,
    typography: _typography,
    glass: AppGlassTokens(
      material: AppMaterialTokens(
        chromeFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          // 0xD6 → 0xE2：暗档玻璃在 Turbo 亮黄/橙脊上穿透过多，
          // 状态条小字实测掉到 3.5:1（标准 C 拓到；原先的预算只测了“较亮蓝”
          // 这一种最坏背景，漏了高饱和暖色）。
          colors: <Color>[Color(0xE216202C), Color(0xE2192635)],
        ),
        chromeFillStrong: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xD9192635), Color(0xD91C2B3C)],
        ),
        lensFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xE01B2836), Color(0xE016212D)],
        ),
        scrim: Color(0x99030A11),
      ),
      blur: AppBlurTokens(
        lensSigma: 18,
        inspectorSigma: 22,
        saturate: 1.24,
        chromeSigma: 0,
        realBlur: true,
      ),
      highlight: AppHighlightTokens(
        specular: Color(0x73FFFFFF),
        rim: Color(0xA6000308),
        rimWidth: 1,
        sheen: Color(0xFFFFFFFF),
        sheenOpacity: 0.07,
        noise: Color(0xFFFFFFFF),
        noiseOpacity: 0.03,
        noiseCell: 4,
      ),
      ramps: AppRampTokens(
        brandMark: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF9CE9EF), Color(0xFF1D769B)],
        ),
        brandDot: Color(0xCCD5FFFF),
        gizmoCore: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF4BC0EB), Color(0xFF195B83)],
        ),
        gizmoHalo: Color(0x2172D2E8),
        gizmoRim: Color(0x75B8F6FF),
        sliderFill: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[Color(0xFF3A90C1), Color(0xFF82D9ED)],
        ),
        histogram: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF85DDEB), Color(0xFF2D81AC)],
        ),
        actionButton: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFFC2FAFF), Color(0xFF5AB8D8)],
        ),
        actionButtonText: Color(0xFF14445D),
        noticeEmphasis: Color(0xFFDCB779),
      ),
      elevation: AppElevationTokens(
        dock: <BoxShadow>[
          BoxShadow(
            color: Color(0x59000000),
            blurRadius: 80,
            spreadRadius: -24,
            offset: Offset(0, 24),
          ),
        ],
        panel: <BoxShadow>[
          BoxShadow(
            color: Color(0x59000000),
            blurRadius: 80,
            spreadRadius: -24,
            offset: Offset(0, 24),
          ),
        ],
        lens: <BoxShadow>[
          BoxShadow(
            color: Color(0x4000050C),
            blurRadius: 30,
            offset: Offset(0, 10),
          ),
        ],
        control: <BoxShadow>[
          BoxShadow(
            color: Color(0x3300050C),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
    ),
    motion: _motion,
  );

  /// 浅色主题：高明度玻璃（稿 `.shell.light` 的 `--surface/--plate`）。
  static const AppTokens light = AppTokens(
    colors: AppColorTokens(
      viewport: Color(0xFFE4EEF2),
      border: Color(0x38608497),
      divider: Color(0x1C2D5B6B),
      field: Color(0x0E1E4255),
      plate: Color(0xE6F9FCFE),
      textPrimary: Color(0xFF183041),
      textSecondary: Color(0xFF3E5566),
      textMuted: Color(0xFF4E6577),
      accent: Color(0xFF0F648F),
      accentSoft: Color(0x19126E9F),
      accentWarm: Color(0xFF8F510C),
      skeleton: Color(0xFFC9D7E4),
      pillSurface: Color(0x80FFFFFF),
      pillBorder: Color(0xFF7E94A8),
      statusReady: Color(0xFF0E8A44),
      statusReadySurface: Color(0xFFE4F7EB),
      statusReadyBorder: Color(0xFFB2E6C6),
      statusReadyText: Color(0xFF0A3A22),
      error: Color(0xFFD93A3F),
    ),
    spacing: _spacing,
    radii: _radii,
    sizes: _sizes,
    typography: _typography,
    glass: AppGlassTokens(
      material: AppMaterialTokens(
        chromeFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xD9F9FCFE), Color(0xD9F4F9FC)],
        ),
        chromeFillStrong: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xE6F9FCFE), Color(0xE6F2F8FC)],
        ),
        lensFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xEBFFFFFF), Color(0xEBF1F7FB)],
        ),
        scrim: Color(0x66101A26),
      ),
      blur: AppBlurTokens(
        lensSigma: 18,
        inspectorSigma: 22,
        saturate: 1.24,
        chromeSigma: 0,
        realBlur: true,
      ),
      highlight: AppHighlightTokens(
        specular: Color(0xD9FFFFFF),
        rim: Color(0x380B1A2A),
        rimWidth: 1,
        sheen: Color(0xFFFFFFFF),
        sheenOpacity: 0.28,
        noise: Color(0xFF0B1A2A),
        noiseOpacity: 0.018,
        noiseCell: 5,
      ),
      ramps: AppRampTokens(
        brandMark: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFFBFF0F5), Color(0xFF2B87AE)],
        ),
        brandDot: Color(0xCCFFFFFF),
        gizmoCore: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF3FA9D6), Color(0xFF14567C)],
        ),
        gizmoHalo: Color(0x1F126E9F),
        gizmoRim: Color(0x8FFFFFFF),
        sliderFill: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[Color(0xFF2E7FAE), Color(0xFF6FC6E2)],
        ),
        histogram: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF6FC6E2), Color(0xFF23688F)],
        ),
        actionButton: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFFB6F2FC), Color(0xFF3F9EC6)],
        ),
        actionButtonText: Color(0xFF0F3D54),
        noticeEmphasis: Color(0xFFA36C1D),
      ),
      elevation: AppElevationTokens(
        dock: <BoxShadow>[
          BoxShadow(
            color: Color(0x26253A4F),
            blurRadius: 70,
            spreadRadius: -22,
            offset: Offset(0, 22),
          ),
        ],
        panel: <BoxShadow>[
          BoxShadow(
            color: Color(0x26253A4F),
            blurRadius: 70,
            spreadRadius: -22,
            offset: Offset(0, 22),
          ),
        ],
        lens: <BoxShadow>[
          BoxShadow(
            color: Color(0x1A1A2C42),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
        control: <BoxShadow>[
          BoxShadow(
            color: Color(0x141A2C42),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
    ),
    motion: _motion,
  );

  final AppColorTokens colors;
  final AppSpacingTokens spacing;
  final AppRadiusTokens radii;
  final AppSizeTokens sizes;
  final AppTypographyTokens typography;
  final AppGlassTokens glass;
  final AppMotionTokens motion;

  @override
  AppTokens copyWith({
    AppColorTokens? colors,
    AppSpacingTokens? spacing,
    AppRadiusTokens? radii,
    AppSizeTokens? sizes,
    AppTypographyTokens? typography,
    AppGlassTokens? glass,
    AppMotionTokens? motion,
  }) {
    return AppTokens(
      colors: colors ?? this.colors,
      spacing: spacing ?? this.spacing,
      radii: radii ?? this.radii,
      sizes: sizes ?? this.sizes,
      typography: typography ?? this.typography,
      glass: glass ?? this.glass,
      motion: motion ?? this.motion,
    );
  }

  @override
  AppTokens lerp(covariant AppTokens? other, double t) {
    if (other == null) return this;
    return AppTokens(
      colors: AppColorTokens.lerp(colors, other.colors, t),
      spacing: AppSpacingTokens.lerp(spacing, other.spacing, t),
      radii: AppRadiusTokens.lerp(radii, other.radii, t),
      sizes: AppSizeTokens.lerp(sizes, other.sizes, t),
      typography: AppTypographyTokens.lerp(typography, other.typography, t),
      glass: AppGlassTokens.lerp(glass, other.glass, t),
      motion: AppMotionTokens.lerp(motion, other.motion, t),
    );
  }
}

extension AppTokensContext on BuildContext {
  /// 当前主题的令牌。必须在使用点解析（不要在 `build()` 之外缓存）。
  AppTokens get tokens =>
      Theme.of(this).extension<AppTokens>() ?? AppTokens.dark;
}

/// 颜色令牌（不含渐变，渐变见 [AppRampTokens]）。
@immutable
class AppColorTokens {
  const AppColorTokens({
    required this.viewport,
    required this.border,
    required this.divider,
    required this.field,
    required this.plate,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentSoft,
    required this.accentWarm,
    required this.skeleton,
    required this.pillSurface,
    required this.pillBorder,
    required this.statusReady,
    required this.statusReadySurface,
    required this.statusReadyBorder,
    required this.statusReadyText,
    required this.error,
  });

  /// 画布底色（视口 letterbox 与 Scaffold 背景，稿 `--bg`）。
  final Color viewport;

  /// 玻璃边缘线（稿 `--border`，暗 20% 白 / 亮 22% 蓝灰）。
  final Color border;

  /// 更弱的一条线（稿 `--faint`）：分区横线、内描边。
  final Color divider;

  /// 输入槽 / 分段控件轨道 / 徽标底（稿 `--field`）。
  final Color field;

  /// 抬起的小面（选中分段、卡片底，稿 `--plate`）。
  final Color plate;

  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;

  /// 第二个强调色（暖）：说明文字里的关键提醒与次强调，避免全屏单蓝。
  final Color accentWarm;

  /// 骨架条专用：玻璃底上要能看见"这里将有内容"。
  final Color skeleton;

  /// 中性（未就绪）状态胶囊的底与边。
  final Color pillSurface;
  final Color pillBorder;
  final Color statusReady;
  final Color statusReadySurface;
  final Color statusReadyBorder;
  final Color statusReadyText;
  final Color error;

  static AppColorTokens lerp(AppColorTokens a, AppColorTokens b, double t) {
    Color mix(Color from, Color to) => Color.lerp(from, to, t)!;
    return AppColorTokens(
      viewport: mix(a.viewport, b.viewport),
      border: mix(a.border, b.border),
      divider: mix(a.divider, b.divider),
      field: mix(a.field, b.field),
      plate: mix(a.plate, b.plate),
      textPrimary: mix(a.textPrimary, b.textPrimary),
      textSecondary: mix(a.textSecondary, b.textSecondary),
      textMuted: mix(a.textMuted, b.textMuted),
      accent: mix(a.accent, b.accent),
      accentSoft: mix(a.accentSoft, b.accentSoft),
      accentWarm: mix(a.accentWarm, b.accentWarm),
      skeleton: mix(a.skeleton, b.skeleton),
      pillSurface: mix(a.pillSurface, b.pillSurface),
      pillBorder: mix(a.pillBorder, b.pillBorder),
      statusReady: mix(a.statusReady, b.statusReady),
      statusReadySurface: mix(a.statusReadySurface, b.statusReadySurface),
      statusReadyBorder: mix(a.statusReadyBorder, b.statusReadyBorder),
      statusReadyText: mix(a.statusReadyText, b.statusReadyText),
      error: mix(a.error, b.error),
    );
  }
}

@immutable
class AppSpacingTokens {
  const AppSpacingTokens({
    required this.xs,
    required this.sm,
    required this.md,
    required this.lg,
    required this.xl,
    required this.xxl,
  });

  final double xs;
  final double sm;
  final double md;
  final double lg;
  final double xl;
  final double xxl;

  static AppSpacingTokens lerp(
    AppSpacingTokens a,
    AppSpacingTokens b,
    double t,
  ) {
    double mix(double from, double to) => from + (to - from) * t;
    return AppSpacingTokens(
      xs: mix(a.xs, b.xs),
      sm: mix(a.sm, b.sm),
      md: mix(a.md, b.md),
      lg: mix(a.lg, b.lg),
      xl: mix(a.xl, b.xl),
      xxl: mix(a.xxl, b.xxl),
    );
  }
}

/// 圆角层级（稿 §3）：卡片 14-18、按钮 12-13、rail 24、顶栏 23、面板 27。
///
/// 层级必须能嵌套：chip <= control <= card <= topBar <= dock <= panel，
/// 否则子件的圆角会顶破父件的圆角（内角"露白"）。
@immutable
class AppRadiusTokens {
  const AppRadiusTokens({
    required this.chip,
    required this.control,
    required this.segment,
    required this.card,
    required this.dock,
    required this.topBar,
    required this.panel,
    required this.pill,
  });

  /// 小徽标 / 状态胶囊内层 / tag。
  final double chip;

  /// 图标按钮、分段控件、outline 按钮。
  final double control;

  /// 分段控件的选中块（稿 `.segment` 圆角 9，比 chip 更紧）。
  final double segment;

  /// 面板内卡片、说明框、概览卡。
  final double card;

  /// 浮动 dock / 大卡片。
  final double dock;

  /// 顶栏胶囊（稿 23）。
  final double topBar;

  /// 检查器面板、HUD、视口控制条。
  final double panel;

  final double pill;

  BorderRadius get chipRadius => BorderRadius.circular(chip);
  BorderRadius get controlRadius => BorderRadius.circular(control);
  BorderRadius get segmentRadius => BorderRadius.circular(segment);
  BorderRadius get cardRadius => BorderRadius.circular(card);
  BorderRadius get dockRadius => BorderRadius.circular(dock);
  BorderRadius get topBarRadius => BorderRadius.circular(topBar);
  BorderRadius get panelRadius => BorderRadius.circular(panel);
  BorderRadius get pillRadius => BorderRadius.circular(pill);

  static AppRadiusTokens lerp(AppRadiusTokens a, AppRadiusTokens b, double t) {
    double mix(double from, double to) => from + (to - from) * t;
    return AppRadiusTokens(
      chip: mix(a.chip, b.chip),
      control: mix(a.control, b.control),
      segment: mix(a.segment, b.segment),
      card: mix(a.card, b.card),
      dock: mix(a.dock, b.dock),
      topBar: mix(a.topBar, b.topBar),
      panel: mix(a.panel, b.panel),
      pill: mix(a.pill, b.pill),
    );
  }
}

/// 几何令牌：设计稿 CSS 像素与 Flutter 逻辑像素 1:1（同一 dpr 基准）。
@immutable
class AppSizeTokens {
  const AppSizeTokens({
    required this.hudMaxWidth,
    required this.controlBarMaxWidth,
    required this.debugStatsMaxWidth,
    required this.tapTarget,
    required this.statusDot,
    required this.hairline,
    required this.progressStroke,
    required this.errorIcon,
    required this.controlDividerHeight,
    required this.controlButtonSize,
    required this.controlIconSize,
    required this.metricDividerHeight,
    required this.metricStackScaleThreshold,
    required this.topBarHeight,
    required this.topBarHeightCompact,
    required this.topBarHeightPhone,
    required this.edgeInset,
    required this.edgeInsetCompact,
    required this.topInset,
    required this.bottomInset,
    required this.bottomInsetCompact,
    required this.bottomInsetPhone,
    required this.topInsetCompact,
    required this.dockThickness,
    required this.railItemWidth,
    required this.railItemHeight,
    required this.railPadding,
    required this.railPaddingY,
    required this.railGap,
    required this.railIconSize,
    required this.contextCardWidth,
    required this.gizmoSize,
    required this.gizmoSizeCompact,
    required this.gizmoSizePhone,
    required this.gizmoCoreSize,
    required this.panelWidth,
    required this.panelWidthNarrow,
    required this.panelHeightCompact,
    required this.panelHeightPhone,
    required this.panelBottomInset,
    required this.panelPaddingX,
    required this.panelPaddingY,
    required this.panelMaxHeightFactor,
    required this.placeholderBarHeight,
    required this.compactBreakpoint,
    required this.phoneBreakpoint,
    required this.narrowBreakpoint,
    required this.shortBreakpoint,
    required this.floatingGap,
    required this.railTopGap,
    required this.cardTopGap,
    required this.gizmoTopGap,
    required this.cardGap,
    required this.sideGapWide,
    required this.sideGapNarrow,
    required this.gizmoInsetExtraCompact,
    required this.gizmoInsetExtraPhone,
    required this.fabInsetExtraCompact,
    required this.fabInsetExtraPhone,
    required this.gizmoTopGapPhone,
    required this.fabBottomGap,
    required this.panelBottomGap,
    required this.mobileNavGap,
    required this.mobileNavHeight,
    required this.statusStripHeight,
    required this.statusStripHeightCompact,
    required this.statusStripHeightPhone,
    required this.statusStripCollapsedHeight,
    required this.statusStripPaddingX,
    required this.statusGap,
    required this.statusGapCompact,
    required this.iconButtonPhone,
    required this.segmentHeight,
    required this.swatchHeight,
    required this.sliderTrackHeight,
    required this.sliderThumbSize,
    required this.statCardPadding,
    required this.noticePadding,
    required this.rowPaddingY,
    required this.sectionGapY,
    required this.footerPaddingY,
    required this.buttonHeight,
    required this.fabPadding,
    required this.fabGap,
    required this.iconGap,
    required this.brandMarkAngleDegrees,
    required this.statusDividerHeight,
    required this.topBarPadding,
    required this.topBarPaddingPhone,
    required this.brandMarkSize,
    required this.brandMarkSizePhone,
    required this.brandNamePhone,
    required this.brandSubPhone,
    required this.pointSizeMin,
    required this.pointSizeMax,
    required this.pointSizeStep,
    required this.heightMultMin,
    required this.heightMultMax,
    required this.heightMultStep,
    required this.histogramHeight,
    required this.grabHandleWidth,
    required this.grabHandleHeight,
  });

  final double hudMaxWidth;
  final double controlBarMaxWidth;
  final double debugStatsMaxWidth;
  final double tapTarget;
  final double statusDot;
  final double hairline;
  final double progressStroke;
  final double errorIcon;
  final double controlDividerHeight;
  final double controlButtonSize;
  final double controlIconSize;
  final double metricDividerHeight;
  final double metricStackScaleThreshold;
  final double topBarHeight;
  final double topBarHeightCompact;
  final double topBarHeightPhone;
  final double edgeInset;
  final double edgeInsetCompact;
  final double topInset;

  /// 底部内缩：稿 `.status` 是 bottom 22，与左右 24 不同源，不能共用。
  final double bottomInset;
  final double bottomInsetCompact;
  final double bottomInsetPhone;
  final double topInsetCompact;
  final double dockThickness;
  final double railItemWidth;
  final double railItemHeight;
  final double railPadding;

  /// 稿 `.rail` 的竖向内距是 10px（横向 7），两者不同值。
  final double railPaddingY;
  final double railGap;
  final double railIconSize;
  final double contextCardWidth;
  final double gizmoSize;
  final double gizmoSizeCompact;
  final double gizmoSizePhone;
  final double gizmoCoreSize;
  final double panelWidth;
  final double panelWidthNarrow;
  final double panelHeightCompact;
  final double panelHeightPhone;
  final double panelBottomInset;
  final double panelPaddingX;
  final double panelPaddingY;
  final double panelMaxHeightFactor;
  final double placeholderBarHeight;
  final double compactBreakpoint;
  final double phoneBreakpoint;
  final double narrowBreakpoint;
  final double shortBreakpoint;
  final double floatingGap;
  final double railTopGap;
  final double cardTopGap;
  final double gizmoTopGap;
  final double cardGap;
  final double sideGapWide;
  final double sideGapNarrow;
  final double gizmoInsetExtraCompact;
  final double gizmoInsetExtraPhone;
  final double fabInsetExtraCompact;
  final double fabInsetExtraPhone;
  final double gizmoTopGapPhone;
  final double fabBottomGap;
  final double panelBottomGap;
  final double mobileNavGap;
  final double mobileNavHeight;
  final double statusStripHeight;
  final double statusStripHeightCompact;
  final double statusStripHeightPhone;
  final double statusStripCollapsedHeight;
  final double statusStripPaddingX;
  final double statusGap;
  final double statusGapCompact;
  final double iconButtonPhone;
  final double segmentHeight;
  final double swatchHeight;
  final double sliderTrackHeight;
  final double sliderThumbSize;
  final double statCardPadding;
  final double noticePadding;
  final double rowPaddingY;
  final double sectionGapY;
  final double footerPaddingY;
  final double buttonHeight;
  final double fabPadding;
  final double fabGap;

  /// 顶栏图标按钮间隙：稿 pitch 46 = 39 视觉 + 7；44 命中盒下取 2 才等于 46。
  final double iconGap;

  /// 稿 `.mark` 的 -12° 旋转与 `.stat` 分组竖线 `--bar` 高 19。
  final double brandMarkAngleDegrees;
  final double statusDividerHeight;

  /// 稿 `.topbar padding: 0 17px`，`@620` 收成 0 11px。
  final double topBarPadding;
  final double topBarPaddingPhone;
  final double brandMarkSize;
  final double brandMarkSizePhone;
  final double brandNamePhone;
  final double brandSubPhone;

  /// 点大小滑标的取值范围（稿 01 端点标注 0.5 px / 8 px；上限只是 UI 量程，
  /// 真正的合法性由 native 判定）。
  final double pointSizeMin;
  final double pointSizeMax;
  final double pointSizeStep;
  final double heightMultMin;
  final double heightMultMax;
  final double heightMultStep;
  final double histogramHeight;
  final double grabHandleWidth;
  final double grabHandleHeight;

  static AppSizeTokens lerp(AppSizeTokens a, AppSizeTokens b, double t) {
    double mix(double from, double to) => from + (to - from) * t;
    return AppSizeTokens(
      hudMaxWidth: mix(a.hudMaxWidth, b.hudMaxWidth),
      controlBarMaxWidth: mix(a.controlBarMaxWidth, b.controlBarMaxWidth),
      debugStatsMaxWidth: mix(a.debugStatsMaxWidth, b.debugStatsMaxWidth),
      tapTarget: mix(a.tapTarget, b.tapTarget),
      statusDot: mix(a.statusDot, b.statusDot),
      hairline: mix(a.hairline, b.hairline),
      progressStroke: mix(a.progressStroke, b.progressStroke),
      errorIcon: mix(a.errorIcon, b.errorIcon),
      controlDividerHeight: mix(a.controlDividerHeight, b.controlDividerHeight),
      controlButtonSize: mix(a.controlButtonSize, b.controlButtonSize),
      controlIconSize: mix(a.controlIconSize, b.controlIconSize),
      metricDividerHeight: mix(a.metricDividerHeight, b.metricDividerHeight),
      metricStackScaleThreshold: mix(
        a.metricStackScaleThreshold,
        b.metricStackScaleThreshold,
      ),
      topBarHeight: mix(a.topBarHeight, b.topBarHeight),
      topBarHeightCompact: mix(a.topBarHeightCompact, b.topBarHeightCompact),
      topBarHeightPhone: mix(a.topBarHeightPhone, b.topBarHeightPhone),
      edgeInset: mix(a.edgeInset, b.edgeInset),
      edgeInsetCompact: mix(a.edgeInsetCompact, b.edgeInsetCompact),
      topInset: mix(a.topInset, b.topInset),
      bottomInset: mix(a.bottomInset, b.bottomInset),
      bottomInsetCompact: mix(a.bottomInsetCompact, b.bottomInsetCompact),
      bottomInsetPhone: mix(a.bottomInsetPhone, b.bottomInsetPhone),
      topInsetCompact: mix(a.topInsetCompact, b.topInsetCompact),
      dockThickness: mix(a.dockThickness, b.dockThickness),
      railItemWidth: mix(a.railItemWidth, b.railItemWidth),
      railItemHeight: mix(a.railItemHeight, b.railItemHeight),
      railPadding: mix(a.railPadding, b.railPadding),
      railPaddingY: mix(a.railPaddingY, b.railPaddingY),
      railGap: mix(a.railGap, b.railGap),
      railIconSize: mix(a.railIconSize, b.railIconSize),
      contextCardWidth: mix(a.contextCardWidth, b.contextCardWidth),
      gizmoSize: mix(a.gizmoSize, b.gizmoSize),
      gizmoSizeCompact: mix(a.gizmoSizeCompact, b.gizmoSizeCompact),
      gizmoSizePhone: mix(a.gizmoSizePhone, b.gizmoSizePhone),
      gizmoCoreSize: mix(a.gizmoCoreSize, b.gizmoCoreSize),
      panelWidth: mix(a.panelWidth, b.panelWidth),
      panelWidthNarrow: mix(a.panelWidthNarrow, b.panelWidthNarrow),
      panelHeightCompact: mix(a.panelHeightCompact, b.panelHeightCompact),
      panelHeightPhone: mix(a.panelHeightPhone, b.panelHeightPhone),
      panelBottomInset: mix(a.panelBottomInset, b.panelBottomInset),
      panelPaddingX: mix(a.panelPaddingX, b.panelPaddingX),
      panelPaddingY: mix(a.panelPaddingY, b.panelPaddingY),
      panelMaxHeightFactor: mix(a.panelMaxHeightFactor, b.panelMaxHeightFactor),
      placeholderBarHeight: mix(a.placeholderBarHeight, b.placeholderBarHeight),
      compactBreakpoint: mix(a.compactBreakpoint, b.compactBreakpoint),
      phoneBreakpoint: mix(a.phoneBreakpoint, b.phoneBreakpoint),
      narrowBreakpoint: mix(a.narrowBreakpoint, b.narrowBreakpoint),
      shortBreakpoint: mix(a.shortBreakpoint, b.shortBreakpoint),
      gizmoInsetExtraCompact: mix(
        a.gizmoInsetExtraCompact,
        b.gizmoInsetExtraCompact,
      ),
      gizmoInsetExtraPhone: mix(a.gizmoInsetExtraPhone, b.gizmoInsetExtraPhone),
      fabInsetExtraCompact: mix(a.fabInsetExtraCompact, b.fabInsetExtraCompact),
      fabInsetExtraPhone: mix(a.fabInsetExtraPhone, b.fabInsetExtraPhone),
      gizmoTopGapPhone: mix(a.gizmoTopGapPhone, b.gizmoTopGapPhone),
      floatingGap: mix(a.floatingGap, b.floatingGap),
      railTopGap: mix(a.railTopGap, b.railTopGap),
      cardTopGap: mix(a.cardTopGap, b.cardTopGap),
      gizmoTopGap: mix(a.gizmoTopGap, b.gizmoTopGap),
      cardGap: mix(a.cardGap, b.cardGap),
      sideGapWide: mix(a.sideGapWide, b.sideGapWide),
      sideGapNarrow: mix(a.sideGapNarrow, b.sideGapNarrow),
      fabBottomGap: mix(a.fabBottomGap, b.fabBottomGap),
      panelBottomGap: mix(a.panelBottomGap, b.panelBottomGap),
      mobileNavGap: mix(a.mobileNavGap, b.mobileNavGap),
      mobileNavHeight: mix(a.mobileNavHeight, b.mobileNavHeight),
      statusStripHeight: mix(a.statusStripHeight, b.statusStripHeight),
      statusStripHeightCompact: mix(
        a.statusStripHeightCompact,
        b.statusStripHeightCompact,
      ),
      statusStripHeightPhone: mix(
        a.statusStripHeightPhone,
        b.statusStripHeightPhone,
      ),
      statusStripCollapsedHeight: mix(
        a.statusStripCollapsedHeight,
        b.statusStripCollapsedHeight,
      ),
      statusStripPaddingX: mix(a.statusStripPaddingX, b.statusStripPaddingX),
      statusGap: mix(a.statusGap, b.statusGap),
      statusGapCompact: mix(a.statusGapCompact, b.statusGapCompact),
      iconButtonPhone: mix(a.iconButtonPhone, b.iconButtonPhone),
      segmentHeight: mix(a.segmentHeight, b.segmentHeight),
      swatchHeight: mix(a.swatchHeight, b.swatchHeight),
      sliderTrackHeight: mix(a.sliderTrackHeight, b.sliderTrackHeight),
      sliderThumbSize: mix(a.sliderThumbSize, b.sliderThumbSize),
      statCardPadding: mix(a.statCardPadding, b.statCardPadding),
      noticePadding: mix(a.noticePadding, b.noticePadding),
      rowPaddingY: mix(a.rowPaddingY, b.rowPaddingY),
      sectionGapY: mix(a.sectionGapY, b.sectionGapY),
      footerPaddingY: mix(a.footerPaddingY, b.footerPaddingY),
      buttonHeight: mix(a.buttonHeight, b.buttonHeight),
      fabPadding: mix(a.fabPadding, b.fabPadding),
      fabGap: mix(a.fabGap, b.fabGap),
      iconGap: mix(a.iconGap, b.iconGap),
      brandMarkAngleDegrees: mix(
        a.brandMarkAngleDegrees,
        b.brandMarkAngleDegrees,
      ),
      statusDividerHeight: mix(a.statusDividerHeight, b.statusDividerHeight),
      topBarPadding: mix(a.topBarPadding, b.topBarPadding),
      topBarPaddingPhone: mix(a.topBarPaddingPhone, b.topBarPaddingPhone),
      brandMarkSize: mix(a.brandMarkSize, b.brandMarkSize),
      brandMarkSizePhone: mix(a.brandMarkSizePhone, b.brandMarkSizePhone),
      brandNamePhone: mix(a.brandNamePhone, b.brandNamePhone),
      brandSubPhone: mix(a.brandSubPhone, b.brandSubPhone),
      pointSizeMin: mix(a.pointSizeMin, b.pointSizeMin),
      pointSizeMax: mix(a.pointSizeMax, b.pointSizeMax),
      pointSizeStep: mix(a.pointSizeStep, b.pointSizeStep),
      heightMultMin: mix(a.heightMultMin, b.heightMultMin),
      heightMultMax: mix(a.heightMultMax, b.heightMultMax),
      heightMultStep: mix(a.heightMultStep, b.heightMultStep),
      histogramHeight: mix(a.histogramHeight, b.histogramHeight),
      grabHandleWidth: mix(a.grabHandleWidth, b.grabHandleWidth),
      grabHandleHeight: mix(a.grabHandleHeight, b.grabHandleHeight),
    );
  }
}

/// 字体令牌：字号阶梯取自稿 §3（标题 22-24 / 正文 13-14 / 辅助 11-12）。
/// 颜色不在这里，由使用点从 [AppColorTokens] 取。
@immutable
class AppTypographyTokens {
  const AppTypographyTokens({
    required this.micro,
    required this.brand,
    required this.metricHero,
    required this.metric,
    required this.metricUnit,
    required this.value,
    required this.label,
    required this.meta,
    required this.status,
    required this.shellBrand,
    required this.sectionTitle,
    required this.navLabel,
    required this.panelTitle,
    required this.body,
    required this.rowValue,
    required this.contextTitle,
    required this.gizmoLabel,
    required this.gizmoCore,
    required this.crumb,
    required this.crumbCurrent,
  });

  /// 大写小标签（稿 `--eyebrow`：10px / 字距 1.8）。
  final TextStyle micro;

  /// 品牌副行 "SCIENTIFIC VIEWER"（10px / 字距 2.3）。
  final TextStyle brand;

  /// 诊断 HUD 的主指标。
  final TextStyle metricHero;

  /// 面板内数据卡的大数字（21 / w700）。
  final TextStyle metric;
  final TextStyle metricUnit;

  /// 控件标签（13 / w600）。
  final TextStyle value;
  final TextStyle label;

  /// 最弱的提示文字（10）：色表脚注、单位。
  final TextStyle meta;

  /// 状态条读数（13 / w700）。
  final TextStyle status;
  final TextStyle shellBrand;

  /// 分区标题（11 / 字距 1.15，稿 `--sec-title`）。
  final TextStyle sectionTitle;

  /// rail 图标下的中文标签（10）。
  final TextStyle navLabel;

  /// 面板标题（23 / 字距 -0.7）。
  final TextStyle panelTitle;

  /// 说明正文（12 / 行高 1.7）。
  final TextStyle body;

  /// 键值行的右值（12 / w600）。
  final TextStyle rowValue;

  /// 面包屑（14）与当前节点（15）。
  /// 概览卡标题（稿 `.context-title`：19 / w690 / 字距 -0.6）。
  final TextStyle contextTitle;

  /// 导航球方位标签（稿 `.axis i`）与中心字母（`.axis .core`）。
  final TextStyle gizmoLabel;
  final TextStyle gizmoCore;
  final TextStyle crumb;
  final TextStyle crumbCurrent;

  static AppTypographyTokens lerp(
    AppTypographyTokens a,
    AppTypographyTokens b,
    double t,
  ) {
    return AppTypographyTokens(
      micro: TextStyle.lerp(a.micro, b.micro, t)!,
      brand: TextStyle.lerp(a.brand, b.brand, t)!,
      metricHero: TextStyle.lerp(a.metricHero, b.metricHero, t)!,
      metric: TextStyle.lerp(a.metric, b.metric, t)!,
      metricUnit: TextStyle.lerp(a.metricUnit, b.metricUnit, t)!,
      value: TextStyle.lerp(a.value, b.value, t)!,
      label: TextStyle.lerp(a.label, b.label, t)!,
      meta: TextStyle.lerp(a.meta, b.meta, t)!,
      status: TextStyle.lerp(a.status, b.status, t)!,
      shellBrand: TextStyle.lerp(a.shellBrand, b.shellBrand, t)!,
      sectionTitle: TextStyle.lerp(a.sectionTitle, b.sectionTitle, t)!,
      navLabel: TextStyle.lerp(a.navLabel, b.navLabel, t)!,
      panelTitle: TextStyle.lerp(a.panelTitle, b.panelTitle, t)!,
      body: TextStyle.lerp(a.body, b.body, t)!,
      rowValue: TextStyle.lerp(a.rowValue, b.rowValue, t)!,
      contextTitle: TextStyle.lerp(a.contextTitle, b.contextTitle, t)!,
      gizmoLabel: TextStyle.lerp(a.gizmoLabel, b.gizmoLabel, t)!,
      gizmoCore: TextStyle.lerp(a.gizmoCore, b.gizmoCore, t)!,
      crumb: TextStyle.lerp(a.crumb, b.crumb, t)!,
      crumbCurrent: TextStyle.lerp(a.crumbCurrent, b.crumbCurrent, t)!,
    );
  }
}

/// 玻璃材质体系：材质配方 + 模糊预算 + 高光 + 渐变 + 阴影。
@immutable
class AppGlassTokens {
  const AppGlassTokens({
    required this.material,
    required this.blur,
    required this.highlight,
    required this.ramps,
    required this.elevation,
  });

  final AppMaterialTokens material;
  final AppBlurTokens blur;
  final AppHighlightTokens highlight;
  final AppRampTokens ramps;
  final AppElevationTokens elevation;

  /// 主题局部覆盖入口（例如弱 GPU 上把实时模糊降级掉）。
  AppGlassTokens copyWith({
    AppMaterialTokens? material,
    AppBlurTokens? blur,
    AppHighlightTokens? highlight,
    AppRampTokens? ramps,
    AppElevationTokens? elevation,
  }) {
    return AppGlassTokens(
      material: material ?? this.material,
      blur: blur ?? this.blur,
      highlight: highlight ?? this.highlight,
      ramps: ramps ?? this.ramps,
      elevation: elevation ?? this.elevation,
    );
  }

  static AppGlassTokens lerp(AppGlassTokens a, AppGlassTokens b, double t) {
    return AppGlassTokens(
      material: AppMaterialTokens.lerp(a.material, b.material, t),
      blur: AppBlurTokens.lerp(a.blur, b.blur, t),
      highlight: AppHighlightTokens.lerp(a.highlight, b.highlight, t),
      ramps: AppRampTokens.lerp(a.ramps, b.ramps, t),
      elevation: AppElevationTokens.lerp(a.elevation, b.elevation, t),
    );
  }
}

@immutable
class AppMaterialTokens {
  const AppMaterialTokens({
    required this.chromeFill,
    required this.chromeFillStrong,
    required this.lensFill,
    required this.scrim,
  });

  /// 静态 chrome（顶栏 / rail / 状态条 / 概览卡）：不叠加实时模糊（L1）。
  final LinearGradient chromeFill;

  /// 抬起层（面板内卡片、按钮底）。
  final LinearGradient chromeFillStrong;

  /// 视口浮层（控制条 / 诊断 HUD）：静态填充，比 chrome 更实。
  final LinearGradient lensFill;

  final Color scrim;

  static AppMaterialTokens lerp(
    AppMaterialTokens a,
    AppMaterialTokens b,
    double t,
  ) {
    return AppMaterialTokens(
      chromeFill: LinearGradient.lerp(a.chromeFill, b.chromeFill, t)!,
      chromeFillStrong: LinearGradient.lerp(
        a.chromeFillStrong,
        b.chromeFillStrong,
        t,
      )!,
      lensFill: LinearGradient.lerp(a.lensFill, b.lensFill, t)!,
      scrim: Color.lerp(a.scrim, b.scrim, t)!,
    );
  }
}

/// 模糊预算：只有展开的检查器允许真模糊（L2），其余全是模拟玻璃。
@immutable
class AppBlurTokens {
  const AppBlurTokens({
    required this.lensSigma,
    required this.inspectorSigma,
    required this.saturate,
    required this.chromeSigma,
    required this.realBlur,
  });

  /// 浮层实时模糊半径（保留给未来 L3 弹出层，当前不挂到常量面）。
  final double lensSigma;

  /// 展开检查器的实时模糊半径（稿 `blur(22px)`）。
  final double inspectorSigma;

  /// 稿 `saturate(124%)`。
  final double saturate;

  /// 静态 chrome 的模糊半径，恒为 0：常量面不允许 `BackdropFilter`。
  final double chromeSigma;

  /// 降级开关：false 时检查器也退化为静态玻璃（弱 GPU / 测试 / 减少动效）。
  final bool realBlur;

  static AppBlurTokens lerp(AppBlurTokens a, AppBlurTokens b, double t) {
    double mix(double from, double to) => from + (to - from) * t;
    return AppBlurTokens(
      lensSigma: mix(a.lensSigma, b.lensSigma),
      inspectorSigma: mix(a.inspectorSigma, b.inspectorSigma),
      saturate: mix(a.saturate, b.saturate),
      chromeSigma: mix(a.chromeSigma, b.chromeSigma),
      realBlur: t < 0.5 ? a.realBlur : b.realBlur,
    );
  }
}

@immutable
class AppHighlightTokens {
  const AppHighlightTokens({
    required this.specular,
    required this.rim,
    required this.rimWidth,
    required this.sheen,
    required this.sheenOpacity,
    required this.noise,
    required this.noiseOpacity,
    required this.noiseCell,
  });

  final Color specular;
  final Color rim;
  final double rimWidth;
  final Color sheen;
  final double sheenOpacity;
  final Color noise;
  final double noiseOpacity;

  /// 噪点网格边长（像素）。
  final double noiseCell;

  static AppHighlightTokens lerp(
    AppHighlightTokens a,
    AppHighlightTokens b,
    double t,
  ) {
    double mix(double from, double to) => from + (to - from) * t;
    return AppHighlightTokens(
      specular: Color.lerp(a.specular, b.specular, t)!,
      rim: Color.lerp(a.rim, b.rim, t)!,
      rimWidth: mix(a.rimWidth, b.rimWidth),
      sheen: Color.lerp(a.sheen, b.sheen, t)!,
      sheenOpacity: mix(a.sheenOpacity, b.sheenOpacity),
      noise: Color.lerp(a.noise, b.noise, t)!,
      noiseOpacity: mix(a.noiseOpacity, b.noiseOpacity),
      noiseCell: mix(a.noiseCell, b.noiseCell),
    );
  }
}

/// 渐变面（稿里写死在 CSS 的 linear-gradient，全部收进令牌，禁止散落到 widget）。
@immutable
class AppRampTokens {
  const AppRampTokens({
    required this.brandMark,
    required this.brandDot,
    required this.gizmoCore,
    required this.gizmoHalo,
    required this.gizmoRim,
    required this.sliderFill,
    required this.histogram,
    required this.actionButton,
    required this.actionButtonText,
    required this.noticeEmphasis,
  });

  /// 品牌方块底（稿 `#9ce9ef -> #1d769b`）。
  final LinearGradient brandMark;
  final Color brandDot;

  /// 导航球中心与它的两圈光晕/描边。
  final LinearGradient gizmoCore;
  final Color gizmoHalo;
  final Color gizmoRim;

  /// 滑标已填充段、直方图柱、面板底部主按钮。
  final LinearGradient sliderFill;
  final LinearGradient histogram;
  final LinearGradient actionButton;
  final Color actionButtonText;

  /// 说明框里的关键提醒字色（暗 `#DCB779` / 亮 `#A36C1D`）。
  final Color noticeEmphasis;

  static AppRampTokens lerp(AppRampTokens a, AppRampTokens b, double t) {
    return AppRampTokens(
      brandMark: LinearGradient.lerp(a.brandMark, b.brandMark, t)!,
      brandDot: Color.lerp(a.brandDot, b.brandDot, t)!,
      gizmoCore: LinearGradient.lerp(a.gizmoCore, b.gizmoCore, t)!,
      gizmoHalo: Color.lerp(a.gizmoHalo, b.gizmoHalo, t)!,
      gizmoRim: Color.lerp(a.gizmoRim, b.gizmoRim, t)!,
      sliderFill: LinearGradient.lerp(a.sliderFill, b.sliderFill, t)!,
      histogram: LinearGradient.lerp(a.histogram, b.histogram, t)!,
      actionButton: LinearGradient.lerp(a.actionButton, b.actionButton, t)!,
      actionButtonText: Color.lerp(a.actionButtonText, b.actionButtonText, t)!,
      noticeEmphasis: Color.lerp(a.noticeEmphasis, b.noticeEmphasis, t)!,
    );
  }
}

/// 阴影层级（稿 `--shadow`：暗 `0 24px 80px rgba(0,0,0,.35)`）。
@immutable
class AppElevationTokens {
  const AppElevationTokens({
    required this.dock,
    required this.panel,
    required this.lens,
    required this.control,
  });

  final List<BoxShadow> dock;
  final List<BoxShadow> panel;
  final List<BoxShadow> lens;
  final List<BoxShadow> control;

  static AppElevationTokens lerp(
    AppElevationTokens a,
    AppElevationTokens b,
    double t,
  ) {
    List<BoxShadow> mix(List<BoxShadow> from, List<BoxShadow> to) {
      if (from.length != to.length) return t < 0.5 ? from : to;
      return <BoxShadow>[
        for (var index = 0; index < from.length; index++)
          BoxShadow.lerp(from[index], to[index], t)!,
      ];
    }

    return AppElevationTokens(
      dock: mix(a.dock, b.dock),
      panel: mix(a.panel, b.panel),
      lens: mix(a.lens, b.lens),
      control: mix(a.control, b.control),
    );
  }
}

/// 动效令牌（设计稿 §4 的时长区间 + 减少动效降级）。
@immutable
class AppMotionTokens {
  const AppMotionTokens({
    required this.fast,
    required this.base,
    required this.slow,
    required this.press,
    required this.crossfade,
    required this.flash,
    required this.standard,
    required this.emphasized,
    required this.damped,
    required this.panelSlide,
    required this.railRise,
    required this.pressScale,
  });

  /// hover 亮度响应（100-140ms）。
  final Duration fast;

  /// 抽屉/面板开合（220-280ms，允许中断反向）。
  final Duration base;

  /// 更长的收敛（状态条展开等）。
  final Duration slow;

  /// 按下缩放（90-130ms）。
  final Duration press;

  /// 域切换内容 crossfade（140-180ms）。
  final Duration crossfade;

  /// 拾取命中标记显现（150-220ms）。
  final Duration flash;

  final Curve standard;
  final Curve emphasized;

  /// 抽屉用轻微过冲的阻尼收敛。
  final Curve damped;

  /// 面板入场位移（像素，向上浮起）。
  final Offset panelSlide;

  /// dock / 顶栏入场位移（像素）。
  final double railRise;

  /// 按下时的缩放系数（稿 0.975）。
  final double pressScale;

  static AppMotionTokens lerp(AppMotionTokens a, AppMotionTokens b, double t) {
    int mixD(Duration from, Duration to) =>
        (from.inMilliseconds + (to.inMilliseconds - from.inMilliseconds) * t)
            .round();
    return AppMotionTokens(
      fast: Duration(milliseconds: mixD(a.fast, b.fast)),
      base: Duration(milliseconds: mixD(a.base, b.base)),
      slow: Duration(milliseconds: mixD(a.slow, b.slow)),
      press: Duration(milliseconds: mixD(a.press, b.press)),
      crossfade: Duration(milliseconds: mixD(a.crossfade, b.crossfade)),
      flash: Duration(milliseconds: mixD(a.flash, b.flash)),
      standard: t < 0.5 ? a.standard : b.standard,
      emphasized: t < 0.5 ? a.emphasized : b.emphasized,
      damped: t < 0.5 ? a.damped : b.damped,
      panelSlide: Offset.lerp(a.panelSlide, b.panelSlide, t)!,
      railRise: a.railRise + (b.railRise - a.railRise) * t,
      pressScale: a.pressScale + (b.pressScale - a.pressScale) * t,
    );
  }
}
