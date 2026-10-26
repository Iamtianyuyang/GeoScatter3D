import 'package:flutter/material.dart';

/// GeoScatter3D 的语义视觉令牌（「small & beautiful · 流体玻璃」）。
///
/// Widget 只描述结构；颜色、间距、圆角、材质、阴影、动效时长与字体统一从
/// 这里读取，避免局部值在后续迭代中漂移。规范正文见
/// `docs/frontend-design-system.md`，其中每个视觉值都能在本文件找到对应字段。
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

  /// 深色主题：视口为暗场，chrome 为低明度玻璃。
  static const dark = AppTokens(
    colors: AppColorTokens(
      viewport: Color(0xFF060E16),
      border: Color(0x26FFFFFF),
      divider: Color(0x1FFFFFFF),
      textPrimary: Color(0xFFF2F6FA),
      textSecondary: Color(0xFFA7B6C6),
      textMuted: Color(0xFF93A3B6),
      accent: Color(0xFF57C2F5),
      accentSoft: Color(0x3357C2F5),
      accentWarm: Color(0xFFE8A33D),
      skeleton: Color(0xFF354454),
      pillSurface: Color(0xFF596C82),
      pillBorder: Color(0x66FFFFFF),
      statusReady: Color(0xFF4ADE80),
      statusReadySurface: Color(0xE61B3328),
      statusReadyBorder: Color(0x4D4ADE80),
      statusReadyText: Color(0xFFDCF7E6),
      error: Color(0xFFFF6B70),
    ),
    spacing: AppSpacingTokens(xs: 4, sm: 8, md: 12, lg: 16, xl: 24),
    radii: AppRadiusTokens(
      chip: 10,
      control: 12,
      dock: 20,
      panel: 24,
      pill: 999,
    ),
    sizes: AppSizeTokens(
      hudMaxWidth: 264,
      controlBarMaxWidth: 560,
      debugStatsMaxWidth: 360,
      tapTarget: 44,
      statusDot: 7,
      hairline: 1,
      progressStroke: 2,
      errorIcon: 44,
      controlDividerHeight: 24,
      controlButtonSize: 36,
      controlIconSize: 20,
      metricDividerHeight: 40,
      metricStackScaleThreshold: 1.3,
      topBarHeight: 48,
      dockThickness: 52,
      statusStripHeight: 40,
      statusStripCollapsedHeight: 32,
      panelMaxWidth: 312,
      panelMaxHeightFactor: 0.52,
      placeholderBarHeight: 10,
      compactBreakpoint: 900,
      shortBreakpoint: 620,
      floatingGap: 12,
    ),
    typography: AppTypographyTokens(
      micro: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 10,
        fontWeight: FontWeight.w700,
        height: 1.2,
        letterSpacing: 0.8,
      ),
      brand: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 11,
        fontWeight: FontWeight.w800,
        height: 1,
        letterSpacing: 1.2,
      ),
      metricHero: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 36,
        fontWeight: FontWeight.w800,
        height: 0.9,
      ),
      metric: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 20,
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
        fontSize: 15,
        fontWeight: FontWeight.w700,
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
        fontSize: 11,
        fontWeight: FontWeight.w500,
        height: 1.25,
      ),
      status: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 12,
        fontWeight: FontWeight.w600,
        height: 1.1,
      ),
      shellBrand: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 17,
        fontWeight: FontWeight.w800,
        height: 1.1,
        letterSpacing: -0.2,
      ),
      sectionTitle: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 15,
        fontWeight: FontWeight.w700,
        height: 1.2,
      ),
      navLabel: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 13,
        fontWeight: FontWeight.w500,
        height: 1.2,
      ),
    ),
    glass: AppGlassTokens(
      material: AppMaterialTokens(
        chromeFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xE61A2430), Color(0xE6141D27)],
        ),
        chromeFillStrong: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xF0273341), Color(0xF01C2632)],
        ),
        lensFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xB32C3947), Color(0xB3202A36)],
        ),
        scrim: Color(0x99030A11),
      ),
      blur: AppBlurTokens(lensSigma: 18, chromeSigma: 0, realBlur: true),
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
      elevation: AppElevationTokens(
        dock: <BoxShadow>[
          BoxShadow(
            color: Color(0x6600050C),
            blurRadius: 24,
            spreadRadius: -2,
            offset: Offset(0, 10),
          ),
        ],
        panel: <BoxShadow>[
          BoxShadow(
            color: Color(0x7300050C),
            blurRadius: 32,
            spreadRadius: -4,
            offset: Offset(0, 14),
          ),
        ],
        lens: <BoxShadow>[
          BoxShadow(
            color: Color(0x5900050C),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
        control: <BoxShadow>[
          BoxShadow(
            color: Color(0x4D00050C),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
    ),
    motion: AppMotionTokens(
      fast: Duration(milliseconds: 120),
      base: Duration(milliseconds: 200),
      slow: Duration(milliseconds: 320),
      standard: Curves.easeOutCubic,
      emphasized: Curves.easeOutQuint,
      panelSlide: Offset(0, 10),
      railRise: 6,
    ),
  );

  /// 浅色主题：视口仍由引擎出图，chrome 为高明度玻璃（白色高光 + 深色文字）。
  static const light = AppTokens(
    colors: AppColorTokens(
      viewport: Color(0xFFE9EFF6),
      border: Color(0x1A0F172A),
      divider: Color(0x170F172A),
      textPrimary: Color(0xFF0C1824),
      textSecondary: Color(0xFF4A5A6B),
      textMuted: Color(0xFF5E6E7E),
      accent: Color(0xFF076CA6),
      accentSoft: Color(0x240A7CBB),
      accentWarm: Color(0xFF8F510C),
      skeleton: Color(0xFFC9D7E4),
      pillSurface: Color(0xFFE7EDF4),
      pillBorder: Color(0xFF9DB2C7),
      statusReady: Color(0xFF12A150),
      statusReadySurface: Color(0xFFE4F7EB),
      statusReadyBorder: Color(0xFFB2E6C6),
      statusReadyText: Color(0xFF0A3A22),
      error: Color(0xFFD93A3F),
    ),
    spacing: AppSpacingTokens(xs: 4, sm: 8, md: 12, lg: 16, xl: 24),
    radii: AppRadiusTokens(
      chip: 10,
      control: 12,
      dock: 20,
      panel: 24,
      pill: 999,
    ),
    sizes: AppSizeTokens(
      hudMaxWidth: 264,
      controlBarMaxWidth: 560,
      debugStatsMaxWidth: 360,
      tapTarget: 44,
      statusDot: 7,
      hairline: 1,
      progressStroke: 2,
      errorIcon: 44,
      controlDividerHeight: 24,
      controlButtonSize: 36,
      controlIconSize: 20,
      metricDividerHeight: 40,
      metricStackScaleThreshold: 1.3,
      topBarHeight: 48,
      dockThickness: 52,
      statusStripHeight: 40,
      statusStripCollapsedHeight: 32,
      panelMaxWidth: 312,
      panelMaxHeightFactor: 0.52,
      placeholderBarHeight: 10,
      compactBreakpoint: 900,
      shortBreakpoint: 620,
      floatingGap: 12,
    ),
    typography: AppTypographyTokens(
      micro: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 10,
        fontWeight: FontWeight.w700,
        height: 1.2,
        letterSpacing: 0.8,
      ),
      brand: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 11,
        fontWeight: FontWeight.w800,
        height: 1,
        letterSpacing: 1.2,
      ),
      metricHero: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 36,
        fontWeight: FontWeight.w800,
        height: 0.9,
      ),
      metric: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 20,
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
        fontSize: 15,
        fontWeight: FontWeight.w700,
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
        fontSize: 11,
        fontWeight: FontWeight.w500,
        height: 1.25,
      ),
      status: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 12,
        fontWeight: FontWeight.w600,
        height: 1.1,
      ),
      shellBrand: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 17,
        fontWeight: FontWeight.w800,
        height: 1.1,
        letterSpacing: -0.2,
      ),
      sectionTitle: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 15,
        fontWeight: FontWeight.w700,
        height: 1.2,
      ),
      navLabel: TextStyle(
        fontFamily: 'GeoSans',
        fontFamilyFallback: <String>['NotoSansCJKsc'],
        fontSize: 13,
        fontWeight: FontWeight.w500,
        height: 1.2,
      ),
    ),
    glass: AppGlassTokens(
      material: AppMaterialTokens(
        chromeFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xF5FFFFFF), Color(0xE6EEF4FA)],
        ),
        chromeFillStrong: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFAFFFFFF), Color(0xF2F4F8FD)],
        ),
        lensFill: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xE6FFFFFF), Color(0xD9EDF3FA)],
        ),
        scrim: Color(0x66101A26),
      ),
      blur: AppBlurTokens(lensSigma: 18, chromeSigma: 0, realBlur: true),
      highlight: AppHighlightTokens(
        specular: Color(0xFFFFFFFF),
        rim: Color(0x380B1A2A),
        rimWidth: 1,
        sheen: Color(0xFFFFFFFF),
        sheenOpacity: 0.28,
        noise: Color(0xFF0B1A2A),
        noiseOpacity: 0.018,
        noiseCell: 5,
      ),
      elevation: AppElevationTokens(
        dock: <BoxShadow>[
          BoxShadow(
            color: Color(0x1F1A2C42),
            blurRadius: 24,
            spreadRadius: -2,
            offset: Offset(0, 10),
          ),
        ],
        panel: <BoxShadow>[
          BoxShadow(
            color: Color(0x291A2C42),
            blurRadius: 32,
            spreadRadius: -4,
            offset: Offset(0, 14),
          ),
        ],
        lens: <BoxShadow>[
          BoxShadow(
            color: Color(0x241A2C42),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
        control: <BoxShadow>[
          BoxShadow(
            color: Color(0x1A1A2C42),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
    ),
    motion: AppMotionTokens(
      fast: Duration(milliseconds: 120),
      base: Duration(milliseconds: 200),
      slow: Duration(milliseconds: 320),
      standard: Curves.easeOutCubic,
      emphasized: Curves.easeOutQuint,
      panelSlide: Offset(0, 10),
      railRise: 6,
    ),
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

@immutable
class AppColorTokens {
  const AppColorTokens({
    required this.viewport,
    required this.border,
    required this.divider,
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

  /// 画布底色（视口 letterbox 与 Scaffold 背景）。
  final Color viewport;

  /// 玻璃边缘线（1px，弱化描边）。
  final Color border;

  final Color divider;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;

  /// 第二个强调色（暖）：只给「引擎侧」数字与次强调，避免全屏单蓝发闷。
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
  });

  final double xs;
  final double sm;
  final double md;
  final double lg;
  final double xl;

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
    );
  }
}

@immutable
class AppRadiusTokens {
  const AppRadiusTokens({
    required this.chip,
    required this.control,
    required this.dock,
    required this.panel,
    required this.pill,
  });

  /// 小徽标 / 状态胶囊内层。
  final double chip;

  /// 图标按钮、卡片。
  final double control;

  /// 浮动 dock。
  final double dock;

  /// 面板、HUD、视口控制条。
  final double panel;

  final double pill;

  BorderRadius get chipRadius => BorderRadius.circular(chip);
  BorderRadius get controlRadius => BorderRadius.circular(control);
  BorderRadius get dockRadius => BorderRadius.circular(dock);
  BorderRadius get panelRadius => BorderRadius.circular(panel);
  BorderRadius get pillRadius => BorderRadius.circular(pill);

  static AppRadiusTokens lerp(AppRadiusTokens a, AppRadiusTokens b, double t) {
    double mix(double from, double to) => from + (to - from) * t;
    return AppRadiusTokens(
      chip: mix(a.chip, b.chip),
      control: mix(a.control, b.control),
      dock: mix(a.dock, b.dock),
      panel: mix(a.panel, b.panel),
      pill: mix(a.pill, b.pill),
    );
  }
}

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
    required this.dockThickness,
    required this.statusStripHeight,
    required this.statusStripCollapsedHeight,
    required this.panelMaxWidth,
    required this.panelMaxHeightFactor,
    required this.placeholderBarHeight,
    required this.compactBreakpoint,
    required this.shortBreakpoint,
    required this.floatingGap,
  });

  final double hudMaxWidth;
  final double controlBarMaxWidth;
  final double debugStatsMaxWidth;

  /// 最小可点击尺寸（无障碍下限，不随视觉密度缩小）。
  final double tapTarget;
  final double statusDot;

  /// 1px 线宽：分隔线、玻璃描边。
  final double hairline;
  final double progressStroke;

  /// 引擎错误态的图标尺寸。
  final double errorIcon;
  final double controlDividerHeight;
  final double controlButtonSize;
  final double controlIconSize;
  final double metricDividerHeight;

  /// 文本缩放阈值：超过则遥测改堆叠布局。
  final double metricStackScaleThreshold;

  final double topBarHeight;

  /// 浮动 dock 的厚度（垂直于排布方向）。
  ///
  /// 必须等于 `tapTarget + 2 * spacing.xs`：rail 的宽度由命中区与内距推出来，
  /// 不是独立拍一个数——否则面板让开的距离和 rail 实际宽度不一致，"12 的呼吸
  /// 间隙"会渲染成 4。由 design_tokens_test 守这条等式。
  final double dockThickness;
  final double statusStripHeight;
  final double statusStripCollapsedHeight;
  final double panelMaxWidth;

  /// 紧凑档下面板最大高度占比。
  final double panelMaxHeightFactor;
  final double placeholderBarHeight;

  /// 宽度断点：低于此值 dock 转为底部单条 + 溢出菜单。
  final double compactBreakpoint;

  /// 高度断点：低于此值状态条默认折叠。
  final double shortBreakpoint;

  /// 浮层与浮层之间的呼吸间隙：两块玻璃不许贴死。
  final double floatingGap;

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
      dockThickness: mix(a.dockThickness, b.dockThickness),
      statusStripHeight: mix(a.statusStripHeight, b.statusStripHeight),
      statusStripCollapsedHeight: mix(
        a.statusStripCollapsedHeight,
        b.statusStripCollapsedHeight,
      ),
      panelMaxWidth: mix(a.panelMaxWidth, b.panelMaxWidth),
      panelMaxHeightFactor: mix(a.panelMaxHeightFactor, b.panelMaxHeightFactor),
      placeholderBarHeight: mix(a.placeholderBarHeight, b.placeholderBarHeight),
      compactBreakpoint: mix(a.compactBreakpoint, b.compactBreakpoint),
      shortBreakpoint: mix(a.shortBreakpoint, b.shortBreakpoint),
      floatingGap: mix(a.floatingGap, b.floatingGap),
    );
  }
}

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
  });

  final TextStyle micro;
  final TextStyle brand;
  final TextStyle metricHero;
  final TextStyle metric;
  final TextStyle metricUnit;
  final TextStyle value;
  final TextStyle label;
  final TextStyle meta;
  final TextStyle status;
  final TextStyle shellBrand;
  final TextStyle sectionTitle;
  final TextStyle navLabel;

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
    );
  }
}

/// 玻璃材质体系：材质配方 + 模糊预算 + 高光 + 阴影。
@immutable
class AppGlassTokens {
  const AppGlassTokens({
    required this.material,
    required this.blur,
    required this.highlight,
    required this.elevation,
  });

  final AppMaterialTokens material;
  final AppBlurTokens blur;
  final AppHighlightTokens highlight;
  final AppElevationTokens elevation;

  /// 主题局部覆盖入口（例如弱 GPU 上把实时模糊降级掉）。
  AppGlassTokens copyWith({
    AppMaterialTokens? material,
    AppBlurTokens? blur,
    AppHighlightTokens? highlight,
    AppElevationTokens? elevation,
  }) {
    return AppGlassTokens(
      material: material ?? this.material,
      blur: blur ?? this.blur,
      highlight: highlight ?? this.highlight,
      elevation: elevation ?? this.elevation,
    );
  }

  static AppGlassTokens lerp(AppGlassTokens a, AppGlassTokens b, double t) {
    return AppGlassTokens(
      material: AppMaterialTokens.lerp(a.material, b.material, t),
      blur: AppBlurTokens.lerp(a.blur, b.blur, t),
      highlight: AppHighlightTokens.lerp(a.highlight, b.highlight, t),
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

  /// 静态 chrome（dock / 顶栏 / 状态条 / 面板）：不叠加实时模糊。
  final LinearGradient chromeFill;

  /// 抬起层（面板内卡片、按钮底）。
  final LinearGradient chromeFillStrong;

  /// 浮层（HUD / 视口控制条）：与 [AppBlurTokens.lensSigma] 叠加使用。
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

@immutable
class AppBlurTokens {
  const AppBlurTokens({
    required this.lensSigma,
    required this.chromeSigma,
    required this.realBlur,
  });

  /// 浮层实时模糊半径。
  final double lensSigma;

  /// 静态 chrome 的模糊半径，恒为 0：常量面不允许 `BackdropFilter`。
  final double chromeSigma;

  /// 降级开关：false 时连浮层也不模糊（弱 GPU / 测试 / 减少动效）。
  final bool realBlur;

  static AppBlurTokens lerp(AppBlurTokens a, AppBlurTokens b, double t) {
    double mix(double from, double to) => from + (to - from) * t;
    return AppBlurTokens(
      lensSigma: mix(a.lensSigma, b.lensSigma),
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

@immutable
class AppMotionTokens {
  const AppMotionTokens({
    required this.fast,
    required this.base,
    required this.slow,
    required this.standard,
    required this.emphasized,
    required this.panelSlide,
    required this.railRise,
  });

  final Duration fast;
  final Duration base;
  final Duration slow;
  final Curve standard;
  final Curve emphasized;

  /// 面板入场位移（像素，向上浮起）。
  final Offset panelSlide;

  /// dock / 顶栏入场位移（像素）。
  final double railRise;

  static AppMotionTokens lerp(AppMotionTokens a, AppMotionTokens b, double t) {
    return AppMotionTokens(
      fast: Duration(
        milliseconds:
            (a.fast.inMilliseconds +
                    (b.fast.inMilliseconds - a.fast.inMilliseconds) * t)
                .round(),
      ),
      base: Duration(
        milliseconds:
            (a.base.inMilliseconds +
                    (b.base.inMilliseconds - a.base.inMilliseconds) * t)
                .round(),
      ),
      slow: Duration(
        milliseconds:
            (a.slow.inMilliseconds +
                    (b.slow.inMilliseconds - a.slow.inMilliseconds) * t)
                .round(),
      ),
      standard: t < 0.5 ? a.standard : b.standard,
      emphasized: t < 0.5 ? a.emphasized : b.emphasized,
      panelSlide: Offset.lerp(a.panelSlide, b.panelSlide, t)!,
      railRise: a.railRise + (b.railRise - a.railRise) * t,
    );
  }
}
