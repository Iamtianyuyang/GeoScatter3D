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

  /// 测试可注入固定主题模式；正式应用默认跟随系统。
  final AppThemeController? themeController;

  @override
  State<GeoScatter3dApp> createState() => _GeoScatter3dAppState();
}

class _GeoScatter3dAppState extends State<GeoScatter3dApp> {
  late final AppThemeController _controller =
      widget.themeController ?? AppThemeController();
  late final bool _ownsController = widget.themeController == null;

  @override
  void dispose() {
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
