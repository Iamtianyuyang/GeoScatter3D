import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/analysis_panel.dart';
import 'package:ui_flutter/src/widgets/inspector_kit.dart';

import 'support/fake_viewport.dart';
import 'support/native_like.dart';

/// 分析域面板测试：命中 / 未命中 / 失败三态必须显示得各不相同，
/// 区域统计的字段名与单位要跟原生返回对得上。
void main() {
  Future<FakeViewport> pumpPanel(
    WidgetTester tester, {
    ActionOutcome? Function(String, Map<String, Object?>)? handler,
    bool ready = true,
  }) async {
    tester.view.physicalSize = const Size(900, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeViewport(ready: ready, handler: handler ?? nativeLike);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppTokens.dark]),
        home: Scaffold(
          body: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: AnalysisPanel(service: service),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  testWidgets('没点过时是空态占位，不显示 0 坐标', (tester) async {
    await pumpPanel(tester);

    expect(find.text('点视口选取'), findsOneWidget);
    expect(find.byKey(const ValueKey('pick_hit')), findsNothing);
    expect(find.byKey(const ValueKey('pick_miss')), findsNothing);
    expect(find.byType(InlineError), findsNothing);
    expect(find.text('—'), findsWidgets);
  });

  testWidgets('命中后显示 X/Y/Z 与 Value（原生回读的四元组）', (tester) async {
    final service = await pumpPanel(tester);
    service.pickAt(const ui.Offset(120, 80), pixelRatio: 1);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pick_hit')), findsOneWidget);
    expect(find.text('已命中'), findsOneWidget);
    for (final number in ['1.500', '-2.250', '310.000']) {
      expect(find.text(number), findsOneWidget);
    }
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.text('0.750'), findsOneWidget, reason: 'value 来自 point[3]');
    expect(find.textContaining('屏幕位置'), findsOneWidget);
    expect(find.byType(InlineError), findsNothing);
  });

  testWidgets('未命中显示"未命中"文案，不当成错误也不留旧坐标', (tester) async {
    final service = await pumpPanel(
      tester,
      handler: (action, params) => action == 'pick.point'
          ? const ActionOutcome(
              ok: true,
              state: <String, Object?>{'hit': false, 'point': null},
            )
          : nativeLike(action, params),
    );
    service.pickAt(const ui.Offset(10, 10), pixelRatio: 1);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pick_miss')), findsOneWidget);
    expect(find.textContaining('请放大点云或靠近散点再试'), findsOneWidget);
    expect(find.text('未命中'), findsOneWidget);
    expect(find.byType(InlineError), findsNothing, reason: '未命中不是失败');
    expect(find.byKey(const ValueKey('pick_hit')), findsNothing);
  });

  testWidgets('查询失败：显示原生原因（与未命中区分开）', (tester) async {
    final service = await pumpPanel(
      tester,
      handler: (action, params) => action == 'pick.point'
          ? const ActionOutcome(
              ok: false,
              code: 'rejected',
              message: 'pick: no dataset',
            )
          : nativeLike(action, params),
    );
    service.pickAt(const ui.Offset(10, 10), pixelRatio: 1);
    await tester.pumpAndSettle();

    expect(find.text('查询失败'), findsOneWidget);
    expect(find.textContaining('pick: no dataset'), findsOneWidget);
    expect(find.byKey(const ValueKey('pick_miss')), findsNothing);
  });

  testWidgets('区域统计：世界 XY 四界原样下发，回读逐字段显示', (tester) async {
    final service = await pumpPanel(tester);

    await tester.enterText(find.byKey(const ValueKey('region_min X')), '-5');
    await tester.enterText(find.byKey(const ValueKey('region_max X')), '5');
    await tester.enterText(find.byKey(const ValueKey('region_min Y')), '0');
    await tester.enterText(find.byKey(const ValueKey('region_max Y')), '10');
    await tester.tap(find.byKey(const ValueKey('btn_统计该区域')));
    await tester.pumpAndSettle();

    final call = service.calls.last;
    expect(call.action, 'measure.region_stats');
    expect(call.params, <String, Object?>{
      'min_x': -5.0,
      'max_x': 5.0,
      'min_y': 0.0,
      'max_y': 10.0,
    });
    expect(find.text('1,234'), findsOneWidget, reason: 'count');
    expect(find.text('42.50'), findsOneWidget, reason: 'mean');
    expect(find.text('1.00 / 99.00'), findsOneWidget, reason: 'min / max');
    expect(find.text('12.25'), findsWidgets, reason: 'std_dev');
    expect(find.textContaining('X -5.00~5.00'), findsOneWidget, reason: '回显范围');
    expect(find.byKey(const ValueKey('histogram')), findsOneWidget);
    // 5 档直方图：柱体数量必须等于原生返回的档数。
    expect(service.regionStats?.histogram, <int>[10, 120, 604, 400, 100]);
    expect(find.text('直方图（5 档）'), findsOneWidget);
  });

  testWidgets('非法输入：非数字与倒置区间都不下发，并给出原因', (tester) async {
    final service = await pumpPanel(tester);

    await tester.enterText(find.byKey(const ValueKey('region_min X')), 'abc');
    await tester.enterText(find.byKey(const ValueKey('region_max X')), '5');
    await tester.enterText(find.byKey(const ValueKey('region_min Y')), '0');
    await tester.enterText(find.byKey(const ValueKey('region_max Y')), '10');
    await tester.tap(find.byKey(const ValueKey('btn_统计该区域')));
    await tester.pumpAndSettle();
    expect(find.textContaining('必须是有限数字'), findsOneWidget);
    expect(
      service.calls.where((c) => c.action == 'measure.region_stats'),
      isEmpty,
    );

    await tester.enterText(find.byKey(const ValueKey('region_min X')), '9');
    await tester.enterText(find.byKey(const ValueKey('region_max X')), '1');
    await tester.tap(find.byKey(const ValueKey('btn_统计该区域')));
    await tester.pumpAndSettle();
    expect(find.textContaining('下界不能大于上界'), findsOneWidget);
    expect(
      service.calls.where((c) => c.action == 'measure.region_stats'),
      isEmpty,
      reason: '前端拦下明显倒置的区间，不去让引擎猜',
    );
  });

  testWidgets('区域内 0 个点是空结果，不是错误', (tester) async {
    await pumpPanel(
      tester,
      handler: (action, params) => action == 'measure.region_stats'
          ? const ActionOutcome(
              ok: true,
              state: <String, Object?>{
                'source': 'fixture',
                'count': 0,
                'mean': null,
                'min': null,
                'max': null,
                'std_dev': null,
                'histogram': <Object?>[0, 0, 0, 0, 0],
              },
            )
          : nativeLike(action, params),
    ).then((service) async {
      await tester.enterText(find.byKey(const ValueKey('region_min X')), '0');
      await tester.enterText(find.byKey(const ValueKey('region_max X')), '1');
      await tester.enterText(find.byKey(const ValueKey('region_min Y')), '0');
      await tester.enterText(find.byKey(const ValueKey('region_max Y')), '1');
      await tester.tap(find.byKey(const ValueKey('btn_统计该区域')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('region_empty')), findsOneWidget);
      expect(find.byType(InlineError), findsNothing);
      expect(find.text('0'), findsWidgets, reason: 'count=0 是真值');
      expect(find.text('—'), findsWidgets, reason: 'mean/min/max 无定义用占位');
    });
  });

  testWidgets('面板文案必须说明统计作用于世界 XY，而不是屏幕框选', (tester) async {
    await pumpPanel(tester);
    expect(find.textContaining('按原始 X、Y 坐标'), findsOneWidget);
    expect(find.textContaining('范围内全部点的属性值'), findsOneWidget);
  });

  testWidgets('点和直线的边界可相等，保留坐标精度', (tester) async {
    final service = await pumpPanel(tester);
    for (final key in ['min X', 'max X', 'min Y', 'max Y']) {
      await tester.enterText(
        find.byKey(ValueKey('region_$key')),
        '12345678.125',
      );
    }
    await tester.tap(find.byKey(const ValueKey('btn_统计该区域')));
    await tester.pumpAndSettle();
    final query = service.calls.singleWhere(
      (c) => c.action == 'measure.region_stats',
    );
    expect(query.params.values, everyElement(12345678.125));
  });

  testWidgets('引擎未就绪：统计按钮禁用，不产生动作', (tester) async {
    final service = await pumpPanel(tester, ready: false);
    await tester.tap(
      find.byKey(const ValueKey('btn_统计该区域')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(
      service.calls.where((c) => c.action == 'measure.region_stats'),
      isEmpty,
    );
  });
}
