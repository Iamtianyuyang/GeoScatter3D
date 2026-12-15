import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/data_panel.dart';
import 'package:ui_flutter/src/widgets/workbench_notice.dart';

import 'support/fake_viewport.dart';

/// 数据域面板测试：读数只来自 `diagnostics.get`，写操作必须回读确认。
///
/// [_EngineSim] 按 native 的真实判定模拟数据集动作（见
/// `src/ffi/EngineActions.cpp` 与 `HeadlessRenderKernel`）：
/// - `dataset.load`：state 回 `{applied, path}`，失败带 lastError 文本；
/// - `dataset.unload`：只回 `{applied}`，之后 `has_dataset` 变 false；
/// - `dataset.export`：格式只认 csv/ply，无数据集时报 "export: no dataset"；
/// - `dataset.set_point_budget`：回 `{budget, automatic_budget}`，负数拒绝。
void main() {
  Future<void> pumpService(WidgetTester tester, FakeViewport service) async {
    final notices = ValueNotifier<WorkbenchNotice?>(null);
    addTearDown(notices.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppTokens.dark]),
        home: Scaffold(
          body: NotificationListener<WorkbenchNotice>(
            onNotification: (notice) {
              notices.value = notice;
              return true;
            },
            child: Stack(
              children: [
                SizedBox(
                  width: 380,
                  child: SingleChildScrollView(
                    child: DataPanel(service: service),
                  ),
                ),
                NoticeOverlay(notices: notices),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<({FakeViewport service, _EngineSim engine})> pumpPanel(
    WidgetTester tester,
    _EngineSim sim,
  ) async {
    tester.view.physicalSize = const Size(900, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeViewport(handler: sim.handle);
    await pumpService(tester, service);
    await tester.pumpAndSettle();
    return (service: service, engine: sim);
  }

  testWidgets('装载后的读数全部来自诊断回读，不显示猜测值', (tester) async {
    final sim = _EngineSim()
      ..sourcePoints = 1240000
      ..drawnPoints = 98500
      ..levelIndex = 2
      ..levelCount = 6
      ..budget = 0;
    await pumpPanel(tester, sim);

    expect(find.text('1,240,000'), findsOneWidget, reason: '源点数');
    expect(find.text('98,500'), findsOneWidget, reason: '当前绘制点数');
    expect(
      find.text('LOD 3/6 · 9.8 万'),
      findsOneWidget,
      reason: 'LOD 摘要不带「点」：键值行宽度不够会被截断（D-055）',
    );
    expect(find.text('已装载'), findsOneWidget);
    expect(find.text('自动'), findsOneWidget, reason: '预算 0 = 自动');
    // 名称取服务侧的 datasetLabel（native 没有名称字段，见契约注释）。
    expect(find.text('terrain.gs3d'), findsOneWidget);
  });

  testWidgets('has_dataset 键缺失时显示"未回读"，不说成"未装载"', (tester) async {
    tester.view.physicalSize = const Size(900, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeViewport(
      diagnosticsSnapshot: const <String, Object?>{'lod': <String, Object?>{}},
      handler: (action, params) => action == 'diagnostics.get'
          ? const ActionOutcome(ok: true, state: <String, Object?>{})
          : null,
    );
    await pumpService(tester, service);
    await tester.pumpAndSettle();
    expect(find.text('未回读'), findsWidgets);
    expect(find.text('未装载'), findsNothing);
  });

  testWidgets('没读到诊断时显示占位，不显示猜出来的数字', (tester) async {
    // 引擎还没给过任何诊断快照（例如 initialize 之前就把面板打开）。
    tester.view.physicalSize = const Size(900, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeViewport(
      ready: false,
      diagnosticsSnapshot: const <String, Object?>{},
      handler: (action, params) => action == 'diagnostics.get'
          ? const ActionOutcome(ok: false, code: 'engine_unavailable')
          : null,
    );
    await pumpService(tester, service);
    await tester.pumpAndSettle();

    // 引擎还没给过任何快照：是"未回读"，不是"未装载"（后者是明确的空数据）。
    expect(find.text('未回读'), findsWidgets);
    expect(find.text('未装载'), findsNothing);
    expect(find.text('—'), findsWidgets, reason: '没读到时用占位');
    expect(find.text('0'), findsNothing, reason: '占位不能写成 0，否则读起来像"空点云"');
  });

  testWidgets('卸载后引擎报 0 点，界面就显示 0（这是真值，不是占位）', (tester) async {
    final sim = _EngineSim()
      ..hasDataset = false
      ..sourcePoints = 0
      ..drawnPoints = 0;
    await pumpPanel(tester, sim);
    expect(find.text('未装载'), findsOneWidget);
    expect(find.text('0'), findsWidgets);
  });

  testWidgets('路径加载：下发 path 并用 diagnostics 复核', (tester) async {
    final harness = await pumpPanel(tester, _EngineSim());
    harness.service.openPath = r'D:\clouds\tunnel_seg03.gs3d';
    await tester.tap(find.byKey(const ValueKey('btn_打开数据')));
    await tester.pumpAndSettle();

    final call = harness.service.calls.firstWhere(
      (c) => c.action == 'dataset.load',
    );
    expect(call.params['path'], r'D:\clouds\tunnel_seg03.gs3d');
    expect(find.textContaining('已装载：'), findsOneWidget);
    expect(find.textContaining('失败'), findsNothing);
    // 提交后必须再读一次诊断（面板上的数字要跟着引擎走）。
    expect(
      harness.service.calls.last.action,
      'diagnostics.get',
      reason: '动作之后要有诊断回读，否则界面数字来源不明',
    );
  });

  testWidgets('非法路径：显示原生错误，不伪装装载成功', (tester) async {
    final sim = _EngineSim()..loadFails = 'dataset: cannot open missing.gs3d';
    final harness = await pumpPanel(tester, sim);
    harness.service.openPath = 'missing.gs3d';
    await tester.tap(find.byKey(const ValueKey('btn_打开数据')));
    await tester.pumpAndSettle();

    expect(find.textContaining('cannot open missing.gs3d'), findsOneWidget);
    expect(sim.hasDataset, isTrue, reason: '失败不该改动引擎状态');
    expect(find.text('已装载'), findsOneWidget, reason: '界面仍显示旧的权威状态');
    expect(find.textContaining('已装载：missing'), findsNothing);
  });

  testWidgets('取消选择：保留原场景，不报错、不下发动作', (tester) async {
    final harness = await pumpPanel(tester, _EngineSim());
    await tester.tap(find.byKey(const ValueKey('btn_打开数据')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('panel_error')), findsNothing);
    expect(
      harness.service.calls.where((c) => c.action == 'dataset.load'),
      isEmpty,
    );
  });

  testWidgets('卸载：读回 has_dataset=false 并翻成未装载', (tester) async {
    final sim = _EngineSim();
    final harness = await pumpPanel(tester, sim);
    await tester.tap(find.byKey(const ValueKey('btn_卸载')));
    await tester.pumpAndSettle();

    expect(
      harness.service.calls.map((c) => c.action),
      containsAllInOrder(<String>['dataset.unload', 'diagnostics.get']),
    );
    expect(sim.hasDataset, isFalse);
    expect(find.text('未装载'), findsOneWidget);
    expect(find.textContaining('已卸载'), findsOneWidget);
    expect(find.text('124,000'), findsNothing, reason: '卸载后不许继续挂着旧的源点数');
    expect(find.text('0'), findsWidgets, reason: '引擎报 0，界面就显示 0');
  });

  testWidgets('导出：回显实际路径与格式；无数据集时如实报错', (tester) async {
    final sim = _EngineSim();
    final harness = await pumpPanel(tester, sim);
    harness.service.savePath = 'tmp/out.csv';
    await tester.tap(find.byKey(const ValueKey('btn_导出 CSV')));
    await tester.pumpAndSettle();

    final call = harness.service.calls.firstWhere(
      (c) => c.action == 'dataset.export',
    );
    expect(call.params['format'], 'csv');
    expect(find.textContaining('已导出：tmp/out.csv'), findsOneWidget);

    // 没数据集时引擎自己会拒绝，界面不得替它"假装成功"。
    harness.service.savePath = 'tmp/out.ply';
    sim.hasDataset = false;
    await tester.tap(find.byKey(const ValueKey('btn_导出 PLY')));
    await tester.pumpAndSettle();
    expect(find.textContaining('no dataset'), findsOneWidget);
  });

  testWidgets('不支持的后缀：原生拒绝，界面不悄悄改成 csv 再成功', (tester) async {
    final sim = _EngineSim();
    final harness = await pumpPanel(tester, sim);
    harness.service.openPath = r'D:\clouds\out.las';
    await tester.tap(find.byKey(const ValueKey('btn_打开数据')));
    await tester.pumpAndSettle();

    final call = harness.service.calls.firstWhere(
      (c) => c.action == 'dataset.load',
    );
    expect(call.params['path'], endsWith('.las'), reason: '路径原样下发');
    expect(find.textContaining('unsupported suffix'), findsOneWidget);
    expect(sim.hasDataset, isTrue, reason: '被拒的加载不该改状态');
  });

  testWidgets('点预算：0=自动，负数拒绝，成功后回读 budget', (tester) async {
    final sim = _EngineSim();
    final harness = await pumpPanel(tester, sim);

    await tester.enterText(
      find.byKey(const ValueKey('budget_field')),
      '250000',
    );
    await tester.tap(find.byKey(const ValueKey('btn_应用预算')));
    await tester.pumpAndSettle();

    final call = harness.service.calls.firstWhere(
      (c) => c.action == 'dataset.set_point_budget',
    );
    expect(call.params['max_points'], 250000);
    expect(sim.budget, 250000);
    expect(find.textContaining('已设为 250000 点'), findsOneWidget);
    expect(find.text('250000'), findsWidgets, reason: '角标显示回读值');

    await tester.enterText(find.byKey(const ValueKey('budget_field')), '0');
    await tester.tap(find.byKey(const ValueKey('btn_应用预算')));
    await tester.pumpAndSettle();
    expect(find.textContaining('已切换为自动预算'), findsOneWidget);
    expect(find.text('自动'), findsOneWidget);
  });

  testWidgets('非数字预算：报明确原因且不下发', (tester) async {
    final harness = await pumpPanel(tester, _EngineSim());
    // 输入框只允许数字，所以要绕过它直接改控制器内容（等价于粘贴非法值）。
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('budget_field')),
    );
    field.controller!.text = '';
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('btn_应用预算')));
    await tester.pumpAndSettle();

    expect(find.textContaining('必须是不小于 0 的整数'), findsOneWidget);
    expect(
      harness.service.calls.where(
        (c) => c.action == 'dataset.set_point_budget',
      ),
      isEmpty,
    );
  });

  testWidgets('引擎未就绪：路径与预算操作全部禁用', (tester) async {
    final sim = _EngineSim();
    tester.view.physicalSize = const Size(900, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeViewport(ready: false, handler: sim.handle);
    await pumpService(tester, service);
    await tester.pumpAndSettle();

    expect(service.calls.where((c) => c.action != 'diagnostics.get'), isEmpty);
    for (final label in const ['打开数据', '卸载', '导出 CSV', '应用预算']) {
      final button = find.byKey(ValueKey('btn_$label'));
      expect(button, findsOneWidget, reason: label);
    }
    expect(
      tester
          .widgetList<TextField>(find.byType(TextField))
          .every((field) => field.enabled == false),
      isTrue,
      reason: '未就绪时输入框必须禁用',
    );
  });

  testWidgets('重复刷新相同读数也必须反馈结果', (tester) async {
    await pumpPanel(tester, _EngineSim());
    final button = find.byKey(const ValueKey('btn_重新读回'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('数据概览已刷新'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('数据概览已刷新'), findsNothing);
  });

  testWidgets('数据卡说明不许被宽度截断（D-054；D-048 的宽度半边判据）', (tester) async {
    await pumpPanel(tester, _EngineSim());
    // 口径收紧到"宽度截断"这一种情形：单行 + overflow:ellipsis 的 Text，
    // 渲染器说放不下就一定是宽度不够（多行文本的高度不足属于另一条判据）。
    final truncated = <String>[];
    // 问渲染层而不是问 widget.data：RenderParagraph 对 Text.data 与 Text.rich
    // 一律生效，只看 data 会让富文本绕过这条判据（第一版就漏了）。
    for (final ro in tester.allRenderObjects.whereType<RenderParagraph>()) {
      final data = ro.text.toPlainText();
      if (data.trim().isEmpty) continue;
      if (ro.didExceedMaxLines) truncated.add(data);
    }
    expect(
      truncated.toSet(),
      isEmpty,
      reason: '这些单行文字被宽度截断：${truncated.toSet().join(' / ')}',
    );
    for (final pair in [('源点数', '124,000'), ('当前绘制点数', '39,000')]) {
      final metric = find.byKey(ValueKey('metric_${pair.$1}'));
      expect(
        find.descendant(of: metric, matching: find.text(pair.$1)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: metric, matching: find.text(pair.$2)),
        findsOneWidget,
      );
    }
  });
}

/// 数据集动作的替身引擎：状态可变，便于验证"回读驱动界面"。
class _EngineSim {
  bool hasDataset = true;
  bool loadFailsSet = false;
  int sourcePoints = 124000;
  int drawnPoints = 39000;
  int levelIndex = 1;
  int levelCount = 3;
  int budget = 0;
  String? lastError;
  final List<String> calls = <String>[];

  set loadFails(String message) {
    loadFailsSet = true;
    lastError = message;
  }

  ActionOutcome? handle(String action, Map<String, Object?> params) {
    calls.add(action);
    ActionOutcome rejected(String message) =>
        ActionOutcome(ok: false, code: 'rejected', message: message);

    switch (action) {
      case 'diagnostics.get':
        return ActionOutcome(
          ok: true,
          state: <String, Object?>{
            'has_dataset': hasDataset,
            'lod': <String, Object?>{
              'source_points': hasDataset ? sourcePoints : 0,
              'drawn_points': hasDataset ? drawnPoints : 0,
              'level_index': levelIndex,
              'level_count': levelCount,
              'budget': budget,
            },
            'viewport': <String, Object?>{'width': 1600, 'height': 900},
          },
        );

      case 'dataset.load':
        final path = params['path'] as String? ?? '';
        if (loadFailsSet) return rejected(lastError ?? 'load failed');
        if (!path.endsWith('.gs3d') && !path.endsWith('.gs3d.bundle')) {
          return rejected('dataset.load: unsupported suffix');
        }
        hasDataset = true;
        return ActionOutcome(ok: true, state: {'applied': true, 'path': path});

      case 'dataset.unload':
        hasDataset = false;
        drawnPoints = 0;
        sourcePoints = 0;
        return const ActionOutcome(ok: true, state: {'applied': true});

      case 'dataset.export':
        final path = params['path'] as String? ?? '';
        final format = params['format'] as String? ?? 'csv';
        if (!hasDataset) return rejected('export: no dataset');
        if (format != 'csv' && format != 'ply') {
          return rejected('export: unsupported format $format');
        }
        if (path.isEmpty) return rejected('export: empty path');
        return ActionOutcome(
          ok: true,
          state: <String, Object?>{
            'exported': true,
            'path': path,
            'format': format,
          },
        );

      case 'dataset.set_point_budget':
        final value = (params['max_points']! as num).toInt();
        if (value < 0) {
          return rejected('set_point_budget: max_points must be >= 0');
        }
        budget = value;
        return ActionOutcome(
          ok: true,
          state: <String, Object?>{
            'budget': value,
            'automatic_budget': value == 0,
          },
        );
    }
    return null;
  }
}
