import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_viewport.dart';
import 'support/interaction_enumerator.dart';
import 'support/native_like.dart';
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
  final inventory = _loadInventory(ShellCell.baselineCell);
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
    // 用元素**首次出现**的状态回放现场；'collapsed' 就是刚起动的样子。
    final state = states.first;

    testWidgets('点击 $id', (tester) async {
      final fake = FakeViewport(handler: nativeLike);
      await pumpShell(tester, cell: target, service: fake);
      if (state != 'collapsed') {
        await openEverything(tester, stopAfter: state);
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
      final sigBefore = _uiSignature(tester);
      String how;
      String? error;
      try {
        how = await _drive(tester, hit, kind);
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
      final sigAfter = _uiSignature(tester);
      final uiChanged = sigAfter != sigBefore;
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

/// 这批调用是否全是相机动作（效果只存在于原生画面）。
bool _allCamera(List<ActionCall> calls) =>
    calls.isNotEmpty && calls.every((c) => c.action.startsWith('camera.'));

/// 点击 / 输入 / 拖拽 / 滚动的分派：按 `kind`（该怎么驱动）决定。
Future<String> _drive(WidgetTester tester, InteractiveHit hit, String kind) async {
  final box = hit.element?.renderObject;
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) {
    throw '元素已脱离树或尺寸为 0';
  }
  try {
    // 面板内容常常超出窗口高度，不先滚进可视区会把"我没滚到位"误判成"按钮坏了"。
    await Scrollable.ensureVisible(hit.element!, duration: Duration.zero);
    await tester.pump(const Duration(milliseconds: 120));
  } catch (_) {
    // 不在滚动容器里（顶栏等），保持原位。
  }
  final center = box.localToGlobal(Offset.zero) + box.size.center(Offset.zero);
  if (!_reaches(tester, center, box)) {
    throw '中心点 $center 的命中测试打不到该控件（被遮挡或在视口外）';
  }
  switch (kind) {
    case 'field':
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      final edit = find
          .descendant(
            of: find.byWidget(hit.element!.widget),
            matching: find.byType(EditableText),
          )
          .first;
      final probe = _probeValue(hit.label);
      await tester.enterText(edit, probe);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      return 'type:$probe';
    case 'gesture-surface':
      await tester.dragFrom(center, const Offset(46, -18), touchSlopY: 0);
      await tester.pumpAndSettle();
      return 'drag';
    case 'scroll-listener':
      await tester.dragFrom(center, const Offset(0, -40));
      await tester.pumpAndSettle();
      return 'scroll-drag';
    default:
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      return 'tap';
  }
}

String _probeValue(String label) {
  if (label.contains('路径') || label.contains('.gs3d') || label.contains('path')) {
    return 'C:/Users/tianyy/code/GeoScatter3D/tmp/click-audit/probe.gs3d';
  }
  if (label.contains('预算') || label.contains('budget')) {
    return '120000';
  }
  return '1.5';
}

bool _reaches(WidgetTester tester, Offset at, RenderBox box) {
  final result = tester.hitTestOnBinding(at);
  for (final entry in result.path) {
    final target = entry.target;
    RenderObject? node = target is RenderObject ? target : null;
    while (node != null) {
      if (node == box) {
        return true;
      }
      node = node.parent;
    }
  }
  return false;
}

/// UI 指纹：可见文本 + 开关/滑杆/输入框值 + 图标。用于判定"界面真的变了"。
String _uiSignature(WidgetTester tester) {
  final parts = <String>[];
  for (final el in tester.allElements) {
    final w = el.widget;
    if (w is Text && (w.data?.isNotEmpty ?? false)) {
      parts.add('T:${w.data}');
    } else if (w is Switch) {
      parts.add('S:${w.value}');
    } else if (w is Slider) {
      parts.add('L:${w.value}');
    } else if (w is TextField) {
      parts.add('F:${w.controller?.value.text}');
    } else if (w is Icon) {
      parts.add('I:${w.icon?.codePoint}');
    } else if (w is Semantics) {
      // 选中/勾选/可用这些状态在自绘制控件上常常**只体现在语义与描边颜色**，
      // 不进指纹就会把"界面其实变了"误报成"点了没反应"。
      final props = w.properties;
      if (props.selected == true || props.checked == true || props.button == true) {
        parts.add(
          'M:${w.child.runtimeType}|sel=${props.selected}|chk=${props.checked}'
          '|lbl=${props.label}',
        );
      }
    }
  }
  // 滚动位置：面板内容滚动也算"界面变了"，不记就会把滚动条判成死控件。
  for (final st in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
    parts.add('O:${st.position.pixels.round()}');
  }
  if (parts.length > 900) {
    parts.removeRange(900, parts.length);
  }
  parts.sort();
  return parts.join('|');
}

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

Map<String, Object?> _loadInventory(String cell) {
  final file = File('${_auditDir().path}/inventory.json');
  if (!file.existsSync()) {
    fail('缺少 tmp/click-audit/inventory.json —— 先跑 interaction_inventory_test.dart');
  }
  final map = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final cells = map['cells'] as Map<String, Object?>;
  return (cells[cell]! as Map)['elements']! as Map<String, Object?>;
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
