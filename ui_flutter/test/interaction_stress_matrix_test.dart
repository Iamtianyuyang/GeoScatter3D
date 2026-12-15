import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_fonts.dart';
import 'support/click_driver.dart';
import 'support/fake_viewport.dart';
import 'support/interaction_enumerator.dart';
import 'support/native_like.dart';
import 'support/controls.dart';
import 'support/shell_harness.dart';

/// task-4：压力（连点 3 次 / 快速来回切档）+ 布局相关元素跑满 6 组矩阵。
///
/// 沿用 task-2 的纪律：**一个场景一个 testWidgets**（同一用例里重复 pumpWidget
/// 之后 chrome 按钮会全部点不动，那种现场测出来的问题都是假的）。
final List<Map<String, Object?>> _stress = <Map<String, Object?>>[];
final List<Map<String, Object?>> _matrix = <Map<String, Object?>>[];

/// 每次点击**允许**发出 0 或 1 个动作；一次点击发多个 = 重复提交。
void main() {
  setUpAll(loadAppFonts);

  final inventory = loadControls();

  // ── A. 连点 3 次 ──
  for (final entry in inventory.entries) {
    final id = entry.key;
    final meta = entry.value as Map<String, Object?>;
    final states = ((meta['states'] as List?)?.cast<String>() ?? const <String>[]);
    if (states.isEmpty) {
      continue;
    }
    final state = states.first;
    final kind = meta['kind'] as String? ?? 'button';

    testWidgets('连点3次 $id', (tester) async {
      final fake = FakeViewport(handler: nativeLike)
        ..openPath = 'C:/tmp/probe.gs3d'
        ..savePath = 'C:/tmp/export.csv';
      await pumpShell(tester, cell: ShellCell.all.first, service: fake);
      if (state != 'collapsed') {
        await openEverything(tester, stopAfter: state);
      }
      final found = _find(tester, id, state);
      if (found == null) {
        _stress.add({'id': id, 'check': 'repeat3', 'verdict': 'MISSING', 'note': '回放后找不到'});
        return;
      }
      final perTap = <List<String>>[];
      final sigs = <String>[];
      String? error;
      try {
        for (var i = 0; i < 3; i++) {
          final again = _find(tester, id, state);
          if (again == null) {
            // 点了以后控件本身消失（例如把面板关掉的开关）：记录下来，不算卡死
            error = '第${i + 1}次之前控件已消失';
            break;
          }
          final before = fake.calls.length;
          await driveHitRapid(tester, again);
          await tester.pump(const Duration(milliseconds: 120));
          await tester.pump(const Duration(milliseconds: 300));
          perTap.add(
            fake.calls
                .skip(before)
                .map((c) => '${c.action}(${jsonEncode(c.params)})')
                .toList(),
          );
          sigs.add(uiSignature(tester));
          final exc = tester.takeException();
          if (exc != null) {
            error = '第${i + 1}次点击抛异常: $exc';
            break;
          }
        }
      } catch (e) {
        error = '$e';
      }

      // 压力之后必须还活着：再点一次仍能驱动
      var alive = true;
      String? liveNote;
      try {
        final again = _find(tester, id, state);
        if (again == null) {
          liveNote = '压力后控件不可见（可能是自身开关语义）';
        } else {
          await driveHitRapid(tester, again);
          await tester.pump(const Duration(milliseconds: 300));
          if (tester.takeException() != null) {
            alive = false;
          }
        }
      } catch (e) {
        alive = false;
        liveNote = '压力后驱动失败: $e';
      }

      // 弹层类：3 次连点不得叠出多层
      final sheetLayers = find
          .byKey(const ValueKey('swatch_option_0'))
          .evaluate()
          .length;

      // 合法模式：一次点击 = 至多 1 个「变更类」动作 + 任意个只读刷新。
      // （实测 `btn_卸载` 每下都是 dataset.unload + diagnostics.get，
      //  这是「提交后刷新读数」的正确做法，不是重复提交）。
      const readOnly = {
        'diagnostics.get',
        'frame.capture_png',
        'pick.point',
        'measure.region_stats',
      };
      int mutationsOf(List<String> t) =>
          t.where((c) => !readOnly.contains(c.split('(').first)).length;
      final emitted = perTap.map((t) => t.length).toList();
      final multiMutation = perTap.any((t) => mutationsOf(t) > 1);

      // 连点参数必须要么完全一致，要么严格两态交替（开关），
      // 要么因「已在目标态」而什么都不发（导航项重复选中）。
      final modal = perTap.isEmpty
          ? <String>[]
          : perTap.reduce((a, b) => a.length >= b.length ? a : b);
      final modalJson = jsonEncode(modal);
      final allowed = perTap.every((t) {
        final j = jsonEncode(t);
        if (j == modalJson || t.isEmpty) {
          return true;
        }
        // 开关的两态交替
        return jsonEncode(t) == jsonEncode(modal.reversed.toList()) ||
            modal.length == 1 &&
            t.length == 1 &&
            _sameShapeDifferentValue(modal.first, t.first);
      });
      final drift = !allowed;

      String verdict = 'PASS';
      final modalCovered =
          error != null && error.contains('命中测试打不到') && sheetOpen(tester);
      if (modalCovered) {
        // 弹层打开后遮住自己的触发器是**正确行为**（也说明 3 下只开了 1 层），
        // 不能当成“控件坏了”。
        verdict = 'NOTE:弹层遮住触发器（只开了 1 层，正确）';
      } else if (error != null && !error.contains('已消失')) {
        verdict = 'FAIL:异常 $error';
      } else if (multiMutation) {
        verdict = 'FAIL:一次点击发出多个变更动作（重复提交）$emitted';
      } else if (sheetLayers > 1) {
        verdict = 'FAIL:弹层被叠了 $sheetLayers 层（无 in-flight 守卫）';
      } else if (drift) {
        verdict = 'FAIL:连点参数既非一致也非两态交替 ${perTap.map((t) => t.join()).toList()}';
      } else if (!alive) {
        verdict = 'FAIL:压力后不再响应 $liveNote';
      } else if (perTap.isEmpty) {
        verdict = 'NOTE:第一下就让控件消失（开关语义）';
      }

      _stress.add({
        'id': id,
        'kind': kind,
        'check': 'repeat3',
        'calls_per_tap': emitted,
        'params_per_tap': perTap,
        'ui_sigs_distinct': sigs.toSet().length,
        'sheet_layers': sheetLayers,
        'alive_after': alive,
        'note': error ?? liveNote,
        'verdict': verdict,
      });
    });
  }

  // ── B. 同组控件快速来回切档：最后一次的语义选中态必须等于最后点的 ──
  final groups = _groupForAlternation(inventory);
  for (final g in groups.entries) {
    testWidgets('快速来回切档 ${g.key}', (tester) async {
      final fake = FakeViewport(handler: nativeLike)
        ..openPath = 'C:/tmp/probe.gs3d'
        ..savePath = 'C:/tmp/export.csv';
      await pumpShell(tester, cell: ShellCell.all.first, service: fake);
      final state = g.value.state;
      if (state != 'collapsed') {
        await openEverything(tester, stopAfter: state);
      }
      // 开关组每档点 3 次（奇数）：这样奇偶校验才**可证伪**——
      // 如果点数为偶，双触发（2×2=4）仍是偶，奇偶看不出异常（实测盲点）。
      final order = g.key.contains('开关')
          ? <String>[...g.value.ids, ...g.value.ids, ...g.value.ids]
          : <String>[...g.value.ids, g.value.ids.first, g.value.ids[1]];
      String? err;
      for (final id in order) {
        final hit = _find(tester, id, state);
        if (hit == null) {
          err = '$id 在切换过程中不可见';
          continue;
        }
        try {
          await driveHitRapid(tester, hit);
          await tester.pump(const Duration(milliseconds: 30));
        } catch (e) {
          err = '$id 驱动失败 $e';
        }
      }
      await tester.pump(const Duration(milliseconds: 300));
      final exc = tester.takeException();
      final selected = selectedAddresses(tester);
      final last = order.last;
      final lastAction = fake.calls.isEmpty ? null : fake.calls.last;

      // 诊断与检查器互斥，独立的状态栏开关不应覆盖其中任何一个。
      final counts = <String, int>{};
      final parityBad=<String>[];
      String? expectedPane;
      for(final id in order){
        counts[id]=(counts[id]??0)+1;
        if(id=='toggle_diagnostics'||id=='toggle_inspector'){
          expectedPane=expectedPane==id?null:id;
        }
      }
      if(g.key.contains('开关')){
        for(final entry in {'toggle_diagnostics':'telemetry_hud','toggle_inspector':'inspector_panel'}.entries){
          final on=entry.key==expectedPane;
          final visible=tester.any(find.byKey(ValueKey(entry.value)));
          if(selected.contains(entry.key)!=on||visible!=on){
            parityBad.add('${entry.key} 最终选中和可见状态应为 $on');
          }
        }
        final count=counts['toggle_status_strip']!;
        final collapsed=tester.any(find.byKey(const ValueKey('status_strip_collapsed')));
        if(collapsed!=count.isOdd){
          parityBad.add('状态条点击 $count 次后折叠状态为 $collapsed');
        }
        if(err!=null)parityBad.add(err);
      }

      String verdict = 'PASS';
      if (exc != null) {
        verdict = 'FAIL:来回切档抛异常 $exc';
      } else if (parityBad.isNotEmpty) {
        verdict = 'FAIL:开关奇偶错位 $parityBad';
      } else if (err != null) {
        verdict = 'NOTE:$err';
      } else if (!selected.contains(last) && !g.key.contains('开关')) {
        // 开关组不适用「最后点的必须唯一选中」（它们不是互斥选择），
        // 它们由上面的奇偶校验把关。
        // 只有当该组确实通过语义暴露选中态时才判失败
        final groupExposesSelection = g.value.ids.any(selected.contains);
        verdict = groupExposesSelection
            ? 'FAIL:最后点的是 $last，但语义选中是 $selected（读数与操作不一致）'
            : 'PASS';
      }
      _matrix.add({
        'cell': 'alternation/${g.key}',
        'taps': order.length,
        'tap_counts': counts,
        'last_action': lastAction == null
            ? null
            : '${lastAction.action}(${jsonEncode(lastAction.params)})',
        'selected_addresses': selected,
        'verdict': verdict,
      });
    });
  }

  // ── C. 布局相关元素跑满 3 断点 × 2 主题 ──
  for (final cell in ShellCell.all) {
    testWidgets('矩阵 ${cell.name}：布局相关元素可见且零溢出零截断', (tester) async {
      final fake = FakeViewport(handler: nativeLike)
        ..openPath = 'C:/tmp/probe.gs3d'
        ..savePath = 'C:/tmp/export.csv';
      await pumpShell(tester, cell: cell, service: fake);
      final screens = Offset.zero &
          (tester.view.physicalSize / tester.view.devicePixelRatio);
      final allLayoutIds = <String>{};
      final report = <String, Object?>{
        'cell': cell.name,
        'size': <num>[cell.size.width, cell.size.height],
        'states': <String>[],
        'everVisible': <String>[],
        'neverVisible': <String>[],
        'overflow': <String>[],
        'truncated': <String>[],
        'exceptions': <String>[],
      };

      void check(String state) {
        (report['states']! as List).add(state);
        final exc = tester.takeException();
        if (exc != null) {
          (report['exceptions']! as List).add('$state: $exc');
        }
        // 布局相关元素可见性：面板内容比窗口高时，某一滚动态看不见是**正常的**；
        // 真正的缺陷是「整个扫描过程中从未可见」（被面板高度切掉/被浮层盖住）。
        for (final h in enumerateInteractive(tester)) {
          if (!h.layoutRelevant) {
            continue;
          }
          final id = h.selfKey ?? h.ancestorKey ?? '${h.panel}|${h.type}|${h.label}';
          if (h.screenRect.overlaps(screens) && !h.screenRect.isEmpty) {
            (report['everVisible']! as List).add(id);
          }
          allLayoutIds.add(id);
        }
        // 文字截断（真实字体；方块字体会让这条判据失真，app_fonts 里已守卫）
        for (final ro in tester.allRenderObjects.whereType<RenderParagraph>()) {
          if (!ro.didExceedMaxLines) {
            continue;
          }
          final text = ro.text.toPlainText();
          if (text.isNotEmpty) {
            (report['truncated']! as List).add('$state/$text');
          }
        }
        // RenderFlex 溢出会以异常形式抛出，另外扫一遍 debug 断言留下的记录
        final overflow = tester
            .takeException();
        if (overflow != null) {
          (report['overflow']! as List).add('$state: $overflow');
        }
      }

      check('collapsed');
      await openEverything(tester, onState: check);
      (report['neverVisible']! as List).addAll(
        allLayoutIds.difference(
          (report['everVisible']! as List).cast<String>().toSet()).toList()..sort(),
      );

      _matrix.add(<String, Object?>{...report, 'verdict': _cellVerdict(report)});
    });
  }

  tearDownAll(() {
    final dir = _auditDir();
    final stressBad = _stress.where((r) => '${r['verdict']}'.startsWith('FAIL')).toList();
    final matrixBad = _matrix.where((r) => '${r['verdict']}'.startsWith('FAIL')).toList();
    File('${dir.path}/stress.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'generated_utc': DateTime.now().toUtc().toIso8601String(),
        'cases': _stress.length,
        'fail': stressBad,
        'records': _stress,
      }),
    );
    File('${dir.path}/matrix.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'generated_utc': DateTime.now().toUtc().toIso8601String(),
        'records': _matrix,
        'fail': matrixBad,
      }),
    );
    _writeMd(dir);
    debugPrint('压力用例 ${_stress.length} 条，FAIL ${stressBad.length} 条；'
        '矩阵/切档记录 ${_matrix.length} 条，FAIL ${matrixBad.length} 条');
    for (final r in stressBad) {
      debugPrint('  ✗ 压力 ${r['id']}: ${r['verdict']}');
    }
    for (final r in matrixBad) {
      debugPrint('  ✗ 矩阵 ${r['cell']}: ${r['verdict']}');
      if (r['neverVisible'] != null) debugPrint('      全程不可见 ${r['neverVisible']}');
      if (r['truncated'] != null) debugPrint('      截断 ${r['truncated']}');
    }
    // 硬断言：压力与矩阵都不许存在 FAIL（发现即修的入口）
    expect(stressBad, isEmpty, reason: '连点3次出现卡死/漂移/重复提交');
    expect(matrixBad, isEmpty, reason: '6 组矩阵或来回切档出现失效');
  });
}

/// 弹层是否开着（用于区分“被自己的弹层遮住”与“真的点不到”）。
bool sheetOpen(WidgetTester tester) =>
    find.byKey(const ValueKey('swatch_option_0')).evaluate().isNotEmpty;

/// 同一动作、不同参数（开关类就是这种）。
bool _sameShapeDifferentValue(String a, String b) {
  String name(String x) => x.split('(').first;
  return name(a) == name(b) && a != b;
}

String _cellVerdict(Map<String, Object?> r) {
  final problems = <String>[
    ...(r['exceptions']! as List).map((x) => '异常 $x'),
    ...(r['neverVisible']! as List).map((x) => '全程不可见 $x'),
    ...(r['truncated']! as List).map((x) => '截断 $x'),
    ...(r['overflow']! as List).map((x) => '溢出 $x'),
  ];
  return problems.isEmpty ? 'PASS' : 'FAIL:${problems.join(' | ')}';
}

/// 在实时树里按清单地址找回元素（地址可能是 key，也可能是签名）。
InteractiveHit? _find(WidgetTester tester, String id, String state) {
  final live = assignIds('${ShellCell.all.first.name}/$state', enumerateInteractive(tester));
  for (final e in live.entries) {
    if (e.key.split('::').last == id) {
      return e.value;
    }
  }
  return null;
}

/// 来回切档的分组：同组、同类、且通过语义暴露选中态的那几族。
class _Group {
  _Group(this.state);
  final String state;
  final List<String> ids = <String>[];
}

Map<String, _Group> _groupForAlternation(Map<String, Object?> inventory) {
  final out = <String, _Group>{};
  for (final entry in inventory.entries) {
    final meta = entry.value as Map<String, Object?>;
    final states = ((meta['states'] as List?)?.cast<String>() ?? const <String>[]);
    if (states.isEmpty) {
      continue;
    }
    final id = entry.key;
    String? name;
    if (id == 'segment_高程 Z' || id == 'segment_属性值') {
      name = '着色依据';
    } else if (id.startsWith('segment_')) {
      name = '点形状四档';
    } else if (id.startsWith('background_')) {
      name = '背景预设五档';
    } else if (id.startsWith('nav_') || id.startsWith('rail_')) {
      name = '导航三档';
    } else if (id == 'toggle_diagnostics' ||
        id == 'toggle_status_strip' ||
        id == 'toggle_inspector') {
      name = '可见性开关三档';
    }
    if (name == null) {
      continue;
    }
    out.putIfAbsent(name, () => _Group(states.first)).ids.add(id);
  }
  // 每组至少 2 个成员才能构成"来回"
  out.removeWhere((k, v) => v.ids.length < 2);
  for (final g in out.values) {
    g.ids.sort();
  }
  return out;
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


void _writeMd(Directory dir) {
  final l = <String>[
    '# 压力与矩阵账目（task-4）',
    '',
    '## A 连点 3 次（宽屏暗色，每控件一个独立用例）',
    '',
    '| 元素 | 类别 | 每下发数 | 弹层数 | 压力后仍响应 | UI 指纹变化次数 | 判定 |',
    '|---|---|---|---|---|---|---|',
  ];
  for (final r in _stress) {
    l.add(
      '| `${r['id']}` | ${r['kind']} | ${r['calls_per_tap']} | ${r['sheet_layers']} | '
      '${r['alive_after']} | ${r['ui_sigs_distinct']} | ${r['verdict']} |',
    );
  }
  l.addAll(['', '## B/C 来回切档 + 6 组矩阵', '',
            '| 组/单元格 | 判定 | 细节 |', '|---|---|---|']);
  for (final r in _matrix) {
    final detail = r['cell'].toString().startsWith('alternation')
        ? '最后动作 `${r['last_action']}`；选中 ${r['selected_addresses']}'
        : '状态 ${(r['states'] as List?)?.length} 个；全程不可见 ${(r['neverVisible'] as List?)?.length}；'
              '截断 ${(r['truncated'] as List?)?.length}；异常 ${(r['exceptions'] as List?)?.length}';
    l.add('| ${r['cell']} | ${r['verdict']} | $detail |');
  }
  l.add('');
  File('${dir.path}/stress-matrix.md').writeAsStringSync(l.join('\n'));
}
