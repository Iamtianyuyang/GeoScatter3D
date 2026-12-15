import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import 'src/layouts/main_shell.dart';
import 'src/theme/app_theme.dart';
import 'src/theme/app_tokens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GeoScatter3dApp());
}

/// 应用根：只装配两件事——深/浅两套令牌主题，以及透传主题模式中枢。
class GeoScatter3dApp extends StatefulWidget {
  const GeoScatter3dApp({super.key, this.themeController});

  /// 测试可注入固定主题模式；首次启动使用浅色工作台。
  final AppThemeController? themeController;

  @override
  State<GeoScatter3dApp> createState() => _GeoScatter3dAppState();
}

class _GeoScatter3dAppState extends State<GeoScatter3dApp>
    with WidgetsBindingObserver {
  late final AppThemeController _controller =
      widget.themeController ?? AppThemeController();
  late final bool _ownsController = widget.themeController == null;

  static const _window = OptionalMethodChannel(
    'com.geoscatter3d.ui_flutter/window',
  );

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncWindowFrame);
    WidgetsBinding.instance.addObserver(this);
    _syncWindowFrame();
  }

  @override
  void didChangePlatformBrightness() {
    if (_controller.mode == ThemeMode.system) _syncWindowFrame();
  }

  void _syncWindowFrame() {
    if (defaultTargetPlatform != TargetPlatform.windows) return;
    final dark = switch (_controller.mode) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark,
    };
    unawaited(_window.invokeMethod<void>('setDarkFrame', dark));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_syncWindowFrame);
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppThemeScope(
      controller: _controller,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, child) => MaterialApp(
          title: 'GeoScatter3D',
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(AppTokens.light, Brightness.light),
          darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
          themeMode: _controller.mode,
          home: const MainShell(),
        ),
      ),
    );
  }
}
