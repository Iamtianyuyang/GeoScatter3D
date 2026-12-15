import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/axis_gizmo.dart';
import 'package:ui_flutter/src/widgets/workbench_surface.dart';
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
    expect(find.byKey(const ValueKey('dataset_name')), findsOneWidget);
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
    expect(find.text('SCIENTIFIC VIEWER'), findsNothing);
    expect(_selfDeprecatingTexts(tester), isEmpty, reason: '真实应用不许自我标注为演示');
    expect(tester.takeException(), isNull);
  });

  testWidgets('rail 打开对应检查器，且不改视口尺寸', (tester) async {
    final viewport = await _pumpShell(tester, size: const Size(1668, 944));
    final before = viewport.size;

    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_panel')), findsOneWidget);
    expect(_inspectorText('显示设置'), findsOneWidget);
    expect(_inspectorText('颜色映射'), findsOneWidget);
    expect(viewport.size, before, reason: '开检查器不许重排视口');

    await tester.tap(find.byKey(const ValueKey('rail_data')));
    await tester.pumpAndSettle();
    expect(_inspectorText('数据与导出'), findsOneWidget);
    expect(_inspectorText('显示设置'), findsNothing);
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
      final button = tester.widget<ToolButton>(find.byKey(ValueKey(key)));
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

  testWidgets('左右工作区与顶栏、状态栏共用边界', (tester) async {
    await _pumpShell(tester, size: const Size(1668, 944));
    await tester.tap(find.byKey(const ValueKey('rail_appearance')));
    await tester.pumpAndSettle();

    final top = tester.getRect(find.byKey(const ValueKey('top_bar')));
    final rail = tester.getRect(find.byKey(const ValueKey('workspace_dock')));
    final panel = tester.getRect(find.byKey(const ValueKey('inspector_panel')));
    final status = tester.getRect(find.byKey(const ValueKey('status_strip')));

    expect(rail.top, top.bottom);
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

        final topDiagnostics = find.byKey(const ValueKey('toggle_diagnostics'));
        if (topDiagnostics.evaluate().isEmpty) {
          await tester.tap(find.byKey(const ValueKey('inspector_close')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('camera_diagnostics')));
        } else {
          await tester.tap(topDiagnostics);
        }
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

  testWidgets('窄档：工具区移到底部导航栏，检查器变底部浮层且不顶穿顶栏', (tester) async {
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

  testWidgets('两套主题所有常驻面和临时面均不使用实时模糊', (tester) async {
    for (final brightness in Brightness.values) {
      await _pumpShell(
        tester,
        size: const Size(1280, 800),
        brightness: brightness,
      );
      await tester.tap(find.byKey(const ValueKey('rail_appearance')));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      final surface = tester.widget<WorkbenchSurface>(
        find.byKey(const ValueKey('inspector_panel')),
      );
      expect(surface.tier, SurfaceTier.inspector);
      await tester.tap(find.byKey(const ValueKey('toggle_diagnostics')));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byKey(const ValueKey('inspector_panel')), findsNothing);
      expect(find.byKey(const ValueKey('telemetry_hud')), findsOneWidget);
    }
  });

  testWidgets('各档宽度保留文件名和点数，不让重复概览占据画布', (tester) async {
    for (final width in [320.0, 390.0, 640.0, 800.0, 1080.0, 1280.0]) {
      await _pumpShell(tester, size: Size(width, 800));
      expect(find.byKey(const ValueKey('dataset_name')), findsOneWidget);
      expect(find.byKey(const ValueKey('dataset_context_card')), findsNothing);
      final bar = tester.getRect(find.byKey(const ValueKey('top_bar')));
      final label = tester.getRect(find.byKey(const ValueKey('dataset_name')));
      expect(bar.contains(label.center), isTrue);
      if (width < 720 || width >= 820) {
        expect(
          find.byKey(const ValueKey('source_point_count')),
          findsOneWidget,
        );
      }
    }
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
    expect(_inspectorText('拾取与分析'), findsOneWidget);
    expect(_inspectorText('数据与导出'), findsNothing);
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

  testWidgets('减少动效：去掉位移只留交叉淡入，读数一条不少', (tester) async {
    /*
     * 「减少动效」不是「关掉动效」：位移、缩放、弹簧一律去掉，但交叉淡入要
     * 保留——它是「这里的内容换了」的唯一线索，硬切反而更吓人
     * （WWDC18《Designing Fluid Interfaces》：gentler, not zero）。
     *
     * 因此本用例断言的是「没有位移动画」，而不是「一帧到位」。
     */
    await pumpReduced(tester, reduce: true);
    await tester.pump();
    expect(
      entranceOpacity(tester, 'top_bar'),
      1.0,
      reason: '首帧就该是静态的，不能有入场动画',
    );
    expect(find.text('GeoScatter 3D'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rail_data')));
    await tester.pump();
    expect(find.byKey(const ValueKey('inspector_panel')), findsOneWidget);
    /*
     * 面板入场必须是**短交叉淡入**：一个交叉淡入时长（140 ms）之内就到 1.0。
     * 这条同时钉住「降级成静态替换」的旧行为和「降级成很长动画」的退路——
     * 前者没有理解性线索，后者等于没有尊重系统的减少动效设置。
     */
    await tester.pump(const Duration(milliseconds: 160));
    expect(entranceOpacity(tester, 'inspector_panel'), 1.0);
    for (final probe in ['数据与导出', '数据概览', '源点数', 'terrain.gs3d']) {
      expect(
        find.textContaining(probe),
        findsWidgets,
        reason: '$probe 在减少动效档缺失',
      );
    }
  });

  testWidgets('固定图框立即可用，只有检查器在打开时做短暂过渡', (tester) async {
    await pumpReduced(tester, reduce: false);
    // 推进 16ms 而不是 pump()：不动时钟的话动画还停在起点，测不出"途中"。
    await tester.pump(const Duration(milliseconds: 16));
    expect(entranceOpacity(tester, 'top_bar'), 1.0, reason: '固定工具栏在首帧就应可读');

    await tester.tap(find.byKey(const ValueKey('rail_data')));
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      entranceOpacity(tester, 'inspector_panel'),
      lessThan(1.0),
      reason: '面板入场也应从 0 开始',
    );
    await tester.pumpAndSettle();
    expect(entranceOpacity(tester, 'inspector_panel'), 1.0);
    expect(find.text('数据与导出'), findsWidgets);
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
    final origin = tester.getTopLeft(
      find.byKey(const ValueKey('viewport_gestures')),
    );
    await tester.tapAt(origin + const Offset(900, 400));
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
            RegExp(
              r'^pick_marker_\d+_900_400$',
            ).hasMatch((w.key! as ValueKey<String>).value),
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
    final nav = tester.getRect(find.byKey(const ValueKey('domain_nav')));
    final status = tester.getRect(find.byKey(const ValueKey('status_strip')));
    expect(nav.bottom, 932 - 24);
    expect(status.bottom, nav.top);
  });

  testWidgets('桌面与平板按可见绘图区对中，检查器切换不重新分配纹理', (tester) async {
    for (final size in [
      const Size(1668, 944),
      const Size(1280, 720),
      const Size(1024, 768),
      const Size(800, 600),
      const Size(844, 390),
    ]) {
      final viewport = await _pumpShell(tester, size: size);
      final before = viewport.size;
      Rect rect(String key) => tester.getRect(find.byKey(ValueKey(key)));
      final top = rect('top_bar');
      final dock = rect('workspace_dock');
      final status = rect(
        size.height < 600 ? 'status_strip_collapsed' : 'status_strip',
      );
      final scene = rect('center_viewport_panel');
      expect(
        top,
        Rect.fromLTWH(0, 0, size.width, AppTokens.light.sizes.topBarHeight),
      );
      expect(dock.left, 0);
      expect(dock.width, 68);
      expect(dock.top, top.bottom);
      expect(dock.bottom, status.top);
      expect(status.bottom, size.height);
      expect(
        scene,
        Rect.fromLTRB(dock.right, top.bottom, size.width, status.top),
      );
      for (final key in ['rail_appearance', 'rail_data', 'rail_analysis']) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        final panel = rect('inspector_panel');
        expect(panel.right, size.width);
        expect(panel.width, inInclusiveRange(320, 348));
        expect(panel.top, top.bottom);
        expect(panel.bottom, status.top);
        expect(viewport.size, before);
        expect(
          rect('center_viewport_panel').center.dx,
          closeTo((dock.right + panel.left) / 2, 0.01),
        );
        if (find.byKey(const ValueKey('axis_gizmo')).evaluate().isNotEmpty) {
          expect(rect('axis_gizmo').right, lessThan(panel.left));
        }
      }
      await tester.tap(find.byKey(const ValueKey('inspector_close')));
      await tester.pumpAndSettle();
      expect(rect('center_viewport_panel'), scene);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('手机底栏等分，检查区与状态条相接，视口中心不被遮挡', (tester) async {
    for (final size in [
      const Size(320, 568),
      const Size(360, 640),
      const Size(430, 932),
      const Size(620, 860),
    ]) {
      await _pumpShell(tester, size: size);
      Rect rect(String key) => tester.getRect(find.byKey(ValueKey(key)));
      final nav = rect('domain_nav');
      final bar = rect('top_bar');
      final status = rect(
        size.height < 600 ? 'status_strip_collapsed' : 'status_strip',
      );
      expect(nav.bottom, size.height);
      expect(status.bottom, nav.top);
      expect(nav.height, greaterThanOrEqualTo(48));
      for (final name in ['data', 'appearance', 'analysis']) {
        final key = 'nav_$name';
        expect(rect(key).width, closeTo(size.width / 3, 0.01));
        expect(rect(key).height, greaterThanOrEqualTo(48));
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        final sheet = rect('inspector_panel');
        expect(sheet.bottom, status.top);
        expect(sheet.top, greaterThan(bar.bottom));
        expect(sheet.width, size.width);
        expect(
          rect('center_viewport_panel').center.dy,
          closeTo((sheet.top + bar.bottom) / 2, 0.01),
        );
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.byKey(const ValueKey('inspector_close')));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('面板内元素不许落在面板盒外（折叠/裁剪可见性判据）', (tester) async {
    // 标准 B 与标准 C 都测到"元素存在但拍不到"（裁图落到视口底色）：
    // 那就是把控件藏到折叠线以下。现在按域逐个断言关键末元素在面板盒内。
    const lastByKey = <String, String>{
      // 折叠时最后一项是数值筛选及背景设置的展开按钮。
      'rail_appearance': 'advanced_toggle',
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

  testWidgets('手机区域统计：滚到开关→展开→四界输入可达（D-040 判据）', (tester) async {
    await _pumpShell(tester, size: const Size(390, 844));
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
    data: MediaQueryData(size: size, textScaler: textScaler),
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
