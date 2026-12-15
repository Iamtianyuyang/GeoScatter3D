// 标准 A/B/C 之外的第四条机器判据：真实外壳里的「单行文字宽度截断」扫描。
//
// 为什么必须自带 pump 且单独成文件：
// 这条判据只有在**产品真实字体**下才可信。`flutter test` 默认把所有字形
// 渲染成 1em 方块（实测 'iiiiiiiiii' 与 'MMMMMMMMMM' 同宽 200px），
// 拉丁文宽度被系统性放大约 2 倍，`terrain.gs3d` 这类放得下的文本会被误判。
// 而字体注册只能在 setUpAll 阶段做，所以这里用 setUpAll(loadAppFonts) 单独跑。
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

import 'support/app_fonts.dart';
import 'support/fake_viewport.dart';

void main() {
  setUpAll(loadAppFonts);

  testWidgets('宽/窄/手机 × 数据/显示/分析：单行文字零宽度截断（D-048 宽度半边）', (tester) async {
    final hits = <String>[];
    for (final size in const [
      Size(1668, 944),
      Size(860, 910),
      Size(390, 844),
    ]) {
      for (final key in const [
        'rail_data',
        'rail_appearance',
        'rail_analysis',
        'nav_data',
        'nav_appearance',
        'nav_analysis',
      ]) {
        await _pump(tester, size);
        final target = find.byKey(ValueKey(key));
        if (target.evaluate().isEmpty) continue;
        await tester.tap(target);
        await tester.pumpAndSettle();
        for (final ro in tester.allRenderObjects.whereType<RenderParagraph>()) {
          if (ro.maxLines != 1) continue;
          final data = ro.text.toPlainText();
          if (data.trim().isEmpty) continue;
          if (!ro.didExceedMaxLines) continue;
          final top = ro.localToGlobal(Offset.zero);
          hits.add(
            '${size.width.toInt()}x${size.height.toInt()} $key :: $data '
            '盒=${ro.size.width.toStringAsFixed(0)} '
            '@${top.dx.toStringAsFixed(0)},${top.dy.toStringAsFixed(0)}',
          );
        }
      }
    }
    expect(
      hits.toSet(),
      isEmpty,
      reason: '被宽度截断的单行文字：${hits.toSet().join(' ; ')}',
    );
  });

  testWidgets('字体确实注册了（判据自身的守卫：方块字体会让上面那条假绿/假红）', (tester) async {
    double w(String s) {
      final tp = TextPainter(
        // 必须显式点名产品字体族：不带 fontFamily 的样式本来就落 Ahem，
        // 那样这条守卫测的是"我有没有写 family"，而不是"字体有没有注册"。
        text: TextSpan(
          text: s,
          style: const TextStyle(
            fontFamily: 'GeoSans',
            fontFamilyFallback: <String>['NotoSansCJKsc'],
            fontSize: 20,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp.width;
    }

    // 方块字体下比值恒等于 1.00；真字体里 M 明显宽于 i。
    expect(w('MMMMMMMMMM') / w('iiiiiiiiii'), greaterThan(1.5));
  });
}

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = AppThemeController(mode: ThemeMode.dark);
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    AppThemeScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, child) => MaterialApp(
          theme: buildAppTheme(AppTokens.light, Brightness.light),
          darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
          themeMode: controller.mode,
          home: MainShell(
            service: FakeViewport(),
            viewport: const SizedBox.expand(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
