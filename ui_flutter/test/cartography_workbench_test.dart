import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

import 'support/app_fonts.dart';
import 'support/fake_viewport.dart';
import 'support/native_like.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

Future<FakeViewport> _mount(
  WidgetTester tester,
  Size size,
  TargetPlatform platform, {
  bool canvas = false,
  double scale = 1,
  double density = 1,
  bool empty = false,
  bool light = false,
}) async {
  tester.view.devicePixelRatio = density;
  tester.view.physicalSize = size * density;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final service = FakeViewport(
    handler: nativeLike,
    diagnosticsSnapshot: empty ? const {'has_dataset': false} : null,
  )..presentScale = density;
  addTearDown(service.dispose);
  final theme = light
      ? buildAppTheme(AppTokens.light, Brightness.light)
      : buildAppTheme(AppTokens.dark, Brightness.dark);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme.copyWith(platform: platform),
      home: MainShell(
        service: service,
        viewport: canvas ? null : const SizedBox.expand(),
      ),
    ),
  );
  await tester.pump();
  return service;
}

Future<void> _tap(WidgetTester tester, String id) async {
  final key = _key(id);
  await tester.ensureVisible(key);
  await tester.pumpAndSettle();
  expect(key.hitTestable(), findsOneWidget, reason: id);
  await tester.tap(key);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  for (final (size, scale) in [
    (const Size(1264, 681), 1.0),
    (const Size(800, 600), 2.0),
  ]) {
    testWidgets('Windows $size 在右栏连续选择首尾色表、切换到当前文件', (tester) async {
      final service = await _mount(
        tester,
        size,
        TargetPlatform.windows,
        scale: scale,
      );
      await _tap(tester, 'rail_appearance');
      for (final index in [0, 9]) {
        await _tap(tester, 'swatch_toggle');
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(PopupMenuItem<int>), findsNWidgets(10));
        await _tap(tester, 'swatch_option_$index');
        expect(service.calls.last.action, 'render.set_colormap_index');
        expect(service.calls.last.params['index'], index);
        expect(find.byType(PopupMenuItem<int>), findsNothing);
      }
      await _tap(tester, 'dataset_menu');
      expect(find.text('数据与导出'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final light in [false, true]) {
    testWidgets('手机空画布上直接打开本地点云，浅色模式 $light', (tester) async {
      final service = await _mount(
        tester,
        const Size(320, 568),
        TargetPlatform.android,
        canvas: true,
        light: light,
        empty: true,
        scale: 2,
      );
      service.openPath = 'C:/data/地形.csv';
      expect(_key('axis_gizmo'), findsNothing);
      expect(_key('viewport_legend'), findsNothing);
      expect(
        tester.getSize(_key('empty_open')).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(_key('empty_open'));
      await tester.pump();
      expect(
        service.calls
            .singleWhere((c) => c.action == 'dataset.load')
            .params['path'],
        service.openPath,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('手机上设置统计范围与筛选着色区间有独立的标题和触控范围', (tester) async {
    await _mount(tester, const Size(360, 740), TargetPlatform.android);
    await _tap(tester, 'nav_appearance');
    expect(find.text('数值筛选与背景色'), findsOneWidget);
    expect(
      tester.getSize(_key('advanced_toggle')).height,
      greaterThanOrEqualTo(48),
    );
    await _tap(tester, 'nav_analysis');
    expect(find.text('数值筛选与背景色'), findsNothing);
    expect(find.text('设置统计范围'), findsOneWidget);
    expect(
      tester.getSize(_key('region_toggle')).height,
      greaterThanOrEqualTo(48),
    );
    await _tap(tester, 'region_toggle');
    expect(find.text('收起统计范围'), findsOneWidget);
    expect(_key('region_min X'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('图例按原始端点排版，窄幅数据不丢失高程差', (tester) async {
    final service = await _mount(
      tester,
      const Size(1280, 720),
      TargetPlatform.windows,
    );
    Future<void> range(num min, num max) async {
      service.switchScene({
        'has_dataset': true,
        'render': {'colormap_index': 9, 'color_min': min, 'color_max': max},
      });
      await tester.pumpAndSettle();
    }

    await range(-10, 30);
    final legend = _key('viewport_legend');
    expect(
      tester.getCenter(find.text('10')).dx,
      closeTo(tester.getCenter(legend).dx, .5),
    );
    await range(22.00001, 22.00002);
    expect(find.text('22.00001'), findsOneWidget);
    expect(find.text('22.00002'), findsOneWidget);
    await range(5, 5);
    expect(find.text('5'), findsOneWidget);
    await range(6, 4);
    expect(legend, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('放大字体时手机选点保留完整读数，清除后恢复方向控件', (tester) async {
    final service = await _mount(
      tester,
      const Size(320, 700),
      TargetPlatform.android,
      scale: 2,
    );
    expect(_key('axis_gizmo'), findsOneWidget);
    service.pickAt(const Offset(140, 245), pixelRatio: 1);
    await tester.pumpAndSettle();
    expect(_key('axis_gizmo'), findsNothing);
    expect(find.text('高程  310'), findsOneWidget);
    expect(find.text('属性值  0.75'), findsOneWidget);
    await _tap(tester, 'pick_clear');
    expect(_key('axis_gizmo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (size, nav) in [
    (const Size(1200, 768), 'rail'),
    (const Size(411, 890), 'nav'),
  ]) {
    testWidgets('Android $size 数值框在上下边缘均可点按，文字居中', (tester) async {
      await _mount(tester, size, TargetPlatform.android);
      Future<void> verifyField(String id) async {
        final field = _key(id);
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        final rect = tester.getRect(field);
        expect(rect.height, greaterThanOrEqualTo(48), reason: id);
        final editable = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        final focus = tester.widget<EditableText>(editable).focusNode;
        expect(
          tester.getCenter(editable).dy,
          closeTo(rect.center.dy, 1.5),
          reason: id,
        );
        for (final dy in [rect.top + 2, rect.bottom - 2]) {
          focus.unfocus();
          await tester.pumpAndSettle();
          expect(focus.hasFocus, isFalse);
          await tester.tapAt(Offset(rect.center.dx, dy));
          await tester.pumpAndSettle();
          expect(focus.hasFocus, isTrue, reason: '$id / $dy');
        }
        focus.unfocus();
        await tester.pumpAndSettle();
      }

      await _tap(tester, '${nav}_analysis');
      if (nav == 'nav') await _tap(tester, 'region_toggle');
      for (final bound in ['min X', 'max X', 'min Y', 'max Y']) {
        await verifyField('region_$bound');
      }
      await _tap(tester, '${nav}_data');
      await verifyField('budget_field');
      await _tap(tester, '${nav}_appearance');
      await _tap(tester, 'advanced_toggle');
      await verifyField('clip_field_下界');
      await verifyField('clip_field_上界');
      expect(tester.takeException(), isNull);
    });
  }

  for (final (size, nav) in [
    (const Size(320, 568), 'nav'),
    (const Size(411, 890), 'nav'),
    (const Size(568, 320), 'rail'),
    (const Size(844, 390), 'rail'),
    (const Size(800, 600), 'rail'),
  ]) {
    testWidgets('$size 展开显示时色阶范围仍在首屏，范围来自实际数据', (tester) async {
      final service = await _mount(
        tester,
        size,
        size.width == 800 ? TargetPlatform.windows : TargetPlatform.android,
      );
      service.switchScene(const {
        'has_dataset': true,
        'render': {
          'color_min': -1.1651,
          'color_max': 10.40798,
          'colormap_index': 9,
          'color_source': 0,
        },
      });
      await tester.pumpAndSettle();
      await _tap(tester, '${nav}_appearance');
      final limits = _key('panel_color_limits');
      expect(limits, findsOneWidget);
      final inspector = tester.getRect(_key('inspector_scroll'));
      expect(
        tester.getRect(limits).bottom,
        lessThanOrEqualTo(inspector.bottom + .01),
      );
      expect(find.text('最小  -1.165', findRichText: true), findsOneWidget);
      expect(find.text('最大  10.408', findRichText: true), findsOneWidget);
      service.diagnosticsSnapshot = const {
        'has_dataset': true,
        'render': {
          'color_min': 22.00001,
          'color_max': 22.00002,
          'colormap_index': 9,
          'color_source': 1,
        },
      };
      await _tap(tester, 'segment_属性值');
      expect(find.text('最小  22.00001', findRichText: true), findsOneWidget);
      expect(find.text('最大  22.00002', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  // 真实手势命中分派。检查器挤压空间时，纹理不重建，拾取坐标要还原成原生像素。
  for (final (size, nav, density) in [
    (const Size(1280, 720), 'rail', 1.0),
    (const Size(800, 600), 'rail', 1.5),
    (const Size(568, 320), 'rail', 2.0),
    (const Size(844, 390), 'rail', 2.0),
    (const Size(411, 890), 'nav', 2.625),
    (const Size(320, 568), 'nav', 2.0),
  ]) {
    testWidgets('$size 检查器展开后画面中心和偏移点的拾取坐标准确', (tester) async {
      final service = await _mount(
        tester,
        size,
        density == 1 ? TargetPlatform.windows : TargetPlatform.android,
        canvas: true,
        density: density,
      );
      final gesture = _key('viewport_gestures');
      final full = tester.getSize(gesture);
      await tester.tap(_key('${nav}_appearance'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.getSize(gesture), full);
      final panel = tester.getRect(_key('inspector_panel'));
      final status = find.byWidgetPredicate(
        (w) =>
            w.key == const ValueKey('status_strip') ||
            w.key == const ValueKey('status_strip_collapsed'),
      );
      final frame = Rect.fromLTRB(
        nav == 'nav' ? 0 : tester.getRect(_key('workspace_dock')).right,
        tester.getRect(_key('top_bar')).bottom,
        nav == 'nav' ? size.width : panel.left,
        nav == 'nav' ? panel.top : tester.getRect(status).top,
      );
      expect(frame.height, greaterThan(100));
      expect(frame.width, greaterThan(170));
      final image = tester.getRect(gesture);
      final scale = image.width / full.width;
      expect(image.center.dx, closeTo(frame.center.dx, .1));
      expect(image.center.dy, closeTo(frame.center.dy, .1));
      for (final delta in [Offset.zero, const Offset(32, 24)]) {
        final position = frame.center + delta;
        await tester.tapAt(position);
        await tester.pump(const Duration(milliseconds: 150));
        final original = full.center(Offset.zero) + delta / scale;
        final actual = service.lastPickPx!;
        expect(actual.$1, closeTo(original.dx * density, .1));
        expect(actual.$2, closeTo(original.dy * density, .1));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
