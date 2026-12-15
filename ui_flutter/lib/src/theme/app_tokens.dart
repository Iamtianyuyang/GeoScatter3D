import 'package:flutter/material.dart';

/// 工作台的几何和排版在深浅主题间保持一致，切换时只插值颜色。
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.colors,
    this.spacing = const AppSpacingTokens(),
    this.radii = const AppRadiusTokens(),
    this.sizes = const AppSizeTokens(),
    this.typography = const AppTypographyTokens(),
    this.motion = const AppMotionTokens(),
  });

  final AppColorTokens colors;
  final AppSpacingTokens spacing;
  final AppRadiusTokens radii;
  final AppSizeTokens sizes;
  final AppTypographyTokens typography;
  final AppMotionTokens motion;

  static const dark = AppTokens(
    colors: AppColorTokens(
      viewport: Color(0xFF181C1F),
      plate: Color(0xFF242529),
      bar: Color(0xFF202125),
      field: Color(0xFF323338),
      divider: Color(0xFF3B3C40),
      border: Color(0xFF51535B),
      textPrimary: Color(0xFFF5F5F7),
      textSecondary: Color(0xFFC9CBD2),
      textMuted: Color(0xFFAEB2BD),
      accent: Color(0xFF83BDFF),
      onAccent: Color(0xFF0A203D),
      accentSoft: Color(0xFF1F3A5A),
      accentWarm: Color(0xFFF2C181),
      statusReady: Color(0xFF55D6BF),
      error: Color(0xFFFF9994),
    ),
  );

  static const light = AppTokens(
    colors: AppColorTokens(
      viewport: Color(0xFFF1F3F7),
      plate: Color(0xFFF8F9FB),
      bar: Color(0xFFF4F5F7),
      field: Color(0xFFFFFFFF),
      divider: Color(0xFFDEE0E5),
      border: Color(0xFFCACDD4),
      textPrimary: Color(0xFF1D1D1F),
      textSecondary: Color(0xFF444750),
      textMuted: Color(0xFF606570),
      accent: Color(0xFF0064D3),
      onAccent: Color(0xFFFFFFFF),
      accentSoft: Color(0xFFDCEBFF),
      accentWarm: Color(0xFF984B00),
      statusReady: Color(0xFF177658),
      error: Color(0xFFB52222),
    ),
  );
  @override
  AppTokens copyWith({
    AppColorTokens? colors,
    AppSpacingTokens? spacing,
    AppRadiusTokens? radii,
    AppSizeTokens? sizes,
    AppTypographyTokens? typography,
    AppMotionTokens? motion,
  }) {
    return AppTokens(
      colors: colors ?? this.colors,
      spacing: spacing ?? this.spacing,
      radii: radii ?? this.radii,
      sizes: sizes ?? this.sizes,
      typography: typography ?? this.typography,
      motion: motion ?? this.motion,
    );
  }

  @override
  AppTokens lerp(covariant AppTokens? other, double t) {
    if (other == null) return this;
    return AppTokens(
      colors: AppColorTokens.lerp(colors, other.colors, t),
      spacing: t < 0.5 ? spacing : other.spacing,
      radii: t < 0.5 ? radii : other.radii,
      sizes: t < 0.5 ? sizes : other.sizes,
      typography: t < 0.5 ? typography : other.typography,
      motion: t < 0.5 ? motion : other.motion,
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
    required this.plate,
    required this.bar,
    required this.field,
    required this.divider,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.accentWarm,
    required this.statusReady,
    required this.error,
  });

  final Color viewport;
  final Color plate;
  final Color bar;
  final Color field;
  final Color divider;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color accentWarm;
  final Color statusReady;
  final Color error;

  static AppColorTokens lerp(AppColorTokens a, AppColorTokens b, double t) =>
      AppColorTokens(
        viewport: Color.lerp(a.viewport, b.viewport, t)!,
        plate: Color.lerp(a.plate, b.plate, t)!,
        bar: Color.lerp(a.bar, b.bar, t)!,
        field: Color.lerp(a.field, b.field, t)!,
        divider: Color.lerp(a.divider, b.divider, t)!,
        border: Color.lerp(a.border, b.border, t)!,
        textPrimary: Color.lerp(a.textPrimary, b.textPrimary, t)!,
        textSecondary: Color.lerp(a.textSecondary, b.textSecondary, t)!,
        textMuted: Color.lerp(a.textMuted, b.textMuted, t)!,
        accent: Color.lerp(a.accent, b.accent, t)!,
        onAccent: Color.lerp(a.onAccent, b.onAccent, t)!,
        accentSoft: Color.lerp(a.accentSoft, b.accentSoft, t)!,
        accentWarm: Color.lerp(a.accentWarm, b.accentWarm, t)!,
        statusReady: Color.lerp(a.statusReady, b.statusReady, t)!,
        error: Color.lerp(a.error, b.error, t)!,
      );
}

@immutable
class AppSpacingTokens {
  const AppSpacingTokens();
  final double xs = 4;
  final double sm = 8;
  final double md = 12;
  final double lg = 16;
  final double xl = 24;
  final double xxl = 32;
}

@immutable
class AppRadiusTokens {
  const AppRadiusTokens();
  final double chip = 6;
  BorderRadius get chipRadius => BorderRadius.circular(chip);
  final double control = 9;
  BorderRadius get controlRadius => BorderRadius.circular(control);
  final double segment = 7;
  BorderRadius get segmentRadius => BorderRadius.circular(segment);
  final double card = 12;
  BorderRadius get cardRadius => BorderRadius.circular(card);
  final double panel = 0;
  BorderRadius get panelRadius => BorderRadius.circular(panel);
}

@immutable
class AppSizeTokens {
  const AppSizeTokens();
  final double hudMaxWidth = 288;
  final double controlBarMaxWidth = 560;
  final double debugStatsMaxWidth = 360;
  final double tapTarget = 48;
  final double statusDot = 7;
  final double hairline = 1;
  final double progressStroke = 2;
  final double errorIcon = 40;
  final double controlDividerHeight = 24;
  final double controlButtonSize = 36;
  final double controlIconSize = 19;
  final double topBarHeight = 56;
  final double topBarHeightPhone = 56;
  final double dockThickness = 68;
  final double railItemHeight = 64;
  final double railIconSize = 23;
  final double brandMarkSize = 28;
  final double brandMarkSizePhone = 26;
  final double gizmoSize = 124;
  final double gizmoSizePhone = 152;
  final double gizmoCoreSize = 24;
  final double panelWidth = 348;
  final double panelWidthNarrow = 320;
  final double panelPaddingX = 16;
  final double panelPaddingY = 12;
  final double panelMaxHeightFactor = 0.54;
  final double compactBreakpoint = 720;
  final double narrowBreakpoint = 1100;
  final double shortBreakpoint = 600;
  final double mobileNavHeight = 56;
  final double statusStripHeight = 34;
  final double statusStripCollapsedHeight = 32;
  final double statusStripPaddingX = 16;
  final double statusGap = 20;
  final double statusDividerHeight = 16;
  final double segmentHeight = 32;
  final double sliderTrackHeight = 4;
  final double sliderThumbSize = 16;
  final double noticePadding = 12;
  final double rowPaddingY = 8;
  final double sectionGapY = 12;
  final double buttonHeight = 34;
  final double fabPadding = 4;
  final double fabGap = 0;
  final double topBarPadding = 16;
  final double topBarPaddingPhone = 8;
  final double pointSizeMin = 0.5;
  final double pointSizeMax = 8;
  final double heightMultMin = 0.1;
  final double heightMultMax = 4;
  final double histogramHeight = 88;
}

/// 使用实装字重和等宽数字。小字稍放松，较大的标题适度收紧字距。
@immutable
class AppTypographyTokens {
  const AppTypographyTokens();

  static const family = 'GeoSans';
  static const fallback = ['NotoSansCJKsc'];
  static const _numbers = [FontFeature.tabularFigures()];

  TextStyle _style(
    double size, {
    bool bold = false,
    bool numbers = false,
    double height = 1.35,
  }) => TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontSize: size,
    height: height,
    letterSpacing: numbers
        ? 0
        : size >= 17
        ? -0.25
        : size <= 12
        ? 0.08
        : 0,
    fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
    fontFeatures: numbers ? _numbers : null,
  );

  TextStyle get micro => _style(12);
  TextStyle get meta => _style(12, numbers: true);
  TextStyle get status => _style(12, numbers: true);
  TextStyle get navLabel => _style(13, bold: true);
  TextStyle get label => _style(13);
  TextStyle get body => _style(14, height: 1.45);
  TextStyle get rowValue => _style(14, numbers: true);
  TextStyle get value => _style(14, bold: true, numbers: true);
  TextStyle get sectionTitle => _style(15, bold: true, height: 1.28);
  TextStyle get panelTitle => _style(18, bold: true, height: 1.24);
  TextStyle get shellBrand => _style(16, bold: true, height: 1.2);
  TextStyle get crumbCurrent => _style(14, numbers: true);
  TextStyle get metricUnit => _style(12);
  TextStyle get metric => _style(18, bold: true, numbers: true, height: 1.25);
  TextStyle get metricHero =>
      _style(21, bold: true, numbers: true, height: 1.25);
  TextStyle get gizmoLabel => _style(12, bold: true, height: 1.1);
}

@immutable
class AppMotionTokens {
  const AppMotionTokens();

  /// 按下反馈。必须短于感知阈值（约 100 ms），否则按下像是「卡了一下」。
  final Duration fast = const Duration(milliseconds: 110);
  /// 常规状态切换（悬停、选中、面板内容替换）。
  final Duration base = const Duration(milliseconds: 190);
  /// 交叉淡入：内容整体换掉、但没有方向性位移时用。
  final Duration crossfade = const Duration(milliseconds: 140);
  /// 一次性高亮闪烁（拾取标记等）。
  final Duration flash = const Duration(milliseconds: 180);

  /*
   * 曲线。
   *
   * 内置的 `Curves.easeOut` 系列前段太接近线性：在 150–200 ms 这个量级里
   * 肉眼分辨不出「先快后慢」，于是面板看起来像匀速平移，也就是「没有质感」。
   * 这里换成 Apple 在《Designing Fluid Interfaces》里给的强 ease-out
   * （cubic-bezier(0.23, 1, 0.32, 1)）：开头抢眼、尾部收得很轻。
   *
   * 三条各有分工，不要互相替代：
   * - [standard]：屏幕上已有元素的位移/形态变化。
   * - [enter]：从屏幕外滑入，尾部再软一档，落地不「砸」。
   * - [exit]：用户已经在做决定，退出要干脆，缓尾只会拖慢下一次操作。
   */
  final Curve standard = const Cubic(0.23, 1, 0.32, 1);
  final Curve enter = const Cubic(0.16, 1, 0.3, 1);
  final Curve exit = const Cubic(0.4, 0.0, 1, 1);
}
