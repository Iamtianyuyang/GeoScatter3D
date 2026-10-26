import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_tokens.dart';

/// 主题装配：把令牌翻译成 Material 主题。
///
/// 页面与组件只认 [AppTokens]；Material 主题只是宿主外壳（焦点、涟漪、滚动
/// 条等内建行为），视觉值不得从 `ColorScheme` 反查。
ThemeData buildAppTheme(AppTokens tokens, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final colors = tokens.colors;
  final scheme = isDark
      ? ColorScheme.dark(
          primary: colors.accent,
          onPrimary: colors.viewport,
          secondary: colors.accent,
          surface: colors.viewport,
          onSurface: colors.textPrimary,
          error: colors.error,
        )
      : ColorScheme.light(
          primary: colors.accent,
          onPrimary: Colors.white,
          secondary: colors.accent,
          surface: colors.viewport,
          onSurface: colors.textPrimary,
          error: colors.error,
        );

  return ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: colors.viewport,
    canvasColor: colors.viewport,
    dividerColor: colors.divider,
    visualDensity: VisualDensity.compact,
    splashFactory: InkSparkle.splashFactory,
    extensions: <ThemeExtension<dynamic>>[tokens],
  );
}

/// 系统栏样式：视口延伸到系统栏，图标明暗随主题走。
SystemUiOverlayStyle appOverlayStyle(AppTokens tokens, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: tokens.colors.viewport,
    statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: tokens.colors.viewport,
    systemNavigationBarIconBrightness: isDark
        ? Brightness.light
        : Brightness.dark,
  );
}

/// 动效时长裁剪：系统开启「减少动效」时一律退化为 0。
Duration resolveMotion(BuildContext context, Duration duration) {
  if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
    return Duration.zero;
  }
  return duration;
}

/// 主题模式中枢。
///
/// 只承载「深/浅外观」这一个呈现偏好，不承载业务状态：点云、相机、渲染参数
/// 仍由 `GeoScatter3dService` 统一持有（R1）。
class AppThemeController extends ChangeNotifier {
  AppThemeController({this.mode = ThemeMode.system});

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
