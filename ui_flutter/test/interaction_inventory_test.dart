import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/interaction_enumerator.dart';
import 'support/controls.dart';
import 'support/shell_harness.dart';

/// task-1：把「每个按钮」变成可核验的集合。
///
/// 产物 `tmp/click-audit/inventory.json` 是后续所有点击测试的唯一清单来源：
/// 覆盖率 = 已点数 / 枚举数，缺口必须逐条解释，不允许「我以为点全了」。
///
/// 关键纪律：**每打开一个状态就采一次样**。只在首尾各采一次会漏掉
/// 中间态里才存在的控件（实测就是这么丢了 `advanced_toggle`）。
void main() {
  testWidgets('运行时枚举全部可交互元素并写出 inventory.json', (
    WidgetTester tester,
  ) async {
    final cells = <String, Object?>{};
    final keyCollisions = <String, List<MapEntry<String, int>>>{};
    final union = <String, Object?>{};
    final perCell = <String, int>{};

    for (final cell in ShellCell.all) {
      await pumpShell(tester, cell: cell);

      final byId = <String, InteractiveHit>{};
      final statesOf = <String, List<String>>{};

      void snap(String state) {
        final raw = enumerateInteractive(tester);
        // 一个 key 声称拥有 >1 个控件 = 地址歧义（D-101 的真实形态：
        // 区域统计的折叠开关被记成了外观面板的 advanced_toggle）。
        final byKey = <String, int>{};
        for (final h in raw) {
          final k = h.selfKey ?? h.ancestorKey;
          if (k != null) {
            byKey[k] = (byKey[k] ?? 0) + 1;
          }
        }
        final collided = byKey.entries.where((e) => e.value > 1).toList();
        if (collided.isNotEmpty) {
          keyCollisions['${cell.name}/$state'] = collided;
        }
        final hits = assignIds('${cell.name}/$state', raw);
        for (final e in hits.entries) {
          final plain = e.key.split('::').last;
          byId.putIfAbsent(plain, () => e.value);
          final s = statesOf.putIfAbsent(plain, () => <String>[]);
          if (!s.contains(state)) {
            s.add(state);
          }
        }
      }

      final dupAtStart = duplicateKeysOf(tester);
      snap('collapsed');
      // 展开过程每走一步都采样，保证中间态（各导航域、弹层、折叠分区）不丢。
      final opened = await openEverything(tester, onState: snap);
      final dup = <String>{...dupAtStart, ...duplicateKeysOf(tester)};
      if (dup.isNotEmpty) {
        debugPrint('重复地址（一个 key 命中多个元素）: $dup');
      }
      expect(dup, isEmpty, reason: '这些 key 在界面上命中多个元素，按 key 定位是歧义的');

      perCell[cell.name] = byId.length;
      cells[cell.name] = <String, Object?>{
        'size': <num>[cell.size.width, cell.size.height],
        'brightness': cell.brightness.name,
        'count': byId.length,
        'disclosure_taps': opened,
        'elements': {
          for (final e in byId.entries)
            e.key: {...e.value.toMap(e.key), 'states': statesOf[e.key]},
        },
      };
      final hist = <String, int>{};
      for (final h in byId.values) {
        hist[h.type] = (hist[h.type] ?? 0) + 1;
      }
      debugPrint('${cell.name}: ${byId.length} 个控件 | $hist');
      for (final e in byId.entries) {
        final m = e.value.toMap(e.key);
        final prev = union[e.key] as Map<String, Object?>?;
        final seen = <String>[
          ...((prev?['cells'] as List?)?.cast<String>() ?? const <String>[]),
          cell.name,
        ];
        union[e.key] = {...m, 'cells': seen, 'states': statesOf[e.key]};
      }
    }

    final baseline = (cells[ShellCell.baselineCell]! as Map)['elements'] as Map;
    final controls = {
      for (final entry in baseline.entries)
        entry.key: {'kind': entry.value['kind'], 'states': entry.value['states']},
    };
    if (Platform.environment['GS3D_UPDATE_CONTROLS'] == '1') {
      File('test/fixtures/controls.json').writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(controls)}\n',
      );
    }
    expect(controls, equals(loadControls()),
        reason: '交互入口发生变化，请核查后设置 GS3D_UPDATE_CONTROLS=1 更新清单');

    final payload = <String, Object?>{
      'generated_utc': DateTime.now().toUtc().toIso8601String(),
      'flutter': Platform.version.split(' ').first,
      'per_cell_counts': perCell,
      'union_size': union.length,
      'cells': cells,
      'union': union,
    };

    payload['key_collisions'] = {
      for (final e in keyCollisions.entries)
        e.key: [for (final m in e.value) '${m.key}×${m.value}'],
    };
    debugPrint('地址歧义（一个 key 声称多个控件）: ${payload['key_collisions']}');
    expect(payload['key_collisions'] as Map, isEmpty,
        reason: '这些 key 在同一快照里被多个控件声称，按 key 点击会打到别的控件');

    // 证据先落盘再判定：如果断言失败时产物没写出去，诊断就只能靠猜
    // （本轮实测踩过：读到上一次运行的旧 JSON，差点把已修好的问题当成现存缺陷）。
    writeInventory(payload);

    // 差集先打出来再断言：看不见集合就是判不了因。
    for (final c in cells.entries) {
      final ids = _idsOf(c.value);
      debugPrint('${c.key}(${(c.value as Map)['count']}): '
          '${ids.where((i) => i.contains('ListTile') || i.startsWith('row_')).length} 个分区/行控件');
    }
    final lt = _idsOf(cells['medium-light']!);
    final md = _idsOf(cells['medium-dark']!);
    final pd = _idsOf(cells['phone-dark']!);
    final pl = _idsOf(cells['phone-light']!);
    debugPrint('medium 暗独有: ${md.difference(lt)}  亮独有: ${lt.difference(md)}');
    debugPrint('phone  暗独有: ${pd.difference(pl)}  亮独有: ${pl.difference(pd)}');

    // ── 自检一：主题不应当改变控件集合 ──
    for (final pair in [
      ('wide-dark', 'wide-light'),
      ('medium-dark', 'medium-light'),
      ('phone-dark', 'phone-light'),
    ]) {
      final a = _idsOf(cells[pair.$1]!);
      final b = _idsOf(cells[pair.$2]!);
      expect(
        a.length,
        b.length,
        reason: '同断点明暗主题控件数不同：$pair $a ${b.length}',
      );
      expect(
        a.difference(b),
        isEmpty,
        reason: '亮色缺失：${a.difference(b)}',
      );
      expect(
        b.difference(a),
        isEmpty,
        reason: '暗色缺失：${b.difference(a)}',
      );
    }

    // ── 自检二：断点差异必须是「导航形态」差异，而不是莫名丢失 ──
    final wide = _idsOf(cells['wide-dark']!);
    final phone = _idsOf(cells['phone-dark']!);
    debugPrint('宽屏独有: ${wide.difference(phone).toList()}');
    debugPrint('窄屏独有: ${phone.difference(wide).toList()}');
    // 已解释的唯一断点差异：宽屏用侧栏导航（rail_*），
    // 窄屏把同一组目标换成胶囊导航（nav_*）——二者必须一一对应。
    expect(
      wide.difference(phone),
      equals(const <String>{'rail_data', 'rail_appearance', 'rail_analysis', 'toggle_diagnostics'}),
      reason: '宽屏拥有侧栏与额外的顶栏诊断入口，手机通过底部工具栏访问诊断',
    );
    expect(
      phone.difference(wide),
      equals(const <String>{'nav_data', 'nav_appearance', 'nav_analysis', 'region_toggle', 'camera_diagnostics'}),
      reason: '窄屏提供底部导航、诊断入口、区域折叠开关，'
            '其他差异必须逐条解释',
    );

    // ── 自检三：不可寻址元素必须为 0，否则「点到」无从谈起 ──
    final unaddressable = <String, List<String>>{};
    for (final c in cells.entries) {
      final els = (c.value as Map)['elements']! as Map;
      final bad = els.entries
          .where((e) => (e.value as Map)['addressable'] == false)
          .map((e) => '${e.key} <${(e.value as Map)['type']}>')
          .toList();
      if (bad.isNotEmpty) {
        unaddressable[c.key] = bad;
      }
    }
    payload['unaddressable'] = unaddressable;
    writeInventory(payload);  // 补上 unaddressable 字段后再写一次
    debugPrint('不可寻址元素（需补 key）: $unaddressable');
    expect(unaddressable, isEmpty, reason: '这些控件没有 key，无法证明真的点到了它');

    // ── 自检四：必存在的入口一个都不能少 ──
    for (final must in <String>[
      'open_document',
      'dataset_menu',
      'swatch_option_9',
      'background_石墨',
      'camera_diagnostics',
      'toggle_inspector',
      'toggle_diagnostics',
      'toggle_status_strip',
      'theme_mode_toggle',
      'camera_reset',
      'advanced_toggle',
      'swatch_toggle',
      'region_toggle',
    ]) {
      expect(
        union.containsKey(must),
        isTrue,
        reason: '并集里没有 $must —— 枚举器或展开流程漏了这个必存在的交互入口',
      );
    }
    final kinds = <String, int>{};
    for (final h in union.values) {
      final k = (h as Map)['kind'] as String;
      kinds[k] = (kinds[k] ?? 0) + 1;
    }
    payload['kinds'] = kinds;
    writeInventory(payload);
    debugPrint('并集 = ${union.length} 个可交互元素，分类 = $kinds');
    // 按钮类数量是本目标的真实分母，掉到 30 以下说明枚举器退化而非产品变简单。
    expect((kinds['button'] ?? 0), greaterThan(30),
        reason: '按钮类只有 ${kinds['button']} 个，枚举器可能退化');
    expect(kinds.containsKey('field'), isTrue, reason: '一个输入框都没识别到');
  });
}

Set<String> _idsOf(Object? cell) =>
    (((cell as Map)['elements']! as Map).keys.cast<String>()).toSet();
