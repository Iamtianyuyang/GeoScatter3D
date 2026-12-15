import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/click_driver.dart';
import 'support/fake_viewport.dart';
import 'support/interaction_enumerator.dart';
import 'support/native_like.dart';
import 'support/controls.dart';
import 'support/shell_harness.dart';

/// task-2：逐个真实点击，记录「动作名+参数 / 回读 state / UI 变化」三元组。
///
/// 三个不可让步的设计：
/// 1. **清单即法律**：驱动源是 task-1 的 `inventory.json`，不是这里手写的列表；
///    覆盖率 = 已点数 / 清单数，缺口必须逐条给原因。
/// 2. **每个控件一个独立 testWidgets**：实测在同一个用例里第二次 `pumpWidget`
///    之后，chrome 上的按钮点了全部不生效（探针复现：首次 pump 时
///    `camera_reset` 发出 `camera.reset`，第二次 pump 后同坐标同控件 0 调用）。
///    那种现场测出来的"点击无反应"是假的，会把仪表问题报成产品缺陷。
/// 3. **ok=true 不算生效证据**：必须同时看到回读 state 与 UI 变化。
final List<Map<String, Object?>> _records = <Map<String, Object?>>[];
Map<String, Object?> _summary = <String, Object?>{};

void main() {
  final inventory = loadControls();
  final target = ShellCell.all.first;

  test('读取清单并建索引', () {
    expect(inventory.isNotEmpty, isTrue);
    _summary = <String, Object?>{
      'cell': target.name,
      'inventory_size': inventory.length,
      'records': <Map<String, Object?>>[],
    };
  });

  for (final entry in inventory.entries) {
    final id = entry.key;
    final meta = entry.value as Map<String, Object?>;
    final states = ((meta['states'] as List?)?.cast<String>() ?? const <String>[]);
    final kind = meta['kind'] as String? ?? 'button';
    if (states.isEmpty) {
      continue;
    }
    // 滚动手势要在内容确实超出面板时验证，不能拿无需滚动的首屏代替。
    final state = id == 'inspector_scroll'
        ? states.firstWhere((s) => s == 'advanced_toggle@rail_appearance')
        : states.first;

    testWidgets('点击 $id', (tester) async {
      final fake = FakeViewport(handler: nativeLike)
        ..openPath = 'C:/tmp/probe.gs3d'
        ..savePath = 'C:/tmp/export.csv';
      await pumpShell(tester, cell: target, service: fake);
      if (state != 'collapsed') {
        await openEverything(tester, stopAfter: state);
      }
      // 先切至另一选项，保证点击默认值时也能观察到真实的选择变化。
      final previous = switch (id) {
        'segment_圆形' => 'segment_方形',
        'segment_高程 Z' => 'segment_属性值',
        _ => null,
      };
      if (previous != null) {
        expect(await tapKeySafe(tester, previous), 'ok');
        expect(fake.calls.last.outcome?.ok, isTrue);
      }
      final live = assignIds('${target.name}/$state', enumerateInteractive(tester));
      final match =
          live.entries.where((e) => e.key.split('::').last == id).toList();
      if (match.isEmpty) {
        _records.add(_rec(id, state, kind, 'missing-after-replay', <Object?>[], false, false,
            note: '回放到状态「$state」后找不到它'));
        return;
      }
      final hit = match.first.value;

      final before = fake.calls.length;
      final sigBefore = uiSignature(tester);
      String how;
      String? error;
      try {
        how = await driveHit(tester, hit);
      } catch (e) {
        how = 'failed';
        error = '$e';
        _records.add(
            _rec(id, state, kind, 'drive-error', <Object?>[], false, false, note: error, how: how));
        return;
      }
      final exc = tester.takeException();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 400));
      final newCalls = fake.calls.skip(before).toList();
      final sigAfter = uiSignature(tester);
      final uiChanged = sigAfter != sigBefore;
      if (id.startsWith('segment_')) {
        expect(selectedAddressKeys(tester), contains(id), reason: '选中态必须移到所点选项');
      }
      if (id == 'open_document') {
        final label = tester.widget<Text>(find.byKey(const ValueKey('dataset_name')));
        expect(label.data, 'probe.gs3d', reason: '打开文件后顶栏应显示新文件名');
      }
      final okWithState = newCalls.any(
          (c) => (c.outcome?.ok ?? false) && (c.outcome?.state.isNotEmpty ?? false));

      String verdict;
      if (exc != null) {
        verdict = 'exception';
      } else if (newCalls.isNotEmpty && okWithState && uiChanged) {
        verdict = 'ok-action+ui';
      } else if (newCalls.isNotEmpty && okWithState && _allCamera(newCalls)) {
        // 相机动作的效果只在原生画面里（视口是 native 纹理，不是 widget），
        // widget 层看不见变化是**正确的**；这类改判成 deferred，
        // 由 task-3 用 frame.capture_png 哈希给出"画面真变了"的证据。
        verdict = 'ok-action-camera-deferred';
      } else if (newCalls.isNotEmpty && okWithState) {
        verdict = 'ok-action-no-ui';
      } else if (newCalls.isNotEmpty) {
        verdict = 'action-rejected';
      } else if (uiChanged) {
        verdict = 'ok-ui-only';
      } else {
        verdict = 'no-effect';
      }
      _records.add(_rec(
        id,
        state,
        kind,
        verdict,
        newCalls
            .map((c) => {
                  'action': c.action,
                  'params': c.params,
                  'ok': c.outcome?.ok,
                  'code': c.outcome?.code,
                  'state': c.outcome?.state,
                })
            .toList(),
        okWithState,
        uiChanged,
        how: how,
        error: exc?.toString(),
        sigBefore: sigBefore,
        sigAfter: sigAfter,
      ));
    });
  }

  test('覆盖账目必须闭合：每个清单元素都被真实驱动过，且不许有"点了没反应"', () {
    // 放在最后跑：前面的 testWidgets 已经把 _records 填满。
    expect(_records.length, inventory.length,
        reason: '清单 ${inventory.length} 个，只处理了 ${_records.length} 个');
    final forbidden = <String, List<String>>{};
    for (final r in _records) {
      final v = r['verdict'] as String;
      if (v == 'no-effect' ||
          v == 'drive-error' ||
          v == 'missing-after-replay' ||
          v == 'exception' ||
          v == 'ok-action-no-ui') {
        forbidden.putIfAbsent(v, () => <String>[]).add('${r['id']} (${r['how']})');
      }
    }
    expect(
      forbidden,
      isEmpty,
      reason: '这些控件点击后既没有动作+回读、也没有可见变化（或压根没点到）：'
          '${forbidden.entries.map((e) => '${e.key}: ${e.value}').join('; ')}',
    );
  });

  tearDownAll(() {
    final byVerdict = <String, int>{};
    for (final r in _records) {
      byVerdict[r['verdict'] as String] = (byVerdict[r['verdict'] as String] ?? 0) + 1;
    }
    final processed = _records.map((r) => r['id']).toSet();
    final missed = inventory.keys.where((k) => !processed.contains(k)).toList();
    final payload = <String, Object?>{
      ..._summary,
      'generated_utc': DateTime.now().toUtc().toIso8601String(),
      'processed': _records.length,
      'never_processed': missed,
      'tapped': _records
          .where((r) => !['drive-error', 'missing-after-replay'].contains(r['verdict']))
          .length,
      'verdicts': byVerdict,
      'records': _records,
    };
    _write('coverage.json', payload);
    _writeReport(payload);
    debugPrint('清单 ${inventory.length} | 处理 ${_records.length} | 判定 $byVerdict');
  });
}

/// 这批调用是否全是相机动作（效果只存在于原生画面，widget 层看不见才是正确的）。
bool _allCamera(List<ActionCall> calls) =>
    calls.isNotEmpty && calls.every((c) => c.action.startsWith('camera.'));

Map<String, Object?> _rec(
  String id,
  String state,
  String kind,
  String verdict,
  List<Object?> calls,
  bool readback,
  bool uiChanged, {
  String how = 'tap',
  String? error,
  String? note,
  String? sigBefore,
  String? sigAfter,
}) =>
    {
      'id': id,
      'state': state,
      'kind': kind,
      'how': how,
      'verdict': verdict,
      'calls': calls,
      'readback_ok': readback,
      'ui_changed': uiChanged,
      'note': note,
      'error': error,
      'ui_delta': sigBefore != null && sigAfter != null ? _delta(sigBefore, sigAfter) : <String>[],
    };

List<String> _delta(String a, String b) {
  final sa = a.split('|').toSet();
  final sb = b.split('|').toSet();
  return <String>[
    ...sb.difference(sa).take(6).map((x) => '+$x'),
    ...sa.difference(sb).take(6).map((x) => '-$x'),
  ];
}

Directory _auditDir() {
  for (final cand in ['../tmp/click-audit', 'tmp/click-audit']) {
    final d = Directory(cand);
    if (d.existsSync()) {
      return d;
    }
  }
  return Directory('../tmp/click-audit')..createSync(recursive: true);
}


void _write(String name, Map<String, Object?> payload) {
  File('${_auditDir().path}/$name').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(payload),
  );
}

void _writeReport(Map<String, Object?> payload) {
  final records = (payload['records']! as List).cast<Map<String, Object?>>();
  final lines = <String>[
    '# 逐控件点击覆盖账目（${payload['cell']}）',
    '',
    '- 清单元素：**${payload['inventory_size']}**，已处理：**${payload['processed']}**，'
        '已真实驱动：**${payload['tapped']}**',
    '- 判定分布：`${payload['verdicts']}`',
    '',
    '| 元素 | 类别 | 驱动 | 判定 | 动作(含拒绝码) | 回读有 state | UI 变化 |',
    '|---|---|---|---|---|---|---|',
  ];
  for (final r in records) {
    final calls = (r['calls']! as List).cast<Map<String, Object?>>();
    final act = calls
        .map((c) => '${c['action']}${c['ok'] == true ? '' : '✗${c['code']}'}')
        .join(' / ');
    lines.add(
      '| `${r['id']}` | ${r['kind']} | ${r['how']} | **${r['verdict']}** | '
      '${act.isEmpty ? '—' : act} | ${r['readback_ok']} | ${r['ui_changed']} |',
    );
  }
  final miss = (payload['never_processed']! as List);
  if (miss.isNotEmpty) {
    lines.addAll(['', '## 清单里从未被处理的元素', '', ...miss.map((m) => '- `$m`'), '']);
  }
  File('${_auditDir().path}/coverage.md').writeAsStringSync(lines.join('\n'));
}
