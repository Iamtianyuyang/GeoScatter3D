import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/widgets/inspector_panel.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

import 'support/fake_viewport.dart';
import 'support/native_like.dart';

Future<void> _settle(WidgetTester tester, String tag) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  // ignore: avoid_print
  print('[$tag] transient=${tester.binding.transientCallbackCount}');
}

/// 临时：把新主壳渲染成 PNG 供人眼复查（收口时删除本文件）。
Future<void> _loadFonts() async {
  for (final entry in <String, String>{
    'NotoSansCJKsc': 'assets/fonts/NotoSansCJKsc-Regular.otf',
    'GeoSans': 'assets/fonts/Roboto-Regular.ttf',
    'MaterialIcons':
        'C:/src/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  }.entries) {
    final Future<ByteData> source = entry.value.startsWith('C:/')
        ? File(entry.value).readAsBytes().then(
            (bytes) => ByteData.sublistView(Uint8List.fromList(bytes)),
          )
        : rootBundle.load(entry.value);
    final loader = FontLoader(entry.key)..addFont(source);
    await loader.load();
  }
}

void main() {
  setUp(() async => _loadFonts());
  Future<void> shoot(
    WidgetTester tester, {
    required String name,
    required Size size,
    required Brightness brightness,
    String? domain,
    bool diagnostics = false,
    bool expectInspector = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppThemeController(
      mode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    );
    addTearDown(controller.dispose);
    final service = FakeViewport(handler: (a, p) => nativeLike(a, p));
    await tester.pumpWidget(
      AppThemeScope(
        controller: controller,
        child: MaterialApp(
          theme: buildAppTheme(AppTokens.light, Brightness.light),
          darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
          themeMode: controller.mode,
          home: RepaintBoundary(
            key: const ValueKey('capture_root'),
            child: MainShell(service: service, viewport: const _FakeCloud()),
          ),
        ),
      ),
    );
    await _settle(tester, name);
    // ignore: avoid_print
    print(
      '[$name] nav_appearance=${find.byKey(const ValueKey('nav_analysis')).evaluate().length} '
      'rail=${find.byKey(const ValueKey('rail_appearance')).evaluate().length}',
    );
    if (domain != null) {
      await tester.tap(find.byKey(ValueKey(domain)));
      // ignore: avoid_print
      print(
        '[$name] after tap ex=${tester.takeException()} '
        'panelType=${find.byType(InspectorPanel).evaluate().length}',
      );
      await _settle(tester, name);
    }
    if (domain != null && name.contains('analysis')) {
      // 让面板拍到"已命中 + 已统计"的真实形态，而不只是空态。
      service.pickAt(const Offset(700, 420), pixelRatio: 1);
      service.measureRegion(minX: -50, maxX: 50, minY: -50, maxY: 50);
      await tester.pumpAndSettle();
    }
    if (diagnostics) {
      await tester.tap(find.byKey(const ValueKey('toggle_diagnostics')));
      await _settle(tester, name);
    }
    await tester.pump(const Duration(milliseconds: 400));

    // ignore: avoid_print
    print(
      '[$name] inspector=${find.byKey(const ValueKey('inspector_panel')).evaluate().length} '
      'sheetRect=${find.byKey(const ValueKey('inspector_panel')).evaluate().isNotEmpty ? tester.getRect(find.byKey(const ValueKey('inspector_panel'))) : null}',
    );
    if (expectInspector) {
      expect(
        find.byKey(const ValueKey('inspector_panel')),
        findsOneWidget,
        reason: '$name 的检查器没在画面里，证据图无效',
      );
    }
    if (domain != null && name.contains('analysis')) {
      // 让面板拍到"已命中 + 已统计"的真实形态，而不只是空态。
      service.pickAt(const Offset(700, 420), pixelRatio: 1);
      service.measureRegion(minX: -50, maxX: 50, minY: -50, maxY: 50);
      await tester.pumpAndSettle();
    }
    if (diagnostics) {
      expect(find.byKey(const ValueKey('telemetry_hud')), findsOneWidget);
    }
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('capture_root')),
    );
    // toImage / toByteData 必须跑在真实事件循环里，否则在测试环境中永不返回。
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(
        'C:/Users/tianyy/code/GeoScatter3D/tmp/design-evidence/v3',
      ).create(recursive: true);
      File(
        'C:/Users/tianyy/code/GeoScatter3D/tmp/design-evidence/v3/$name.png',
      ).writeAsBytesSync(byteData!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('capture a', (tester) async {
    await shoot(
      tester,
      name: 'a-wide-dark-appearance',
      size: const Size(1600, 1000),
      brightness: Brightness.dark,
      domain: 'rail_appearance',
      expectInspector: true,
    );
  });

  testWidgets('capture b', (tester) async {
    await shoot(
      tester,
      name: 'b-wide-light-data',
      size: const Size(1600, 1000),
      brightness: Brightness.light,
      domain: 'rail_data',
      expectInspector: true,
    );
  });

  testWidgets('capture c', (tester) async {
    await shoot(
      tester,
      name: 'c-narrow-dark-analysis',
      size: const Size(860, 910),
      brightness: Brightness.dark,
      domain: 'nav_analysis',
      expectInspector: true,
    );
  });

  testWidgets('capture d', (tester) async {
    await shoot(
      tester,
      name: 'd-phone-light-analysis',
      size: const Size(430, 932),
      brightness: Brightness.light,
      domain: 'nav_analysis',
      expectInspector: true,
    );
  });

  testWidgets('capture e', (tester) async {
    await shoot(
      tester,
      name: 'e-wide-dark-diagnostics',
      size: const Size(1600, 1000),
      brightness: Brightness.dark,
      diagnostics: true,
    );
  });
}

/// 近似参考图里的合成点云底色（只用于比对 chrome，中心画面不参与保真度）。
class _FakeCloud extends StatelessWidget {
  const _FakeCloud();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFF0B2A3F),
            Color(0xFF1E5F87),
            Color(0xFF3C2A6E),
          ],
        ),
      ),
      child: CustomPaint(painter: _HillsPainter()),
    );
  }
}

class _HillsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.stroke;
    for (var row = 0; row < 42; row++) {
      final path = Path();
      final y0 = size.height * (0.42 + row * 0.012);
      for (var x = 0; x <= size.width; x += 8) {
        final t = x / size.width;
        final bump =
            90 *
                (1 - (t - 0.32).abs() * 3.2).clamp(0.0, 1.0) *
                (1 - (1 - (t - 0.32).abs() * 3.2).clamp(0.0, 1.0)) *
                3.6 +
            70 * (1 - (t - 0.62).abs() * 3.0).clamp(0.0, 1.0);
        final y = y0 - bump + 6 * (row / 42);
        if (x == 0) {
          path.moveTo(x.toDouble(), y);
        } else {
          path.lineTo(x.toDouble(), y);
        }
      }
      paint.color = HSLColor.fromAHSL(
        0.75,
        (190 + row * 4.2) % 360,
        0.72,
        0.55,
      ).toColor();
      paint.strokeWidth = 1.1;
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
