import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/appearance_panel.dart';

import 'support/fake_viewport.dart';
import 'support/native_like.dart';

/// 显示域面板的接线测试：每个控件都要走完 UI → 动作 → 原生回读 → UI。
///
/// `support/native_like.dart` 是"照原生语义行事"的替身（越界拒绝、成功回读
/// 同名状态键），真机的等价断言在 `engine_test.dart` 的 E2E 用例里。

/// 弹层里的第 N 项可能没在首屏（10 张色表 + 色条样本行）。先滚到可见再点。
Future<void> _openSwatch(WidgetTester tester, int index) async {
  final option = find.byKey(ValueKey('swatch_option_$index'));
  final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final list = find
      .descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      )
      .first;
  for (var attempt = 0; attempt < 12; attempt++) {
    if (option.evaluate().isNotEmpty) {
      final rect = tester.getRect(option);
      if (rect.top >= 0 && rect.bottom <= screen) break;
    }
    await tester.drag(list, const Offset(0, -140));
    await tester.pumpAndSettle();
  }
  expect(option, findsOneWidget, reason: '色表 $index 无法滚到可见');
  await tester.tap(option);
  await tester.pumpAndSettle();
}

void main() {
  Future<FakeViewport> pumpPanel(
    WidgetTester tester, {
    Map<String, Object?>? render,
    ActionOutcome? Function(String action, Map<String, Object?> params)?
    handler,
  }) async {
    tester.view.physicalSize = const Size(900, 1700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeViewport(
      handler: handler ?? nativeLike,
      diagnosticsSnapshot: <String, Object?>{
        'has_dataset': true,
        'render':
            render ??
            <String, Object?>{
              'point_size': 1.5,
              'colormap_index': 6,
              'point_shape': 1,
              'value_clip_enabled': false,
              'value_clip_min': 0.0,
              'value_clip_max': 100.0,
            },
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppTokens.dark]),
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: AppearancePanel(service: service),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  testWidgets('初始显示值来自原生诊断快照，不是前端猜的', (tester) async {
    await pumpPanel(tester);

    expect(find.text('1.5 px'), findsOneWidget, reason: '点大小回读值');
    expect(find.text('圆形'), findsOneWidget, reason: '形状索引 1 的名称');
    expect(find.text('Turbo 色表'), findsOneWidget);
    expect(find.text('索引 6'), findsOneWidget);
    expect(
      find.text('未回读'),
      findsWidgets,
      reason: '引擎诊断没有 height_mult：值位要写"未回读"，不能给占位符之外的假读数',
    );
    expect(find.text('1.00 ×'), findsNothing);
  });

  testWidgets('点大小：拖动只改草稿，松手提交末值并采用回读', (tester) async {
    final service = await pumpPanel(tester);
    final slider = find.byKey(const ValueKey('slider_点大小'));

    // 按住拖：中途只更新草稿；抬手才算"末值提交"。
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(service.calls, isEmpty, reason: '拖动过程中不许逐个像素打动作');
    expect(find.textContaining('（草稿）'), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(service.calls, hasLength(1));
    expect(service.calls.single.action, 'render.set_point_size');
    final size = service.calls.single.params['size']! as double;
    expect(size, greaterThan(1.5));
    expect(find.text('${size.toStringAsFixed(1)} px'), findsOneWidget);
    expect(find.textContaining('草稿'), findsNothing);
  });

  testWidgets('点形状：段选择落到索引 0/2/3', (tester) async {
    final service = await pumpPanel(tester);

    for (final label in const ['方形', '菱形', '三角']) {
      await tester.tap(find.byKey(ValueKey('segment_$label')));
      await tester.pumpAndSettle();
    }
    expect(service.calls.map((call) => call.params['shape']).toList(), <int>[
      0,
      2,
      3,
    ]);
    expect(
      service.calls.every((c) => c.action == 'render.set_point_shape'),
      isTrue,
    );
  });

  testWidgets('色表：0、8、9 都是合法索引，选择后回读驱动显示', (tester) async {
    final service = await pumpPanel(tester);

    for (final entry in const <String, int>{
      'Geo': 0,
      'Rainbow256': 8,
      '地形':9,
    }.entries) {
      await tester.tap(find.byKey(const ValueKey('swatch_toggle')));
      await tester.pumpAndSettle();
      await _openSwatch(tester, entry.value);

      expect(service.calls.last.action, 'render.set_colormap_index');
      expect(service.calls.last.params['index'], entry.value);
      expect(find.text('索引 ${entry.value}'), findsOneWidget);
      expect(find.text('${entry.key} 色表'), findsOneWidget);
    }
  });

  testWidgets('色表越界被原生拒绝：界面不夹取、不崩、保留旧名', (tester) async {
    final service = await pumpPanel(
      tester,
      handler: (action, params) => action == 'render.set_colormap_index'
          ? const ActionOutcome(
              ok: false,
              code: 'invalid_params',
              message: 'render.set_colormap_index: index 10 out of range',
            )
          : nativeLike(action, params),
    );
    await tester.tap(find.byKey(const ValueKey('swatch_toggle')));
    await tester.pumpAndSettle();
    await _openSwatch(tester, 8);

    expect(service.calls.last.params['index'], 8, reason: '前端不许偷改用户选的值');
    expect(find.textContaining('index 10 out of range'), findsOneWidget);
    expect(find.text('Turbo 色表'), findsOneWidget, reason: '失败后仍显示旧权威值');
  });

  testWidgets('高程夸张：提交后显示回读的 height_mult', (tester) async {
    final service = await pumpPanel(tester);
    await tester.drag(
      find.byKey(const ValueKey('slider_高程夸张')),
      const Offset(40, 0),
    );
    await tester.pumpAndSettle();

    expect(service.calls.last.action, 'render.set_height_exaggeration');
    final mult = service.calls.last.params['mult']! as double;
    expect(find.text('${mult.toStringAsFixed(2)} ×'), findsOneWidget);
  });

  testWidgets('数值裁切：bool 与上下界一起下发，回读驱动角标', (tester) async {
    final service = await pumpPanel(tester);

    await tester.tap(find.byKey(const ValueKey('advanced_toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('clip_enabled_switch')));
    await tester.pumpAndSettle();
    final toggled = service.calls.firstWhere(
      (call) => call.action == 'render.set_value_clip',
    );
    expect(toggled.params['enabled'], isTrue, reason: 'bool 参数必须原样下发');

    await tester.enterText(find.byKey(const ValueKey('clip_field_下界')), '12.5');
    await tester.enterText(find.byKey(const ValueKey('clip_field_上界')), '88');
    await tester.tap(find.byKey(const ValueKey('btn_应用')));
    await tester.pumpAndSettle();

    final applied = service.calls.last;
    expect(applied.params['min'], 12.5);
    expect(applied.params['max'], 88.0);
    expect(find.text('裁切中'), findsOneWidget);
    expect(find.text('12.50'), findsOneWidget);
    expect(find.text('88.00'), findsOneWidget);
  });

  testWidgets('裁切上下界非数字：明确报错且不下发', (tester) async {
    final service = await pumpPanel(tester);
    await tester.tap(find.byKey(const ValueKey('advanced_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('clip_field_下界')), 'abc');
    await tester.tap(find.byKey(const ValueKey('btn_应用')));
    await tester.pumpAndSettle();

    expect(find.textContaining('上下界必须是有限数字'), findsOneWidget);
    expect(
      service.calls.where((c) => c.action == 'render.set_value_clip'),
      isEmpty,
      reason: '前端不许把非法输入悄悄改成 0 再下发',
    );
  });

  testWidgets('背景色：提交后显示原生回读的 RGBA，不显示前端预设名', (tester) async {
    final service = await pumpPanel(tester);
    await tester.tap(find.byKey(const ValueKey('advanced_toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('background_深场')));
    await tester.pumpAndSettle();

    final call = service.calls.last;
    expect(call.action, 'render.set_background');
    expect(call.params['r'], 0.031);
    expect(
      find.textContaining('背景 RGB  0.03 / 0.07 / 0.12'),
      findsOneWidget,
    );
    expect(find.textContaining('不作保证'), findsNothing);
    expect(call.params['a'], 1.0);
    expect(find.textContaining('背景色失败'), findsNothing);
  });

  testWidgets('引擎未就绪：控件全部禁用，不产生任何动作', (tester) async {
    final service = FakeViewport(ready: false);
    tester.view.physicalSize = const Size(900, 1700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppTokens.dark]),
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: AppearancePanel(service: service),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 折叠状态下裁切/背景根本不在树上（也顺带保住首屏可读高度）
    expect(find.byKey(const ValueKey('clip_enabled_switch')), findsNothing);
    expect(find.byKey(const ValueKey('advanced_toggle')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('advanced_toggle')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Switch>(find.byKey(const ValueKey('clip_enabled_switch')))
          .onChanged,
      isNull,
    );

    await tester.tap(
      find.byKey(const ValueKey('segment_方形')),
      warnIfMissed: false,
    );
    await tester.tap(
      find.byKey(const ValueKey('background_深场')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(service.calls, isEmpty, reason: '未就绪时任何控件都不该发动作');
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(2));
    expect(sliders.every((slider) => slider.onChanged == null), isTrue);
  });

  testWidgets('同一句状态提示不许在一个滑标行里说两遍（D-047）', (tester) async {
    await pumpPanel(tester);
    // 高程夸张一行：角标说"未回读"，值位只能给占位符——同一句不能说两遍
    expect(find.text('未回读'), findsOneWidget);
    expect(find.text('—'), findsWidgets);
    expect(find.text('1.00 ×'), findsNothing);
  });

  testWidgets('滑标值必须单行显示（D-049）', (tester) async {
    await pumpPanel(tester);
    final value = find.text('1.5 px');
    expect(value, findsOneWidget);
    final box = tester.getSize(value);
    final line =
        AppTokens.dark.typography.metricUnit.fontSize! *
        AppTokens.dark.typography.metricUnit.height!;
    expect(
      box.height,
      lessThanOrEqualTo(line * 1.35),
      reason: '值文本高度 ${box.height}px 超过单行 ${line.toStringAsFixed(1)}px → 断行了',
    );
  });

  testWidgets('滑标端点标注必须带单位（D-051：修 8.0→8 时别把 px 一起丢了）', (tester) async {
    await pumpPanel(tester);
    expect(find.text('0.5 px'), findsOneWidget);
    expect(find.text('8 px'), findsOneWidget);
    expect(find.text('0.5'), findsNothing);
    expect(find.text('8'), findsNothing);
  });
}
