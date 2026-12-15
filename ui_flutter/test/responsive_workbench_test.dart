import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/shell_chrome.dart';

import 'support/app_fonts.dart';
import 'support/fake_viewport.dart';
import 'support/native_like.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

Future<FakeViewport> _mount(
  WidgetTester tester,
  Size size, {
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final controller = AppThemeController(mode: ThemeMode.dark);
  addTearDown(controller.dispose);
  final service = FakeViewport(
    datasetLabelText: '珠江三角洲沿岸地形 · 实地观测 2025 第 2 批.csv',
    handler: nativeLike,
    diagnosticsSnapshot: const {
      'has_dataset': true,
      'bounds': {
        'min_x': 12345678.125,
        'max_x': 12345679.125,
        'min_y': -6543210.25,
        'max_y': -6543200.25,
      },
      'render': {
        'point_size': 1.5,
        'colormap_index': 6,
        'point_shape': 1,
        'color_source': 0,
        'color_min': -10000.125,
        'color_max': 123456.25,
        'value_clip_enabled': false,
      },
    },
  );
  addTearDown(service.dispose);
  await tester.pumpWidget(
    AppThemeScope(
      controller: controller,
      child: MaterialApp(
        theme: buildAppTheme(AppTokens.dark, Brightness.dark),
        home: MainShell(service: service, viewport: const SizedBox.expand()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return service;
}

Future<void> _tap(WidgetTester tester, String name) async {
  final target = _key(name);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  testWidgets('手机色标按钮反映实际可见性，收起面板后保留用户选择', (tester) async {
    final service = await _mount(tester, const Size(411, 890));
    void check({required bool enabled, required bool visible}) {
      final button = tester.widget<ToolButton>(_key('toggle_status_strip'));
      expect(button.onPressed != null, enabled);
      expect(button.selected, visible);
      expect(_key('viewport_legend'), visible ? findsOneWidget : findsNothing);
      expect(
        button.tooltip,
        !enabled
            ? '当前视图不显示色标'
            : visible
            ? '隐藏色标'
            : '显示色标',
      );
    }

    check(enabled: true, visible: true);
    for (final panel in [
      'nav_appearance',
      'nav_analysis',
      'nav_data',
      'camera_diagnostics',
    ]) {
      await _tap(tester, panel);
      check(enabled: false, visible: false);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      check(enabled: true, visible: true);
    }
    await _tap(tester, 'toggle_status_strip');
    check(enabled: true, visible: false);
    await _tap(tester, 'nav_analysis');
    check(enabled: false, visible: false);
    await _tap(tester, 'inspector_close');
    check(enabled: true, visible: false);
    await _tap(tester, 'toggle_status_strip');
    service.pickAt(const Offset(155, 250), pixelRatio: 1);
    await tester.pumpAndSettle();
    check(enabled: true, visible: true);
    final snapshot = service.diagnostics;
    service.switchScene({
      ...snapshot,
      'render': {'color_min': double.nan, 'color_max': 2, 'colormap_index': 3},
    });
    await tester.pumpAndSettle();
    check(enabled: false, visible: false);
    service.switchScene(snapshot);
    await tester.pumpAndSettle();
    check(enabled: true, visible: true);
    service.switchScene({...snapshot, 'has_dataset': false});
    await tester.pumpAndSettle();
    check(enabled: false, visible: false);
  });

  for (final (size, nav) in [
    (const Size(320, 640), 'nav'),
    (const Size(411, 890), 'nav'),
    (const Size(568, 320), 'rail'),
    (const Size(640, 360), 'rail'),
    (const Size(844, 390), 'rail'),
    (const Size(1024, 768), 'rail'),
  ]) {
    testWidgets('$size 大字体下三域可打开，返回只关闭当前面板', (tester) async {
      await _mount(tester, size, scale: 2);
      for (final name in ['data', 'appearance', 'analysis']) {
        await _tap(tester, '${nav}_$name');
        expect(_key('inspector_panel'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_key('inspector_panel'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('重新打开同名文件时统计表单改用新数据的坐标范围', (tester) async {
    final service = await _mount(tester, const Size(1200, 800));
    await _tap(tester, 'rail_analysis');
    final field = _key('region_min X');
    await tester.ensureVisible(field);
    await tester.enterText(field, '12345678.625');
    service.switchScene({
      ...service.diagnostics,
      'bounds': {'min_x': 0.25, 'max_x': 4.25, 'min_y': 1, 'max_y': 5},
    });
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, '0.25');
    expect(tester.takeException(), isNull);
  });

  testWidgets('分析导出仅在有有效读数时出现，取消和保存都保留选中点', (tester) async {
    final service = await _mount(tester, const Size(320, 640), scale: 2);
    await _tap(tester, 'nav_analysis');
    expect(_key('btn_导出分析 CSV'), findsNothing);
    service.pickAt(const Offset(150, 200), pixelRatio: 1);
    await tester.pumpAndSettle();
    await _tap(tester, 'btn_导出分析 CSV');
    expect(service.analysisExports, 1);
    expect(find.text('分析 CSV 已保存'), findsNothing);
    service.savePath = '读数.csv';
    await _tap(tester, 'btn_导出分析 CSV');
    expect(service.analysisExports, 2);
    expect(find.text('分析 CSV 已保存'), findsOneWidget);
    expect(service.pickedPoint?.hit, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('拾取浮层能清除和进入详情，弹出软键盘不中断大坐标编辑', (tester) async {
    final service = await _mount(tester, const Size(360, 740));
    expect(_key('viewport_legend'), findsOneWidget);
    service.pickAt(const Offset(155, 250), pixelRatio: 1);
    await tester.pumpAndSettle();
    await _tap(tester, 'pick_clear');
    expect(service.pickedPoint, isNull);
    expect(_key('selection_readout'), findsNothing);
    service.pickAt(const Offset(155, 250), pixelRatio: 1);
    await tester.pumpAndSettle();
    await _tap(tester, 'pick_details');
    expect(_key('pick_hit'), findsOneWidget);
    await _tap(tester, 'region_toggle');
    final field = _key('region_min X');
    await _tap(tester, 'region_min X');
    final original = tester.widget<TextField>(field).controller!;
    expect(original.text, '12345678.125');
    await tester.enterText(field, '12345678.375');
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller, same(original));
    expect(original.text, '12345678.375');
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(401));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await _tap(tester, 'btn_统计该区域');
    expect(service.calls.last.params['min_x'], 12345678.375);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 快捷键能按域切换、退出并打开本地文件', (tester) async {
    final service = await _mount(tester, const Size(1280, 768));
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await ctrl(LogicalKeyboardKey.digit2);
    expect(_key('segment_属性值'), findsOneWidget);
    await ctrl(LogicalKeyboardKey.digit3);
    expect(_key('region_min X'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_key('inspector_panel'), findsNothing);
    service.openPath = 'C:/tmp/实测.csv';
    await ctrl(LogicalKeyboardKey.keyO);
    expect(
      service.calls
          .singleWhere((call) => call.action == 'dataset.load')
          .params['path'],
      service.openPath,
    );
  });
}
