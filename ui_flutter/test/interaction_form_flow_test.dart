import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_viewport.dart';
import 'support/native_like.dart';
import 'support/shell_harness.dart';

/// task-5：表单类提交按钮的**正常路径**。
///
/// 覆盖账目（task-2）里这几个按钮判成 `ok-ui-only`——字段空着，本地校验拦下了请求。
/// 那是正确行为，但意味着"填了合法值 → 真的发出动作、而且发的是我填的那个值"
/// 这条路从未被验证。逻辑错最爱藏在这里：用默认值、上下界顺序反了、数字没解析。
///
/// 现场一律用 task-1 清单里**该元素首次出现的状态**回放（task-2 已证明这条路可用），
/// 不在这里另写一套展开逻辑——两套展开逻辑必然分叉（本轮已为此返工三次）。
void main() {
  final inventory = _loadWideDark();

  /// 取某条地址在宽屏暗色下首次出现的状态。
  String stateOf(String id) {
    final s = ((inventory[id]! as Map)['states']! as List).cast<String>();
    expect(s, isNotEmpty, reason: '$id 在宽屏暗色下从未出现，无法构造现场');
    return s.first;
  }

  final flows = <_Flow>[
    _Flow(
      name: '导出 PLY 用我填的路径',
      button: 'btn_导出 PLY',
      fill: {'path_field': 'C:/tmp/click-audit/out.ply'},
      action: 'dataset.export',
      expectParams: (p) => '${p['path']}'.endsWith('out.ply'),
    ),
    _Flow(
      name: '导出 CSV 用我填的路径',
      button: 'btn_导出 CSV',
      fill: {'path_field': 'C:/tmp/click-audit/out.csv'},
      action: 'dataset.export',
      expectParams: (p) => '${p['path']}'.endsWith('out.csv'),
    ),
    _Flow(
      // 「打开数据」= 用输入框里的路径载入数据集（实测会发 dataset.load；
      // 之前判成 ok-ui-only 只是因为路径为空被本地拦住）。
      name: '打开数据用我填的路径载入',
      button: 'btn_打开数据',
      fill: {'path_field': 'C:/tmp/click-audit/probe.gs3d'},
      action: 'dataset.load',
      expectParams: (p) => '${p['path']}'.endsWith('probe.gs3d'),
    ),
    _Flow(
      name: '点预算发我填的数字',
      button: 'btn_应用预算',
      fill: {'budget_field': '250000'},
      action: 'dataset.set_point_budget',
      expectParams: (p) => (p['max_points'] ?? p['points']) == 250000,
    ),
    _Flow(
      name: '数值裁切上下界不反',
      button: 'btn_应用',
      fill: {'clip_field_下界': '10', 'clip_field_上界': '90'},
      action: 'render.set_value_clip',
      expectParams: (p) =>
          p['enabled'] == true &&
          (p['min'] as num) == 10 &&
          (p['max'] as num) == 90,
    ),
    _Flow(
      name: '区域统计四界都按我填的',
      button: 'btn_统计该区域',
      fill: {
        'region_min X': '-100',
        'region_max X': '100',
        'region_min Y': '-200',
        'region_max Y': '200',
      },
      action: 'measure.region_stats',
      expectParams: (p) =>
          (p['min_x'] as num) == -100 &&
          (p['max_x'] as num) == 100 &&
          (p['min_y'] as num) == -200 &&
          (p['max_y'] as num) == 200,
    ),
  ];

  for (final f in flows) {
    testWidgets('表单正常路径：${f.name}', (tester) async {
      final state = stateOf(f.button);
      final fake = FakeViewport(handler: nativeLike);
      await pumpShell(tester, cell: ShellCell.all.first, service: fake);
      if (state != 'collapsed') {
        await openEverything(tester, stopAfter: state);
      }

      for (final e in f.fill.entries) {
        final ok = await typeByKey(tester, e.key, e.value);
        expect(ok, isTrue, reason: '${e.key} 打不进去（状态=$state）');
      }

      final before = fake.calls.length;
      final tapped = await tapKeySafe(tester, f.button);
      expect(tapped, 'ok', reason: '${f.button} 点不到（状态=$state）');
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 400));

      final emitted = fake.calls.skip(before).toList();
      final mutations = emitted
          .where(
            (c) =>
                c.action != 'diagnostics.get' &&
                c.action != 'frame.capture_png',
          )
          .toList();

      if (f.action == null) {
        expect(mutations, isEmpty, reason: '${f.button} 不该发变更动作：${_names(mutations)}');
        expect(_errorText(tester), isNull, reason: '只做定位的按钮却报了校验错误');
        return;
      }

      expect(
        mutations.map((c) => c.action),
        contains(f.action),
        reason: '填了合法值却没发出 ${f.action}；实际 ${_names(mutations)}；'
            '校验提示=${_errorText(tester) ?? '无'}',
      );
      final call = mutations.firstWhere((c) => c.action == f.action);
      expect(
        f.expectParams(call.params),
        isTrue,
        reason: '${f.action} 的参数与我填的值不符：${call.params}',
      );
      expect(
        call.outcome?.ok,
        isTrue,
        reason: '${f.action} 被引擎拒绝：${call.outcome?.code}',
      );
      expect(
        _errorText(tester),
        isNull,
        reason: '提交成功后还留着校验错误：${_errorText(tester)}',
      );
    });
  }

  // 反例守卫：非法值必须本地拦住，并且**告诉用户为什么**。
  testWidgets('上下界反了必须本地拦住（D-108 的守卫）', (tester) async {
    final state = stateOf('btn_应用');
    final fake = FakeViewport(handler: nativeLike);
    await pumpShell(tester, cell: ShellCell.all.first, service: fake);
    if (state != 'collapsed') {
      await openEverything(tester, stopAfter: state);
    }
    await typeByKey(tester, 'clip_field_下界', '90');
    await typeByKey(tester, 'clip_field_上界', '10');
    final before = fake.calls.length;
    await tapKeySafe(tester, 'btn_应用');
    await tester.pump(const Duration(milliseconds: 300));
    final sent = fake.calls
        .skip(before)
        .where((c) => c.action == 'render.set_value_clip')
        .toList();
    expect(sent, isEmpty, reason: '上下界反了还发给引擎（原生不校验方向，会静默接受）');
    expect(_errorText(tester), isNotNull, reason: '拦下了却没告诉用户原因');
  });

  testWidgets('区域四界反了同样拦住', (tester) async {
    final state = stateOf('btn_统计该区域');
    final fake = FakeViewport(handler: nativeLike);
    await pumpShell(tester, cell: ShellCell.all.first, service: fake);
    if (state != 'collapsed') {
      await openEverything(tester, stopAfter: state);
    }
    await typeByKey(tester, 'region_min X', '100');
    await typeByKey(tester, 'region_max X', '-100');
    await typeByKey(tester, 'region_min Y', '200');
    await typeByKey(tester, 'region_max Y', '-200');
    final before = fake.calls.length;
    await tapKeySafe(tester, 'btn_统计该区域');
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      fake.calls.skip(before).where((c) => c.action == 'measure.region_stats'),
      isEmpty,
      reason: '倒置区间还发请求 = 把垃圾丢给引擎',
    );
    expect(_errorText(tester), isNotNull);
  });
}

List<String> _names(List<ActionCall> cs) => cs.map((c) => c.action).toList();

/// 提交后如果残留 InlineError（`panel_error`），返回它的文本。
String? _errorText(WidgetTester tester) {
  final f = find.byKey(const ValueKey('panel_error'));
  if (f.evaluate().isEmpty) {
    return null;
  }
  final texts = find.descendant(of: f, matching: find.byType(Text));
  if (texts.evaluate().isEmpty) {
    return '(有错误标记但没有文字)';
  }
  return tester.widget<Text>(texts.first).data ?? '(无文字)';
}

/// 一个表单提交场景。
class _Flow {
  _Flow({
    required this.name,
    required this.button,
    required this.fill,
    required this.action,
    required this.expectParams,
  });

  final String name;
  final String button;
  final Map<String, String> fill;

  /// 期望发出的动作名；null 表示这个按钮本就不该发变更动作。
  final String? action;
  final bool Function(Map<String, Object?> params) expectParams;
}

Map<String, Object?> _loadWideDark() {
  for (final cand in ['../tmp/click-audit/inventory.json', 'tmp/click-audit/inventory.json']) {
    final file = File(cand);
    if (!file.existsSync()) {
      continue;
    }
    final map = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final cells = map['cells'] as Map<String, Object?>;
    return (cells[ShellCell.baselineCell]! as Map)['elements']! as Map<String, Object?>;
  }
  fail('缺少 tmp/click-audit/inventory.json —— 先跑 interaction_inventory_test.dart');
}
