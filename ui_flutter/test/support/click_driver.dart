library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'interaction_enumerator.dart';

/// 点击/输入/拖拽/滚动的统一驱动 + UI 指纹。
///
/// 抽成单一实现：覆盖账目（task-2）与压力/矩阵（task-4）必须用同一种驱动方式，
/// 否则两边「点到了」的含义不同，账目无法互相印证。

/// 按 `kind` 驱动一个元素，返回驱动方式（写进账目便于复查）。
Future<String> driveHit(WidgetTester tester, InteractiveHit hit) async {
  final box = hit.element?.renderObject;
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) {
    throw '元素已脱离树或尺寸为 0';
  }
  try {
    // 面板内容常常超出窗口高度，不先滚进可视区就会把"我没滚到位"误判成"按钮坏了"。
    await Scrollable.ensureVisible(hit.element!, duration: Duration.zero);
    await tester.pump(const Duration(milliseconds: 120));
  } catch (_) {
    // 不在滚动容器里（顶栏等），保持原位。
  }
  final center = box.localToGlobal(Offset.zero) + box.size.center(Offset.zero);
  if (!hitTestReaches(tester, center, box)) {
    throw '中心点 $center 的命中测试打不到该控件（被遮挡或在视口外）';
  }
  switch (hit.kind) {
    case 'field':
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      final edit = find
          .descendant(
            of: find.byWidget(hit.element!.widget),
            matching: find.byType(EditableText),
          )
          .first;
      final probe = probeValueFor(hit.label);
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

/// 连点用：短泵间隔，不复刻 settle（真人连点不会每下都等动画结束）。
///
/// 但**必须先滚进可视区**：连点之间面板会滚动/折叠，
/// 不重新定位就会把"我没滚到位"当成"控件坏了"（实测 6 条假阳性）。
Future<String> driveHitRapid(WidgetTester tester, InteractiveHit hit) async {
  final box = hit.element?.renderObject;
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) {
    throw '元素已脱离树或尺寸为 0';
  }
  try {
    await Scrollable.ensureVisible(hit.element!, duration: Duration.zero);
    await tester.pump(const Duration(milliseconds: 60));
  } catch (_) {
    // 不在滚动容器里，保持原位。
  }
  final center = box.localToGlobal(Offset.zero) + box.size.center(Offset.zero);
  if (!hitTestReaches(tester, center, box)) {
    throw '中心点 $center 命中测试打不到该控件';
  }
  await tester.tapAt(center);
  await tester.pump(const Duration(milliseconds: 40));
  return 'tap';
}

/// 输入框试探值：数字框给数字，路径框给绝对路径（原生要求绝对路径）。
String probeValueFor(String label) {
  if (label.contains('路径') || label.contains('.gs3d') || label.contains('path')) {
    return 'C:/tmp/click-audit/probe.gs3d';
  }
  if (label.contains('预算') || label.contains('budget')) {
    return '120000';
  }
  return '1.5';
}

/// 中心点命中测试：打到的渲染对象是不是它（或其子孙）。
bool hitTestReaches(WidgetTester tester, Offset at, RenderBox box) {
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

/// UI 指纹：可见文本 + 开关/滑杆/输入框值 + 图标 + **选中语义** + 滚动偏移。
///
/// 少了选中语义与滚动偏移就会把"界面其实变了"误报成"点了没反应"（实测踩过）。
String uiSignature(WidgetTester tester) {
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
      final props = w.properties;
      if (props.selected == true || props.checked == true || props.button == true) {
        parts.add(
          'M:${w.child.runtimeType}|sel=${props.selected}|chk=${props.checked}'
          '|lbl=${props.label}',
        );
      }
    }
  }
  for (final st in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
    parts.add('O:${st.position.pixels.round()}');
  }
  if (parts.length > 900) {
    parts.removeRange(900, parts.length);
  }
  // 排序后同组按钮的选中总数恒为一，须同时保留被选中控件的标识。
  parts.addAll(selectedAddresses(tester).map((id) => 'selected:$id'));
  parts.sort();
  return parts.join('|');
}

/// 当前被语义标记为"选中"的控件地址（沿祖先找 ValueKey）。
List<String> selectedAddresses(WidgetTester tester) {
  final out = <String>[];
  for (final el in tester.allElements) {
    final w = el.widget;
    if (w is Semantics && w.properties.selected == true) {
      String? key;
      String label = w.properties.label ?? '';
      el.visitAncestorElements((a) {
        final k = a.widget.key;
        if (k is ValueKey<String> && k.value.isNotEmpty) {
          key = k.value;
          return false;
        }
        return true;
      });
      if (key == null) {
        // 没有 key 就往下找一个文本当标签；两者都没有就不算可辨识地址
        void deep(Element e) {
          final ew = e.widget;
          if (ew is Text && (ew.data?.isNotEmpty ?? false) && label.isEmpty) {
            label = ew.data!;
          }
          e.visitChildren(deep);
        }
        deep(el);
      }
      if (key != null || label.isNotEmpty) {
        out.add(key ?? 'label:$label');
      }
    }
  }
  return out..sort();
}

/// 当前被语义标记为选中的**地址集合**（只含 key 形式，供前置判断用）。
Set<String> selectedAddressKeys(WidgetTester tester) =>
    selectedAddresses(tester).where((s) => !s.startsWith('label:')).toSet();
