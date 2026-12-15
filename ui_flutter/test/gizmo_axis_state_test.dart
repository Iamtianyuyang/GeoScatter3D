import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/widgets/axis_gizmo.dart';

import 'support/fake_viewport.dart';
import 'support/native_like.dart';
import 'support/shell_harness.dart';

/// 常驻判据（D-106 的可验证部分）：导航球必须能在语义层指出"当前是哪根轴"。
///
/// 中心字母 `letterFor` 把六个轴压成三个字母、且未点击时也显示 'Z'，
/// 所以字母**不能**作为状态依据；这里只断言语义状态，不涉及像素。
void main() {
  Future<void> pumpGizmo(WidgetTester tester, int? active) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: AxisGizmo(size: 120, activeAxis: active, onAxis: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 找出被标记为 selected 的极点 key（沿祖先找带 gizmo_axis_ 前缀的 key）。
  List<String> selectedPoles(WidgetTester tester) {
    final out = <String>[];
    for (final el in tester.allElements) {
      final w = el.widget;
      if (w is Semantics && w.properties.selected == true) {
        String? found;
        el.visitAncestorElements((a) {
          final k = a.widget.key;
          if (k is ValueKey<String> && k.value.startsWith('gizmo_axis_')) {
            found = k.value;
            return false;
          }
          return true;
        });
        if (found != null) {
          out.add(found!);
        }
      }
    }
    return out;
  }

  testWidgets('点击某根轴后，只有它被标记为当前轴', (tester) async {
    int? active;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Center(
              child: AxisGizmo(
                size: 120,
                activeAxis: active,
                onAxis: (axis) => setState(() => active = axis),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 未点击：没有任何一根轴被声称为当前轴（字母却显示 Z，这正是不能看字母的原因）
    expect(selectedPoles(tester), isEmpty, reason: '初始态不该有轴被标成当前');
    await pumpGizmo(tester, 4);
    expect(selectedPoles(tester), <String>['gizmo_axis_4']);
    await pumpGizmo(tester, 5);
    expect(
      selectedPoles(tester),
      <String>['gizmo_axis_5'],
      reason: '换轴后旧轴必须取消当前标记（否则两处同时为真）',
    );
    await pumpGizmo(tester, null);
    expect(selectedPoles(tester), isEmpty);
  });

/// D-105：相机复位必须取消「当前轴」——复位后仍高亮上一次那根轴就是谎报状态。
///
/// 这条只能在外壳层验证（导航球 + 复位按钮 + service 三方接线），
/// 且因为 letterFor(4)==letterFor(null)=='Z'，它不依赖任何像素变化。
testWidgets('相机复位后不再声称停在某一根轴', (tester) async {
  final fake = FakeViewport(handler: nativeLike);
  await pumpShell(tester, cell: ShellCell.all.first, service: fake);

  String? selected() {
    String? found;
    for (final el in tester.allElements) {
      final w = el.widget;
      if (w is Semantics && w.properties.selected == true) {
        el.visitAncestorElements((a) {
          final k = a.widget.key;
          if (k is ValueKey<String> && k.value.startsWith('gizmo_axis_')) {
            found = k.value;
            return false;
          }
          return true;
        });
      }
    }
    return found;
  }

  await tester.tap(find.byKey(const ValueKey('gizmo_axis_4')));
  await tester.pumpAndSettle();
  expect(selected(), 'gizmo_axis_4', reason: '点了 +Z 就必须把当前轴标出来');

  await tester.tap(find.byKey(const ValueKey('camera_reset')));
  await tester.pumpAndSettle();
  expect(
    selected(),
    isNull,
    reason: 'camera.reset 成功后仍声称停在 gizmo_axis_4 = 读数说谎（D-105）',
  );
  expect(
    fake.calls.where((c) => c.action == 'camera.reset').length,
    1,
    reason: '复位按钮必须真的发出 camera.reset',
  );
});

}
