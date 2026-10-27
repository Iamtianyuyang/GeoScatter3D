// 动作必须刷新界面。
//
// 来历：这条判据是用户反馈"前端界面的逻辑非常混乱"逼出来的。当时 F3 把
// "每帧通知"拆成 frameTick（帧通道）+ 每 15 帧节流的状态通道，于是静止跳帧
// （B2/B2b）之后一个动作只产生 1 帧、又凑不满节流窗口 → 状态通道一次都不通知，
// 表现为"点了控件读数不动，过一会儿才跳"。
//
// F3 本身已按保留门槛回滚（8 轮配对交错实测交互态只有 +3.6%，门槛 ≥5%），
// 但这条正确性判据必须留下：**界面刷新不能依赖"刚好有帧顺带通知"这种隐式副作用**。
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';

import 'support/fake_engine.dart';

void main() {
  testWidgets('引擎停发新帧时，动作仍必须立刻通知界面', (tester) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final source = picture.toImageSync(2, 2);
    picture.dispose();

    final engine = FakeEngine()..stallFrames = true;
    engine.render = () async => source.clone();
    final service = GeoScatter3dService(engine: engine);
    addTearDown(() {
      service.dispose();
      source.dispose();
    });
    await service.initialize();
    await tester.pump();

    var notifies = 0;
    service.addListener(() => notifies++);

    // 静止跳帧生效：requestFrame 不再推进 frameSequence，所以"靠帧刷新"这条路是断的。
    service.executeAction('camera.input', {'rotDx': 3.0});
    await tester.pump();

    expect(notifies, greaterThan(0), reason: '动作改了引擎状态，静止时也必须刷新界面（不能等下一帧顺带通知）');
    expect(service.frameNumber, 0, reason: '前置条件必须成立：本例里确实一帧都没发布');
  });

  testWidgets('一次事件循环内的连发动作合并为一次通知', (tester) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final source = picture.toImageSync(2, 2);
    picture.dispose();

    final engine = FakeEngine()..stallFrames = true;
    engine.render = () async => source.clone();
    final service = GeoScatter3dService(engine: engine);
    addTearDown(() {
      service.dispose();
      source.dispose();
    });
    await service.initialize();
    await tester.pump();

    var notifies = 0;
    service.addListener(() => notifies++);

    for (var i = 0; i < 8; i++) {
      service.executeAction('camera.input', {'rotDx': 1.0});
    }
    await tester.pump();

    // 合并是有意为之：拖拽会连发动作，逐次通知等于把面板重建按指针事件率拉回来。
    expect(notifies, 1, reason: '8 次动作应合并成一次通知（既保证刷新，也保证不逐次重建）');
  });
}
