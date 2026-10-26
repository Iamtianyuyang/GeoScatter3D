// 静止停表的判据（B2b）。
//
// 为什么需要这条测试：B2（内核跳帧）之后引擎已经不做无谓重画，但实测进程静止时
// 仍占 ~35% 单核 —— 因为 Ticker 活着，框架就每个 vsync 调度一帧；把窗口最小化后
// 降到 0.26%，说明那部分是**空转的帧调度**而不是渲染本身。画面看起来完全正常，
// 所以肉眼与像素断言都抓不到它，只能钉行为。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/widgets/viewport_canvas.dart';

import 'support/fake_engine.dart';

void main() {
  testWidgets('帧静止后停止 vsync 调度，外部新帧仍能被拉回（B2b）', (tester) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final source = picture.toImageSync(2, 2);
    picture.dispose();

    final engine = FakeEngine()..render = () async => source.clone();
    final service = GeoScatter3dService(engine: engine);
    addTearDown(() {
      service.dispose();
      source.dispose();
    });
    await service.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ViewportCanvas(service: service)),
      ),
    );
    // 满速泵在跑：引擎出帧，Widget 每 vsync 取帧。
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final pumping = service.frameNumber;
    expect(pumping, greaterThan(0), reason: '前置条件：必须已经出过帧');
    expect(
      SchedulerBinding.instance.hasScheduledFrame,
      isTrue,
      reason: '还在出帧时必须保持满速泵',
    );

    // 引擎转为"无变化即不发布"（= B2 生效后的静止画面）。
    engine.stallFrames = true;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      SchedulerBinding.instance.hasScheduledFrame,
      isFalse,
      reason: '画面静止却仍在调度 vsync 帧 → 空转回来了（静止 35% 单核的成因）',
    );
    final stalled = service.frameNumber;

    // 停表不能把画面冻住：外部（控制面 / MCP）改出的新帧必须在心跳内被拉到。
    engine.stallFrames = false;
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      service.frameNumber,
      greaterThan(stalled),
      reason: '停表后外部新帧必须被心跳拉到，否则表现为「外面改了画面不动」',
    );
    expect(
      SchedulerBinding.instance.hasScheduledFrame,
      isTrue,
      reason: '拉回新帧后必须恢复满速泵，不能只靠心跳',
    );
  });
}
