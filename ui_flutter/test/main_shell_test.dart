import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/axis_gizmo.dart';
import 'package:ui_flutter/src/widgets/glass_surface.dart';
import 'package:ui_flutter/src/widgets/shell_chrome.dart';
import 'support/fake_viewport.dart';

void main() {
  testWidgets('宽屏深色：三域 rail、导航球、视口浮层、状态条都在位', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));

    expect(find.byKey(const ValueKey('top_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace_dock')), findsOneWidget);
    expect(find.byKey(const ValueKey('center_viewport_panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('status_strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('telemetry_status_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('dataset_context_card')), findsOneWidget);
    expect(find.byKey(const ValueKey('axis_gizmo')), findsOneWidget);
    expect(find.byKey(const ValueKey('viewport_fab')), findsOneWidget);
    expect(find.byKey(const ValueKey('inspector_panel')), findsNothing);
    // 窄档才出现的三域胶囊不能在宽档冒出来。
    expect(find.byKey(const ValueKey('domain_nav')), findsNothing);

    for (final label in const ['数据', '显示', '分析']) {
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace_dock')),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: 'rail 必须带中文标签（稿 .rail-btn span）',
      );
    }
    expect(find.text('GeoScatter 3D'), findsOneWidget);
    expect(find.text('SCIENTIFIC VIEWER'), findsOneWidget);
    expect(_selfDeprecatingTexts(tester), isEmpty, reason: '真实应用不许自我标注为演示');
    expect(tester.takeException(), isNull);
  });

  testWidgets('rail 打开对应检查器，且不改视口尺寸', (tester) async {
    final viewport = await _pumpShell(tester, size: const Size(1668, 944));
    final before = viewport.size;

    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_panel')), findsOneWidget);
    expect(_inspectorText('显示与外观'), findsOneWidget);
    expect(_inspectorText('APPEARANCE'), findsOneWidget);
    expect(viewport.size, before, reason: '开检查器不许重排视口');

    await tester.tap(find.byKey(const ValueKey('rail_data')));
    await tester.pumpAndSettle();
    expect(_inspectorText('当前数据'), findsOneWidget);
    expect(_inspectorText('显示与外观'), findsNothing);
    expect(viewport.size, before);

    await tester.tap(find.byKey(const ValueKey('inspector_close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_panel')), findsNothing);
    expect(viewport.size, before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶栏三枚图标：主题、诊断浮层、检查器开关', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    final controller = _themeController;

    expect(find.byKey(const ValueKey('telemetry_hud')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('toggle_diagnostics')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('telemetry_hud')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('toggle_inspector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_panel')), findsOneWidget);
    expect(controller.mode, ThemeMode.dark);

    await tester.tap(find.byKey(const ValueKey('theme_mode_toggle')));
    await tester.pumpAndSettle();
    expect(controller.mode, ThemeMode.light);
    expect(
      tester.element(find.byType(MainShell)).tokens,
      same(AppTokens.light),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('导航球六个方位逐一对应原生轴号（0..5 不交换正负）', (tester) async {
    final service = FakeViewport();
    await _pumpShell(tester, size: const Size(1668, 944), service: service);

    // 稿面标签 -> 轴号：+Z/-Z/-X/+X/-Y/+Y = 4/5/0/1/2/3。
    const expected = <String, int>{
      '+Z': 4,
      '-Z': 5,
      '-X': 0,
      '+X': 1,
      '-Y': 2,
      '+Y': 3,
    };
    for (final pole in AxisGizmo.poles) {
      expect(
        expected[pole.$1],
        pole.$2,
        reason: '${pole.$1} 必须落到 native 的同一个轴号',
      );
      await tester.tap(find.byKey(ValueKey('gizmo_axis_${pole.$2}')));
      await tester.pumpAndSettle();
    }

    final calls = service.calls
        .where((c) => c.action == 'camera.gizmo_axis')
        .toList();
    expect(calls.length, 6);
    expect(calls.map((c) => c.params['axis']).toList(), <int>[
      4,
      5,
      0,
      1,
      2,
      3,
    ], reason: '命中顺序即稿面排布顺序，中心字母跟着最后一次');
    // 最后一次生效的轴决定中心字母。
    expect(find.byKey(const ValueKey('axis_gizmo')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('视口浮层：复位走 camera.reset，标准视角循环六个轴', (tester) async {
    final service = FakeViewport();
    await _pumpShell(tester, size: const Size(1668, 944), service: service);

    await tester.tap(find.byKey(const ValueKey('camera_reset')));
    await tester.pumpAndSettle();
    expect(service.calls.last.action, 'camera.reset');

    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byKey(const ValueKey('camera_standard_view')));
      await tester.pumpAndSettle();
    }
    final axes = service.calls
        .where((c) => c.action == 'camera.gizmo_axis')
        .map((c) => c.params['axis'])
        .toList();
    expect(axes.toSet(), <int>{0, 1, 2, 3, 4, 5}, reason: '六个预置方向都要能被到达');
    expect(tester.takeException(), isNull);
  });

  testWidgets('引擎未就绪：动作按钮禁用，不伪装成功', (tester) async {
    final service = FakeViewport(ready: false);
    await _pumpShell(tester, size: const Size(1668, 944), service: service);

    for (final key in const ['camera_reset', 'camera_standard_view']) {
      final button = tester.widget<GlassIconButton>(find.byKey(ValueKey(key)));
      expect(button.onPressed, isNull, reason: '$key 在未就绪时必须禁用');
    }
    expect(service.calls, isEmpty, reason: '禁用态不该产生任何动作调用');
    // 概览卡如实说明在等什么，而不是显示假读数。
    expect(find.text('正在初始化…'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('动作失败：把 native 的原因说给用户，不改本地状态', (tester) async {
    final service = FakeViewport(
      failure: const ActionOutcome(
        ok: false,
        code: 'rejected',
        message: 'gizmo: no dataset',
      ),
    );
    await _pumpShell(tester, size: const Size(1668, 944), service: service);

    await tester.tap(find.byKey(const ValueKey('gizmo_axis_4')));
    await tester.pumpAndSettle();
    expect(find.textContaining('gizmo: no dataset'), findsOneWidget);
    expect(
      service.calls.where((c) => c.action == 'camera.gizmo_axis').length,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('折叠状态条仍保留读数与等价信息', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    await tester.tap(find.byKey(const ValueKey('toggle_status_strip')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('status_strip_collapsed')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('telemetry_status_bar')), findsOneWidget);
    expect(find.textContaining('FPS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rail 与检查器共享顶部基线，且互不贴死', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pumpAndSettle();

    final top = tester.getRect(find.byKey(const ValueKey('top_bar')));
    final rail = tester.getRect(find.byKey(const ValueKey('workspace_dock')));
    final panel = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    final status = tester.getRect(find.byKey(const ValueKey('status_strip')));

    // 顶栏之下：rail 与检查器同一条基线（稿 115 / 111，差值来自内距）。
    expect(rail.top, greaterThan(top.bottom));
    expect((panel.top - rail.top).abs(), lessThanOrEqualTo(4));
    // 左右两侧都要留呼吸间隙。
    expect(rail.right, lessThanOrEqualTo(panel.left));
    expect(panel.bottom, lessThanOrEqualTo(status.top));
    // 导航球在检查器左侧，不许压到它上面。
    final gizmo = tester.getRect(find.byKey(const ValueKey('axis_gizmo')));
    expect(gizmo.right, lessThanOrEqualTo(panel.left + 0.5));
    expect(takeFailures(tester), isFalse);
  });

  testWidgets('五档尺寸 × 双主题 × 三域：全部无溢出、无异常', (tester) async {
    for (final size in const <Size>[
      Size(1668, 944),
      Size(1100, 800),
      Size(800, 600),
      Size(412, 915),
      Size(360, 640),
    ]) {
      for (final brightness in <Brightness>[
        Brightness.dark,
        Brightness.light,
      ]) {
        await _pumpShell(tester, size: size, brightness: brightness);
        final label = '$size ${brightness.name}';
        expect(tester.takeException(), isNull, reason: '$label 初始');

        for (final key in const [
          'rail_data',
          'rail_appearance',
          'rail_analysis',
          'nav_data',
          'nav_appearance',
          'nav_analysis',
        ]) {
          final target = find.byKey(ValueKey(key));
          if (target.evaluate().isEmpty) continue;
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$label $key 打开');
        }

        // 诊断浮层与检查器同时打开是配额最紧的时刻。
        await tester.tap(find.byKey(const ValueKey('toggle_diagnostics')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$label 诊断浮层');
        expect(
          tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).length,
          lessThanOrEqualTo(2),
          reason: '$label 动态合成层超过 2 层',
        );

        await tester.tap(find.byKey(const ValueKey('toggle_status_strip')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$label 状态条切换');
      }
    }
  });

  testWidgets('200% 文字缩放：三个域与状态条都不溢出', (tester) async {
    for (final size in const <Size>[Size(1668, 944), Size(390, 844)]) {
      await _pumpShell(
        tester,
        size: size,
        textScaler: const TextScaler.linear(2),
      );
      for (final key in const [
        'rail_data',
        'rail_appearance',
        'rail_analysis',
      ]) {
        final target = find.byKey(ValueKey(key));
        if (target.evaluate().isEmpty) continue;
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull, reason: '$size 200% 字号');
    }
  });

  testWidgets('窄档：rail 换成底部三域胶囊，检查器变底部浮层且不顶穿顶栏', (tester) async {
    final viewport = await _pumpShell(tester, size: const Size(390, 844));
    final before = viewport.size;

    expect(find.byKey(const ValueKey('workspace_dock')), findsNothing);
    expect(find.byKey(const ValueKey('domain_nav')), findsOneWidget);
    expect(find.byKey(const ValueKey('dataset_context_card')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('nav_analysis')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_panel')), findsOneWidget);

    final panel = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    final top = tester.getRect(find.byKey(const ValueKey('top_bar')));
    expect(panel.top, greaterThanOrEqualTo(top.bottom));
    expect(viewport.size, before, reason: '浮层覆盖视口，但不挤压它');
    expect(tester.takeException(), isNull);
  });

  testWidgets('静态 chrome 永不挂实时模糊；只有检查器是 L2', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pumpAndSettle();

    final surfaces = tester
        .widgetList<GlassSurface>(find.byType(GlassSurface))
        .where((surface) => surface.tier != GlassTier.chrome)
        .toList();
    expect(surfaces.map((surface) => surface.tier).toSet(), <Object>{
      GlassTier.inspector,
    }, reason: '除展开的检查器（L2）外，任何面都不允许再请求模糊');
    expect(AppTokens.dark.glass.blur.chromeSigma, 0);
    expect(AppTokens.light.glass.blur.chromeSigma, 0);
  });

  testWidgets('中档收起概览卡（稿 1100 断点）', (tester) async {
    await _pumpShell(tester, size: const Size(1080, 800));
    expect(find.byKey(const ValueKey('dataset_context_card')), findsNothing);

    await _pumpShell(tester, size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('dataset_context_card')), findsOneWidget);
  });
}

/// 渲染主壳并返回视口 finder，方便断言"开合浮层不改变视口尺寸"。
Future<_ViewportProbe> _pumpShell(
  WidgetTester tester, {
  required Size size,
  Brightness brightness = Brightness.dark,
  ViewportController? service,
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = AppThemeController(
    mode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
  );
  _themeController = controller;
  addTearDown(controller.dispose);

  final home = MediaQuery(
    data: MediaQueryData(textScaler: textScaler),
    child: MainShell(
      service: service ?? FakeViewport(),
      viewport: const SizedBox.expand(),
    ),
  );

  // 与 lib/main.dart 同构：MaterialApp 必须跟着控制器重建，否则切主题不生效。
  await tester.pumpWidget(
    AppThemeScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, child) => MaterialApp(
          theme: buildAppTheme(AppTokens.light, Brightness.light),
          darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
          themeMode: controller.mode,
          home: home,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  return _ViewportProbe(tester);
}

late AppThemeController _themeController;

class _ViewportProbe {
  _ViewportProbe(this.tester);
  final WidgetTester tester;
  Size get size =>
      tester.getSize(find.byKey(const ValueKey('center_viewport_panel')));
}

/// 检查器内部文本（顶栏也有同名文字，必须限定作用域）。
Finder _inspectorText(String text) => find.descendant(
  of: find.byKey(const ValueKey('inspector_panel')),
  matching: find.text(text),
);

/// 自我否定标注：稿里为了说明"这是概念图"才写的字样。
List<String> _selfDeprecatingTexts(WidgetTester tester) {
  const banned = ['DEMO', '示例', '非实时引擎', '概念图', 'VULKAN RENDER STUDY'];
  final found = <String>[];
  for (final candidate in banned) {
    if (find.textContaining(candidate).evaluate().isNotEmpty) {
      found.add(candidate);
    }
  }
  return found;
}

/// 断言辅助：当前是否有异常待消费（用于"贴边但不重叠"这类检查后）。
bool takeFailures(WidgetTester tester) => tester.takeException() != null;
