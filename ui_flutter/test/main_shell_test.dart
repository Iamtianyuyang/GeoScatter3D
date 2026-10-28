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
import 'support/native_like.dart';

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

  testWidgets('短屏默认折叠状态条（高度断点）', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 560));
    expect(
      find.byKey(const ValueKey('status_strip_collapsed')),
      findsOneWidget,
      reason: '高度低于 shortBreakpoint 时默认折叠，把画面还给视口',
    );
    expect(find.textContaining('FPS'), findsOneWidget, reason: '折叠不丢读数');

    await _pumpShell(tester, size: const Size(1668, 944));
    expect(find.byKey(const ValueKey('status_strip')), findsOneWidget);
  });

  testWidgets('域切换只换内容：容器几何不动，走 crossfade', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    await tester.tap(find.byKey(const ValueKey('rail_data')));
    await tester.pumpAndSettle();
    final first = tester.getRect(find.byKey(const ValueKey('inspector_panel')));

    await tester.tap(find.byKey(const ValueKey('rail_analysis')));
    await tester.pump(const Duration(milliseconds: 60));
    final mid = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    await tester.pumpAndSettle();
    final last = tester.getRect(find.byKey(const ValueKey('inspector_panel')));

    expect(mid.top, first.top);
    expect(mid.left, first.left);
    expect(mid.size, first.size, reason: '换域不许让面板跳位或改尺寸');
    expect(last.size, first.size);
    expect(_inspectorText('拾取与区域统计'), findsOneWidget);
    expect(_inspectorText('当前数据'), findsNothing);
  });

  testWidgets('抽屉开合可中断：半途反向不留半开面板', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('inspector_panel')), findsOneWidget);
    final fades = tester.widgetList<FadeTransition>(
      find.ancestor(
        of: find.byKey(const ValueKey('inspector_panel')),
        matching: find.byType(FadeTransition),
      ),
    );
    expect(
      fades.every((transition) => transition.opacity.value > 0.99),
      isTrue,
      reason: '收敛后不许停在半透明',
    );
  });

  // 减少动效与正常档各占一个 test：同一个 test 里连续 pumpWidget 会让
  // 上一档的动画状态残留，测出来的"是否还在淡入"不可信。
  Future<void> pumpReduced(WidgetTester tester, {required bool reduce}) async {
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppThemeController(mode: ThemeMode.dark);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppThemeScope(
        controller: controller,
        child: MaterialApp(
          darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
          themeMode: ThemeMode.dark,
          // 必须挂在 MaterialApp **内部**：外层 MediaQuery 会被框架按视图尺寸
          // 重建的那一份覆盖掉，disableAnimations 传不进组件。
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
              child: MainShell(
                service: FakeViewport(),
                viewport: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 只看我自己那层入场透明度（Material 内部也有 Opacity，全树扫会误判）。
  double entranceOpacity(WidgetTester tester, String key) {
    final layers = tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Opacity),
          ),
        )
        .map((widget) => widget.opacity)
        .toList();
    final fades = tester
        .widgetList<FadeTransition>(
          find.ancestor(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(FadeTransition),
          ),
        )
        .map((widget) => widget.opacity.value)
        .toList();
    final values = <double>[...layers, ...fades];
    expect(values, isNotEmpty, reason: '$key 外面没有入场层，测的是空气');
    return values.reduce((a, b) => a < b ? a : b);
  }

  testWidgets('减少动效：一帧就到位，读数一条不少', (tester) async {
    await pumpReduced(tester, reduce: true);
    await tester.pump();
    expect(
      entranceOpacity(tester, 'top_bar'),
      1.0,
      reason: '降级必须是静态替换，不是"很快的动画"',
    );
    expect(find.text('GeoScatter 3D'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rail_data')));
    await tester.pump();
    expect(find.byKey(const ValueKey('inspector_panel')), findsOneWidget);
    expect(entranceOpacity(tester, 'inspector_panel'), 1.0);
    for (final probe in ['当前数据', 'ACTIVE DATASET', '源点数', 'terrain.gs3d']) {
      expect(
        find.textContaining(probe),
        findsWidgets,
        reason: '$probe 在减少动效档缺失',
      );
    }
  });

  testWidgets('正常档：入场途中确实半透明（证明上面那条降级有效）', (tester) async {
    await pumpReduced(tester, reduce: false);
    // 推进 16ms 而不是 pump()：不动时钟的话动画还停在起点，测不出"途中"。
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      entranceOpacity(tester, 'top_bar'),
      lessThan(1.0),
      reason: '正常档入场途中顶栏应仍半透明',
    );

    await tester.tap(find.byKey(const ValueKey('rail_data')));
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      entranceOpacity(tester, 'inspector_panel'),
      lessThan(1.0),
      reason: '面板入场也应从 0 开始',
    );
    await tester.pumpAndSettle();
    expect(entranceOpacity(tester, 'inspector_panel'), 1.0);
    expect(find.text('当前数据'), findsWidgets);
  });

  testWidgets('手势优先级：视口拖=转场景，面板拖=滚内容；点视口=拾取', (tester) async {
    // 这里必须用真 ViewportCanvas（主壳不注入 viewport 就是它）。它带 Ticker，
    // 所以不能用 pumpAndSettle，改成固定推帧。
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 带原生语义的替身：pick.point 要真的回 hit/point，否则测不到命中标记。
    final service = FakeViewport(handler: nativeLike);
    final controller = AppThemeController(mode: ThemeMode.dark);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppThemeScope(
        controller: controller,
        child: MaterialApp(
          darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
          themeMode: ThemeMode.dark,
          home: MainShell(service: service),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    // 1) 在视口空白处拖 = 旋转，不该被当成点选
    final rotate = await tester.startGesture(const Offset(830, 500));
    await rotate.moveBy(const Offset(30, 10));
    await rotate.moveBy(const Offset(30, 10));
    await rotate.up();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      service.calls.map((c) => c.action),
      contains('camera.input'),
      reason: '视口拖拽必须转场景',
    );
    expect(
      service.calls.where((c) => c.action == 'pick.point'),
      isEmpty,
      reason: '拖拽不算点选',
    );

    // 2) 点一下视口 = 拾取，且下发的是逻辑像素（换算在服务层做）
    final before = service.calls.length;
    await tester.tapAt(const Offset(900, 400));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final picks = service.calls
        .skip(before)
        .where((c) => c.action == 'pick.point')
        .toList();
    expect(picks, hasLength(1));
    expect(picks.single.params['x'], 900);
    expect(picks.single.params['y'], 400);
    // 命中后视口上要有标记，位置是逻辑像素（服务负责换算，widget 不再乘 dpr）。
    // key 必须带**命中序号**（`pick_marker_<serial>_<x>_<y>`，清单第 6 项：
    // 只编坐标时原位重复命中不会重播）。这里用正则而不是写死旧格式：
    // 既钉住位置，也钉住“序号段存在”，退回旧 key 同样会红。
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            RegExp(r'^pick_marker_\d+_900_400$')
                .hasMatch((w.key! as ValueKey<String>).value),
      ),
      findsOneWidget,
      reason: '稿 §4：命中 → 视口局部标记短暂显现（flash 150-220ms）',
    );

    // 3) 打开检查器后在面板里拖 = 滚内容，不许顺手把场景也转了
    service.calls.clear();
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    service.calls.clear();
    final panel = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    final scroll = await tester.startGesture(
      Offset(panel.centerLeft.dx + 40, panel.center.dy),
    );
    await scroll.moveBy(const Offset(0, -60));
    await scroll.moveBy(const Offset(0, -60));
    await scroll.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      service.calls.where((c) => c.action == 'camera.input'),
      isEmpty,
      reason: '在检查器里滚内容不该旋转场景',
    );
    expect(
      service.calls.where((c) => c.action == 'pick.point'),
      isEmpty,
      reason: '在检查器里拖动也不该被当成点视口',
    );
    // 面板里的滑标仍可用（说明手势没被视口抢走）
    expect(find.byKey(const ValueKey('slider_点大小')), findsOneWidget);
  });

  testWidgets('底部安全区存在时 chrome 整体抬起，不压系统条', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    // SafeArea 读的是 MediaQuery.padding <- view.padding（viewPadding 是另一份）。
    tester.view.padding = const FakeViewPadding(bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    final controller = AppThemeController(mode: ThemeMode.light);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppThemeScope(
        controller: controller,
        child: MaterialApp(
          theme: buildAppTheme(AppTokens.light, Brightness.light),
          home: MainShell(
            service: FakeViewport(),
            viewport: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final status = tester.getRect(find.byKey(const ValueKey('status_strip')));
    // 无安全区时底边 932-13=919；有 24 手势条应抬到 895。
    expect(
      (status.bottom - (932 - 13 - 24)).abs(),
      lessThanOrEqualTo(1),
      reason: '状态条必须让开底部安全区，实际 bottom=${status.bottom}',
    );
  });

  testWidgets('稿面 CSS 盒子逐条钉住：顶栏/检查器/导航球/浮层/状态条', (tester) async {
    // 这些数字直接来自 interactive_prototype.html 的绝对定位值（宽屏 1600x1000）。
    await _pumpShell(tester, size: const Size(1600, 1000));
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pumpAndSettle();

    Rect rect(String key) => tester.getRect(find.byKey(ValueKey(key)));
    final top = rect('top_bar');
    expect(
      (top.left - 24).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .topbar left:24',
    );
    expect(
      (top.top - 22).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .topbar top:22',
    );
    expect(
      (top.right - 1576).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 right:24',
    );
    expect(
      (top.height - 66).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 height:66',
    );

    final panel = rect('inspector_panel');
    expect(
      (panel.width - 340).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .panel width:340',
    );
    expect(
      (panel.top - 111).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .panel top:111',
    );
    expect(
      (panel.bottom - 908).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .panel bottom:92',
    );
    expect(
      (panel.right - 1576).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .panel right:24',
    );

    final gizmo = rect('axis_gizmo');
    expect(
      (gizmo.width - 102).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .axis 102x102',
    );
    expect(
      (gizmo.right - 1203).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .axis right:397',
    );
    expect(
      (gizmo.top - 128).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .axis top:128',
    );

    final fab = rect('viewport_fab');
    expect(
      (fab.right - 1209).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .viewport-fab right:391',
    );
    expect(
      (fab.bottom - 896).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 bottom:104',
    );
    // 无障碍优先于像素：三枚 44 命中盒 + 12 内距 = 144，比稿的 137 宽 7px；
    // 图标间隙已按稿的 pitch 取到最小（fabGap 0、顶栏 iconGap 2）。
    expect(fab.width, greaterThanOrEqualTo(137 + 7), reason: '44dp 命中区必然比稿宽');

    final rail = rect('workspace_dock');
    expect(
      (rail.width - 62).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .rail width:62',
    );
    expect(
      (rail.left - 24).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .rail left:24',
    );
    expect(
      (rail.top - 115).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .rail top:115',
    );

    final card = rect('dataset_context_card');
    expect(
      (card.width - 252).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .context-card width:252',
    );
    expect((card.left - 111).abs(), lessThanOrEqualTo(1), reason: '稿 left:111');

    final status = rect('status_strip');
    expect(
      (status.height - 53).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .status height:53',
    );
    expect(
      (status.bottom - 978).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 bottom:22',
    );
    expect((status.left - 24).abs(), lessThanOrEqualTo(1));
    // 浮层之间不许重叠（稿原型里 fab 与 axis 都会压到面板，实现必须让开）
    expect(gizmo.right, lessThanOrEqualTo(panel.left + 0.5));
    expect(fab.right, lessThanOrEqualTo(panel.left + 0.5));
    expect(status.top, greaterThanOrEqualTo(fab.bottom));
  });

  testWidgets('窄档浮层盒子：不压顶栏、不压三域胶囊、不压状态条', (tester) async {
    await _pumpShell(tester, size: const Size(860, 910));
    await tester.tap(find.byKey(const ValueKey('nav_analysis')));
    await tester.pumpAndSettle();

    final sheet = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    final top = tester.getRect(find.byKey(const ValueKey('top_bar')));
    final nav = tester.getRect(find.byKey(const ValueKey('domain_nav')));
    final status = tester.getRect(find.byKey(const ValueKey('status_strip')));
    final fab = tester.getRect(find.byKey(const ValueKey('viewport_fab')));

    expect(
      (sheet.left - 15).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 .panel left:15',
    );
    expect(
      (sheet.right - 845).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 right:15',
    );
    expect(
      (sheet.height - 345).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 height:345',
    );
    expect(sheet.top, greaterThan(top.bottom), reason: '不许顶穿顶栏');
    expect(sheet.bottom, lessThanOrEqualTo(nav.top), reason: '浮层与域切换胶囊不许重叠');
    expect(nav.bottom, lessThanOrEqualTo(status.top), reason: '胶囊不压状态条');
    expect(fab.bottom, lessThanOrEqualTo(sheet.top), reason: '视口浮层停在浮层之上');
  });

  testWidgets('手机档浮层盒子（稿 430x932：bottom 128 / height 320 / 球 80）', (
    tester,
  ) async {
    await _pumpShell(
      tester,
      size: const Size(430, 932),
      brightness: Brightness.light,
    );
    await tester.tap(find.byKey(const ValueKey('nav_analysis')));
    await tester.pumpAndSettle();

    final sheet = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    expect(
      (sheet.bottom - (932 - 128)).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 bottom:128',
    );
    expect(
      (sheet.height - 320).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 @620 height:320',
    );
    final gizmo = tester.getRect(find.byKey(const ValueKey('axis_gizmo')));
    expect(
      (gizmo.width - 80).abs(),
      lessThanOrEqualTo(1),
      reason: '稿手机档 .axis 80',
    );
    expect(
      (gizmo.right - (430 - 18)).abs(),
      lessThanOrEqualTo(1),
      reason: 'right:18',
    );
    expect((gizmo.top - 101).abs(), lessThanOrEqualTo(1), reason: 'top:101');
    final status = tester.getRect(find.byKey(const ValueKey('status_strip')));
    expect(
      (status.height - 44).abs(),
      lessThanOrEqualTo(1),
      reason: '稿 @620 height:44',
    );
    expect(
      (status.bottom - (932 - 13)).abs(),
      lessThanOrEqualTo(1),
      reason: 'bottom:13',
    );
  });

  testWidgets('面板内元素不许落在面板盒外（折叠/裁剪可见性判据）', (tester) async {
    // 标准 B 与标准 C 都测到"元素存在但拍不到"（裁图落到视口底色）：
    // 那就是把控件藏到折叠线以下。现在按域逐个断言关键末元素在面板盒内。
    const lastByKey = <String, String>{
      // 限制说明必须留在首屏（稿如此），所以折叠态下最后一个可见元素是说明框
      'rail_appearance': 'notice_box',
      'rail_data': 'btn_应用预算',
      'rail_analysis': 'btn_统计该区域',
    };
    for (final entry in lastByKey.entries) {
      await _pumpShell(tester, size: const Size(1600, 1000));
      await tester.tap(find.byKey(ValueKey(entry.key)));
      await tester.pumpAndSettle();
      final panel = tester.getRect(
        find.byKey(const ValueKey('inspector_panel')),
      );
      final last = find.byKey(ValueKey(entry.value));
      expect(
        last,
        findsOneWidget,
        reason: '${entry.key} 找不到末元素 ${entry.value}',
      );
      final rect = tester.getRect(last);
      expect(
        rect.bottom,
        lessThanOrEqualTo(panel.bottom + 0.5),
        reason: '${entry.key} 的 ${entry.value} 落在面板底边以下（折叠线以下=看不见）',
      );
      expect(rect.top, greaterThanOrEqualTo(panel.top - 0.5));
    }
  });

  testWidgets('窄档区域统计：滚到开关→展开→四界输入可达（D-040 判据）', (tester) async {
    // 判据是**可达**，不是"一屏装得下"：稿 03/04 的浮层就是 345 高 + 内容滚动。
    // 曾经误写成"直接点 region_toggle"，但那开关本身就在折叠线以下，
    // 点击落在裁剪外 → 看起来像"开关坏了"，其实是测试没滚。
    await _pumpShell(tester, size: const Size(860, 910));
    await tester.tap(find.byKey(const ValueKey('nav_analysis')));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const ValueKey('region_toggle'));
    expect(toggle, findsOneWidget);
    expect(
      find.byKey(const ValueKey('region_min X')),
      findsNothing,
      reason: '折叠时不该把这些控件塞进滚动区',
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    // 标签按稿是大写（.toUpperCase()），断言用字段 key，别去找文案
    final field = find.byKey(const ValueKey('region_max Y'));
    expect(field, findsOneWidget, reason: '展开后四界输入必须被构建');
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    final rect = tester.getRect(field);
    expect(
      rect.top >= sheet.top - 0.5 && rect.bottom <= sheet.bottom + 0.5,
      isTrue,
      reason: '滚动后 max Y 必须完整进入可视区，实际 rect=$rect sheet=$sheet',
    );
  });

  testWidgets('状态条数字组靠左连排（稿 .status 判据，D-007）', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    final strip = tester.getRect(find.byKey(const ValueKey('status_strip')));
    final fps = tester.getRect(find.byKey(const ValueKey('stat_FPS')));
    final engine = tester.getRect(find.byKey(const ValueKey('stat_引擎')));
    // 稿：DEMO｜60 FPS｜16.7 ms… 从左侧身份之后就开始排，右侧只留 badge。
    expect(
      fps.left - strip.left,
      lessThan(strip.width * 0.30),
      reason: '数字组必须靠左连排；实测 fps 起点距条左 ${fps.left - strip.left}px',
    );
    expect(engine.left, greaterThan(fps.left), reason: '数字组从左往右递增排列');
    expect(engine.right, lessThanOrEqualTo(strip.right));
  });

  testWidgets('三档球径下 ±Y 标签必须完整落在球内（D-041）', (tester) async {
    for (final size in const <Size>[
      Size(1668, 944), // 球 102
      Size(860, 910), // 球 90
      Size(430, 932), // 球 80
    ]) {
      await _pumpShell(tester, size: size);
      final ball = tester.getRect(find.byKey(const ValueKey('axis_gizmo')));
      for (final axis in <int>[2, 3]) {
        final label = tester.getRect(find.byKey(ValueKey('gizmo_axis_$axis')));
        expect(
          label.left >= ball.left - 0.5 &&
              label.right <= ball.right + 0.5 &&
              label.top >= ball.top - 0.5 &&
              label.bottom <= ball.bottom + 0.5,
          isTrue,
          reason: '$size 球径下轴 $axis 标签越出球盒：label=$label ball=$ball',
        );
      }
    }
  });

  testWidgets('顶栏右组必须贴右内缩（D-042：三个 flex 平分 slack 会留 400px 空洞）', (tester) async {
    for (final size in const <Size>[
      Size(1668, 944),
      Size(860, 910),
      Size(430, 932),
    ]) {
      await _pumpShell(tester, size: size);
      final bar = tester.getRect(find.byKey(const ValueKey('top_bar')));
      final right = tester.getRect(
        find.byKey(const ValueKey('toggle_inspector')),
      );
      expect(
        bar.right - right.right,
        lessThanOrEqualTo(22),
        reason:
            '$size 下三枚图标没贴右内缩，空洞 '
            '${(bar.right - right.right).toStringAsFixed(0)}px',
      );
    }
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
