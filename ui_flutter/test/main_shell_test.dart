import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/glass_surface.dart';

void main() {
  testWidgets('MainShell keeps the viewport as the full-screen base layer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_testApp(_shell()));

    expect(find.byKey(const ValueKey('top_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace_dock')), findsOneWidget);
    expect(find.byKey(const ValueKey('property_dock')), findsOneWidget);
    expect(find.byKey(const ValueKey('center_viewport_panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('status_strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('telemetry_status_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('left_project_drawer')), findsNothing);
    expect(find.byKey(const ValueKey('right_property_drawer')), findsNothing);

    expect(find.text('GeoScatter 3D'), findsOneWidget);
    expect(find.text('点云工作台'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'workspace dock opens contextual drawers without resizing viewport',
    (tester) async {
      tester.view.physicalSize = const Size(1668, 944);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_testApp(_shell()));
      final center = find.byKey(const ValueKey('center_viewport_panel'));
      final initialSize = tester.getSize(center);

      await tester.tap(find.byKey(const ValueKey('dock_project')));
      await tester.pump();
      expect(find.byKey(const ValueKey('left_project_drawer')), findsOneWidget);
      expect(_panelText('left_project_drawer', '项目资源'), findsOneWidget);
      expect(tester.getSize(center), initialSize);

      await tester.tap(find.byKey(const ValueKey('dock_data')));
      await tester.pump();
      expect(_panelText('left_project_drawer', '数据图层'), findsOneWidget);
      expect(_panelText('left_project_drawer', '项目资源'), findsNothing);

      await tester.tap(find.byTooltip('关闭面板'));
      await tester.pump();
      expect(find.byKey(const ValueKey('left_project_drawer')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('property dock opens the contextual property drawer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_testApp(_shell()));

    await tester.tap(find.byKey(const ValueKey('dock_properties')));
    await tester.pump();
    expect(find.byKey(const ValueKey('right_property_drawer')), findsOneWidget);
    expect(_panelText('right_property_drawer', '属性检查器'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dock_layers')));
    await tester.pump();
    expect(_panelText('right_property_drawer', '图层控制'), findsOneWidget);
    expect(_panelText('right_property_drawer', '属性检查器'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collapsed status strip keeps telemetry and viewport size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_testApp(_shell()));
    final center = find.byKey(const ValueKey('center_viewport_panel'));
    final initialSize = tester.getSize(center);

    await tester.tap(find.byKey(const ValueKey('toggle_status_strip')));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('status_strip_collapsed')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('telemetry_status_bar')), findsOneWidget);
    expect(find.textContaining('FPS'), findsOneWidget);
    expect(tester.getSize(center), initialSize);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drawers and telemetry remain overflow-free at 200% text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _testApp(
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: MainShell(viewport: SizedBox.expand()),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('dock_project')));
    await tester.pump();
    expect(find.byKey(const ValueKey('left_project_drawer')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('toggle_status_strip')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('status_strip_collapsed')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact layouts fold side docks into the bottom dock', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_testApp(_shell()));

    // 宽度低于水位：左右 dock 合并成底部单条，还带一个溢出入口。
    expect(find.byKey(const ValueKey('workspace_dock')), findsOneWidget);
    expect(find.byKey(const ValueKey('property_dock')), findsNothing);
    expect(find.byKey(const ValueKey('dock_more')), findsOneWidget);
    // 高度低于水位：状态条默认折叠。
    expect(
      find.byKey(const ValueKey('status_strip_collapsed')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('center_viewport_panel')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact overflow sheet opens the right-side drawers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_testApp(_shell()));

    await tester.tap(find.byKey(const ValueKey('dock_more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compact_tool_sheet')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sheet_layers')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compact_tool_sheet')), findsNothing);
    expect(find.byKey(const ValueKey('right_property_drawer')), findsOneWidget);
    expect(_panelText('right_property_drawer', '图层控制'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone portrait stack stays inside the safe area', (
    tester,
  ) async {
    // Android arm64 竖屏（390×844 逻辑像素）。
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_testApp(_shell()));
    expect(find.byKey(const ValueKey('top_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace_dock')), findsOneWidget);
    expect(find.byKey(const ValueKey('status_strip')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('dock_project')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('left_project_drawer')), findsOneWidget);
    // 面板是底部浮层，不能顶穿顶栏。
    final panel = tester.getRect(
      find.byKey(const ValueKey('left_project_drawer')),
    );
    final topBar = tester.getRect(find.byKey(const ValueKey('top_bar')));
    expect(panel.top, greaterThanOrEqualTo(topBar.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('theme toggle flips dark and light token sets', (tester) async {
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = AppThemeController(mode: ThemeMode.dark);
    addTearDown(controller.dispose);
    await tester.pumpWidget(_testApp(_shell(), controller: controller));

    final context = tester.element(find.byType(MainShell));
    expect(context.tokens, same(AppTokens.dark));

    await tester.tap(find.byKey(const ValueKey('theme_mode_toggle')));
    await tester.pumpAndSettle();

    expect(controller.mode, ThemeMode.light);
    expect(
      tester.element(find.byType(MainShell)).tokens,
      same(AppTokens.light),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('static chrome never stacks a live backdrop blur', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1668, 944);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_testApp(_shell()));
    await tester.tap(find.byKey(const ValueKey('dock_project')));
    await tester.pumpAndSettle();

    // 静态 chrome（顶栏 / dock / 面板 / 状态条）只用模拟玻璃。
    expect(find.byType(BackdropFilter), findsNothing);
    expect(
      tester
          .widgetList<GlassSurface>(find.byType(GlassSurface))
          .every((surface) => surface.tier == GlassTier.chrome),
      isTrue,
    );
    expect(AppTokens.dark.glass.blur.chromeSigma, 0);
    expect(AppTokens.light.glass.blur.chromeSigma, 0);
  });
}

Widget _shell() => const MainShell(viewport: SizedBox.expand());

/// 面板标题在顶栏也会出现，断言必须限定在面板内部。
Finder _panelText(String panelKey, String text) => find.descendant(
  of: find.byKey(ValueKey(panelKey)),
  matching: find.text(text),
);

Widget _testApp(Widget home, {AppThemeController? controller}) {
  final scope = controller ?? AppThemeController(mode: ThemeMode.dark);
  final app = ListenableBuilder(
    listenable: scope,
    builder: (context, child) => MaterialApp(
      theme: buildAppTheme(AppTokens.light, Brightness.light),
      darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
      themeMode: scope.mode,
      home: home,
    ),
  );
  return AppThemeScope(controller: scope, child: app);
}
