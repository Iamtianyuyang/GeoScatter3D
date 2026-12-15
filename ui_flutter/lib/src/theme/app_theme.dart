import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_tokens.dart';

/// 原生控件和自绘部件共用字族、强调色与焦点色。
ThemeData buildAppTheme(AppTokens tokens, Brightness brightness) {
  final c = tokens.colors;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: c.accent,
        brightness: brightness,
      ).copyWith(
        primary: c.accent,
        onPrimary: c.onAccent,
        primaryContainer: c.accentSoft,
        onPrimaryContainer: c.accent,
        secondary: c.accent,
        onSecondary: c.onAccent,
        secondaryContainer: c.accentSoft,
        onSecondaryContainer: c.accent,
        surface: c.plate,
        onSurface: c.textPrimary,
        surfaceContainerHighest: c.field,
        onSurfaceVariant: c.textSecondary,
        outline: c.border,
        outlineVariant: c.divider,
        error: c.error,
        surfaceTint: Colors.transparent,
      );
  final base = ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: AppTypographyTokens.family,
    fontFamilyFallback: AppTypographyTokens.fallback,
    scaffoldBackgroundColor: c.viewport,
    canvasColor: c.plate,
    dividerColor: c.divider,
    hoverColor: c.textPrimary.withValues(alpha: 0.07),
    focusColor: c.accent.withValues(alpha: 0.18),
    splashFactory: NoSplash.splashFactory,
    highlightColor: c.textPrimary.withValues(alpha: 0.09),
    extensions: <ThemeExtension<dynamic>>[tokens],
  );
  final typography = tokens.typography;
  final shape = RoundedRectangleBorder(
    borderRadius: tokens.radii.controlRadius,
  );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      bodyMedium: typography.body.copyWith(color: c.textPrimary),
      bodySmall: typography.meta.copyWith(color: c.textSecondary),
      labelLarge: typography.value.copyWith(color: c.textPrimary),
      titleMedium: typography.sectionTitle.copyWith(color: c.textPrimary),
      titleLarge: typography.panelTitle.copyWith(color: c.textPrimary),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.accent,
      selectionColor: c.accent.withValues(alpha: 0.28),
      selectionHandleColor: c.accent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: c.field,
      hintStyle: typography.label.copyWith(color: c.textMuted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: tokens.radii.controlRadius,
        borderSide: BorderSide(color: c.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: tokens.radii.controlRadius,
        borderSide: BorderSide(color: c.accent, width: 1.5),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      decoration: BoxDecoration(
        color: c.textPrimary,
        borderRadius: tokens.radii.chipRadius,
      ),
      textStyle: typography.label.copyWith(color: c.bar),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
      elevation: 3,
      backgroundColor: c.textPrimary,
      contentTextStyle: typography.body.copyWith(color: c.plate),
      actionTextColor: c.onAccent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: shape, textStyle: typography.value),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: shape, textStyle: typography.value),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: shape,
        foregroundColor: c.textSecondary,
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      radius: const Radius.circular(4),
      thickness: const WidgetStatePropertyAll(5),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.dragged)
            ? c.accent
            : c.textMuted.withValues(alpha: 0.46),
      ),
    ),
  );
}

/// 系统栏样式：视口延伸到系统栏，图标明暗随主题走。
SystemUiOverlayStyle appOverlayStyle(AppTokens tokens, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: tokens.colors.bar,
    statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: tokens.colors.bar,
    systemNavigationBarIconBrightness: isDark
        ? Brightness.light
        : Brightness.dark,
  );
}

/// 系统是否要求「减少动效」（iOS/Android 的无障碍开关，桌面等于关）。
///
/// 与 [resolveMotion] 的分工：[resolveMotion] 只处理**时长**，本函数处理
/// **位移**。只把时长归零是不够的——那等于硬切；正确做法是保留淡入淡出、
/// 去掉位移和缩放（见下方两个 AnimatedSwitcher 的用法）。
bool prefersReducedMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// 动效时长裁剪：系统开启「减少动效」时一律退化为 0。
Duration resolveMotion(BuildContext context, Duration duration) {
  if (prefersReducedMotion(context)) {
    return Duration.zero;
  }
  return duration;
}

/// 主题模式中枢。
///
/// 只承载「深/浅外观」这一个呈现偏好，不承载业务状态：点云、相机、渲染参数
/// 仍由 `GeoScatter3dService` 统一持有（R1）。
class AppThemeController extends ChangeNotifier {
  AppThemeController({this.mode = ThemeMode.light});

  ThemeMode mode;

  void setMode(ThemeMode next) {
    if (next == mode) return;
    mode = next;
    notifyListeners();
  }

  /// 在深/浅之间切换；当前为 [ThemeMode.system] 时按平台亮度取反。
  void toggle(Brightness platformBrightness) {
    final effective = switch (mode) {
      ThemeMode.dark => Brightness.dark,
      ThemeMode.light => Brightness.light,
      ThemeMode.system => platformBrightness,
    };
    setMode(effective == Brightness.dark ? ThemeMode.light : ThemeMode.dark);
  }
}

/// 把 [AppThemeController] 下发给组件树；组件用它只做「切换主题」这一动作。
class AppThemeScope extends InheritedNotifier<AppThemeController> {
  const AppThemeScope({
    super.key,
    required AppThemeController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppThemeController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppThemeScope>()
        ?.notifier;
  }
}
