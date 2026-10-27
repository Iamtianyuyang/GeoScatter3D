// 帧通知分域判据（F3）。
//
// 优化前的实测事实：服务每发布一帧就 notifyListeners()，而数据/显示/分析三块面板
// 与顶栏、状态条都监听 service —— 一次性探针量到「发布 40 帧 = 通知 40 次」，
// 也就是每帧重建一批与帧内容毫无关系的子树。交互态测量里引擎帧内耗时只占
// 进程 CPU 的 ~5%，其余都花在 UI 侧。
//
// 这条测试钉住分域后的语义：
//   ① 视口图像通道（frameTick）每帧必到 —— 画面不能掉帧；
//   ② 状态通道（service 本体）按节流广播 —— 面板不得跟着帧率重建；
//   ③ 用户动作必须**立刻**通知 —— 节流不能吞掉真实变更。
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';

import 'support/fake_engine.dart';

void main() {
  testWidgets('每帧只叫醒视口；面板按节流更新；动作立刻生效（F3）', (tester) async {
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

    var stateNotifies = 0;
    var tickNotifies = 0;
    service.addListener(() => stateNotifies++);
    service.frameTick.addListener(() => tickNotifies++);

    const frames = 60;
    for (var i = 0; i < frames; i++) {
      await service.renderNextFrame();
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(
      service.frameNumber,
      greaterThanOrEqualTo(frames),
      reason: '前置条件：必须真的发布了这么多帧',
    );
    // ① 画面通道不能节流
    expect(
      tickNotifies,
      greaterThanOrEqualTo(frames),
      reason: '视口图像必须每帧都收到通知，否则就是掉帧',
    );
    // ② 状态通道必须与帧率解耦（节流窗口 15 帧 → 上限留 2 次余量给初始化抖动）
    expect(
      stateNotifies,
      lessThanOrEqualTo(frames ~/ 15 + 2),
      reason: '面板/顶栏不应该每帧重建：$stateNotifies 次状态通知对应 $frames 帧',
    );

    // ③ 真实变更必须马上到达，不能被节流窗口吞掉。
    // 用 setStateLike（状态变更并立即广播的公开入口）而不是某个具体动作名：
    // 判据要测的是"通知分域"，不是某个引擎动作是否存在。
    final before = stateNotifies;
    service.setStateLike(() {});
    await tester.pump();
    expect(
      stateNotifies,
      greaterThan(before),
      reason: '状态变更后的广播必须立即发生（节流只作用于帧节拍）',
    );
  });
  testWidgets('静止时执行动作必须立刻通知界面（F3 引入的回归防线）', (tester) async {
    /*
     * 这条是被用户反馈逼出来的：F3 之前"每个动作都会产生新帧、帧通知顺带刷新 UI"，
     * 所以 invoke() 自己不通知也没事。F3 把帧通知从状态通道摘掉之后，
     * 静止画面（B2/B2b 的常态）下点一下控件 → 只出 1 帧、也不满足 15 帧节流 →
     * 界面读数停在旧值。表现就是"点了没反应，过一会儿又自己跳"。
     */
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

    service.executeAction('camera.input', {'rotDx': 3.0});
    await tester.pump();

    expect(notifies, greaterThan(0), reason: '动作改了引擎状态，静止时也必须刷新界面');
  });
}
