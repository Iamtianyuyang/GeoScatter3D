import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/widgets/viewport_canvas.dart';

import 'support/fake_viewport.dart';
import 'support/native_like.dart';
import 'support/shell_harness.dart';

/// 清单第 6 项：拾取标记的生命周期（docs/problem-audit-2026-10-27.md）。
///
/// 代码注释自己写着「点拾取命中：视口局部点标记短暂显现」（设计稿 §4，
/// 150-220ms），实现却是 `Tween(begin: 0, end: 1)` + `Opacity(value)` ——
/// 淡入之后**永久停留**，相机一动它就留在旧屏幕位置上冒充命中点。
/// 两条用例只断言可观测行为（画面上还剩不还剩东西、动画会不会重来），
/// 不锁死实现方式：淡出后留在树里（opacity≈0）或直接移除，都算通过。
void main() {
  Finder markerFinder() => find.byWidgetPredicate(
    (widget) =>
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith('pick_marker'),
  );

  String? markerKey(WidgetTester tester) {
    final keys = tester
        .widgetList<Widget>(markerFinder())
        .map((w) => (w.key! as ValueKey<String>).value)
        .toList();
    return keys.isEmpty ? null : keys.first;
  }

  /// 标记此刻到底还画不画得出来：不存在，或者透明度≈0，都算「没有残留」。
  bool stillPainted(WidgetTester tester) {
    final found = markerFinder();
    if (found.evaluate().isEmpty) return false;
    final opacities = find
        .descendant(of: found, matching: find.byType(Opacity))
        .evaluate()
        .map((e) => (e.widget as Opacity).opacity)
        .toList();
    if (opacities.isEmpty) return true; // 没有 Opacity 包着 = 画得出来
    return opacities.any((o) => o > 0.02);
  }

  Future<FakeViewport> shellWithPick(
    WidgetTester tester, {
    ui.Offset at = const ui.Offset(120, 80),
  }) async {
    // 必须是**真命中**：默认替身返回 {applied:true}，PointPick.hit 为 false，
    // 标记根本不会出现，用例会错在“前置条件”而不是错在产品行为上
    // （本轮实测踩过，所以把命中 state 形状按 native 契约写全）。
    final service = FakeViewport(
      handler: (action, params) => action == 'pick.point'
          ? ActionOutcome(
              ok: true,
              state: <String, Object?>{
                'hit': true,
                'screen': <Object?>[at.dx, at.dy],
                'point': <Object?>[1.0, 2.0, 3.0, 4.0],
              },
            )
          : nativeLike(action, params),
    );
    await pumpShell(tester, cell: ShellCell.all.first, service: service);
    service.pickAt(at, pixelRatio: 1);
    // 两帧：第一帧才把 TweenAnimationBuilder 建出来（那一帧值仍为 begin=0），
    // 第二帧才真正推进到闪现窗口中间。只泵一帧会把前置误判成“没画”
    // ——本轮诊断实测过。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    return service;
  }

  testWidgets('命中后标记必须「短暂显现」：闪现窗口结束后不得残留', (tester) async {
    await shellWithPick(tester);
    expect(
      stillPainted(tester),
      isTrue,
      reason: '前置：刚命中时标记应该画得出来（否则这条测试什么都没测到）',
    );

    // 远超 motion.flash 上限（220ms）之后仍然亮着 = 永久停留。
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
      stillPainted(tester),
      isFalse,
      reason:
          '注释与设计稿都要求「短暂显现」，实现却是淡入到 1 后常驻：'
          '相机一动，旧屏幕位置上的标记还在冒充当前命中点。',
    );
  });

  testWidgets('同一位置重复命中必须重播动画（key 不能只取坐标）', (tester) async {
    final service = await shellWithPick(tester);
    await tester.pumpAndSettle();
    final first = markerKey(tester);
    expect(first, isNotNull, reason: '前置：第一次命中应产生标记');

    service.clearPick();
    await tester.pumpAndSettle();
    service.pickAt(const ui.Offset(120, 80), pixelRatio: 1); // 完全相同的坐标
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final second = markerKey(tester);

    expect(second, isNotNull);
    expect(
      second,
      isNot(first),
      reason:
          'key 只编码坐标，原位重复命中拿到同一个 key → 同一个元素、动画不重播，'
          '用户看不到「我刚才点到了」的反馈。必须由命中序号驱动。',
    );
  });

  testWidgets('相机交互后，旧屏幕位置不得残留标记', (tester) async {
    final service = await shellWithPick(tester);
    expect(service.pickMarker, isNotNull, reason: '前置：已命中并有标记');

    // 真手势：在 viewport_gestures 上拖一段（走 onScaleUpdate → camera.input）。
    await tester.drag(
      find.byKey(const ValueKey('viewport_gestures')),
      const Offset(60, 24),
    );
    await tester.pump();
    expect(
      service.pickMarker,
      isNull,
      reason: '视角已变，旧屏幕位置不再指向那个点，标记必须失效',
    );
    expect(stillPainted(tester), isFalse, reason: '画面上也不得再残留标记');
    // 坐标读数是世界坐标，仍然有效：不能连它一起抹掉。
    expect(
      service.pickedPoint?.hit,
      isTrue,
      reason: 'invalidatePickMarker 只抹屏幕标记，面板读数必须保留',
    );
  });

  testWidgets('数据集身份变化走同一个失效入口', (tester) async {
    final service = await shellWithPick(tester);
    expect(service.pickMarker, isNotNull);

    service.invalidatePickMarker();
    await tester.pump();
    expect(service.pickMarker, isNull);
    expect(stillPainted(tester), isFalse);
  });

  test('闪现曲线本身：两端必须为 0，峰值处必须满不透明', () {
    expect(pickMarkerOpacity(0.0), 0.0, reason: '开始前不可见');
    expect(pickMarkerOpacity(0.35), closeTo(1.0, 1e-9), reason: '峰值满不透明');
    expect(pickMarkerOpacity(0.5), closeTo(0.7692307692, 1e-6));
    expect(pickMarkerOpacity(1.0), 0.0, reason: '终点必须淡出，不能停在 1');
    expect(pickMarkerOpacity(double.nan), 0.0, reason: '非有限输入不得泄漏到渲染');
    for (final t in <double>[0.0, 0.2, 0.35, 0.7, 1.0]) {
      expect(
        pickMarkerOpacity(t),
        inInclusiveRange(0.0, 1.0),
        reason: 'opacity 越界会让 RenderOpacity 直接抛异常',
      );
    }
  });
}
