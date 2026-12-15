import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';

/// 常驻判据（task-6）：**画面不更新**这一类失效的可执行守卫。
///
/// 来历：静止跳帧(B2) 在引擎侧单测里完全自洽、ctest 35/35 也绿，部署版 App 上
/// 却把画面冻住。文档规则挡不住这类问题，所以把它变成断言：
///  - 每一类**会改画面**的变更，下一帧必须与变更前的帧不同；
///  - 每一类**不该改画面**的只读动作，下一帧必须与之前**逐字节相同**
///    （否则"每次都重画一遍"就能冒充正确，判据会退化成永真）；
///  - `requestFrame()` 之后 `frameSequence` 必须推进（出帧泵还活着的证据）。
///
/// 运行条件：`GS3D_ENGINE_E2E=1`（需要已部署的原生 Vulkan 库）。
/// 默认模式下由 `render_timing_contract_test.dart` 静态守卫这份契约不被删弱。
void main() {
  final enabled = Platform.environment['GS3D_ENGINE_E2E'] == '1';

  testWidgets('每类画面变更都产生新的不同画面；只读动作不得改画面；出帧泵必须推进', (tester) async {
    await tester.runAsync(() async {
      final engine = Gs3dEngine.create(
        width: 256,
        height: 256,
        enableValidation: true,
      );
      addTearDown(engine.dispose);
      expect(engine.loadSample(), 0, reason: engine.lastError);
      _settle(engine);

      Future<Uint8List> frame(String what) async {
        final produced = await engine.renderFrame();
        expect(produced, isNotNull, reason: '$what：渲染返回空 — ${engine.lastError}');
        final img = produced!;
        try {
          final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
          expect(data, isNotNull, reason: '$what：像素回读失败');
          return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        } finally {
          img.dispose();
        }
      }

      /// 会改画面的变更：施加后必须与施加前不同。
      Future<void> mustChange(String label, void Function() apply) async {
        final before = await frame('before:$label');
        apply();
        _settle(engine);
        final after = await frame('after:$label');
        expect(
          listEquals(before, after),
          isFalse,
          reason: '$label 声称生效，但画面逐字节没变——正是"点了没反应"那一类',
        );
      }

      /// 不该改画面的只读动作：必须逐字节相同。
      Future<void> mustNotChange(String label, void Function() apply) async {
        final before = await frame('before:$label');
        apply();
        _settle(engine);
        final after = await frame('after:$label');
        expect(
          listEquals(before, after),
          isTrue,
          reason: '$label 本不该改画面却变了（"什么都重画"可以冒充正确，这条判据就会永真失效）',
        );
      }

      // ── 数据集类（`dataset.unload` 见文件末尾的已知缺陷钉桩）──
      await mustChange(
        'dataset.load_synthetic(200k)',
        () => expect(engine.loadSynthetic(200000), 0, reason: engine.lastError),
      );
      await mustChange(
        'dataset.load_sample（重新载入）',
        () => expect(engine.loadSample(), 0, reason: engine.lastError),
      );

      // ── 相机类 ──
      await mustChange('camera.input 旋转', () => engine.cameraInput(rotDx: 60, rotDy: 15));
      await mustChange('camera.input 缩放', () => engine.cameraInput(scrollY: 2.5));
      await mustChange('camera.reset', () => engine.resetCamera());
      await mustChange(
        'camera.gizmo_axis(+X)',
        () => engine.executeAction('camera.gizmo_axis', {'axis': 1}),
      );

      // ── 渲染参数类：一律走**动作路径** ──
      // 前台就是走 service.executeAction（单一入口，见 AGENTS R2）；
      // 旧 C-ABI setter 只用于启动时写默认值。顺带登记 X-108：
      // `engine.setColormap()` 在首帧之后改色标对画面**无效**，而动作有效 ——
      // 两条写入路径行为不一致，将来谁改用 setter 会静默无效（待用户决定）。
      await mustChange(
        'render.set_point_size',
        () => engine.executeAction('render.set_point_size', {'size': 7.0}),
      );
      await mustChange(
        'render.set_point_shape',
        () => engine.executeAction('render.set_point_shape', {'shape': 3}),
      );
      // 色标必须**相对当前值**切换：本进程引擎默认色标就是 0，
      // 把 0 再设一遍画面当然不变（实测 colormap=3 / 6 都会变）。
      await mustChange('render.set_colormap_index（切到与当前不同的色标）', () {
        final env = engine.executeAction('diagnostics.get');
        final render =
            ((env['state'] as Map?)?['render'] as Map?)?.cast<String, dynamic>() ?? const {};
        final cur = (render['colormap_index'] as num?)?.toInt() ?? 0;
        final target = cur == 3 ? 6 : 3;
        expect(target, isNot(cur), reason: '目标色标必须与当前不同，否则判据自证为空');
        final r = engine.executeAction('render.set_colormap_index', {'index': target});
        expect(r['ok'], isTrue, reason: '色标动作被拒：$r');
      });
      await mustChange(
        'render.set_background',
        () => engine.executeAction('render.set_background', {'r': 0.9, 'g': 0.1, 'b': 0.1}),
      );
      await mustChange(
        'render.set_height_exaggeration',
        () => engine.executeAction('render.set_height_exaggeration', {'mult': 3.0}),
      );
      await mustChange(
        'render.set_value_clip（启用裁切）',
        () => engine.executeAction('render.set_value_clip', {
              'enabled': true,
              'min': 0.2,
              'max': 0.45,
            }),
      );
      await mustChange('viewport.resize', () => engine.resize(320, 240));

      // 视口几何变了，尺寸本身也是证据
      expect((await frame('resized')).length, 320 * 240 * 4);

      // ── 只读动作：不得改变画面 ──
      await mustNotChange(
        'diagnostics.get',
        () => engine.executeAction('diagnostics.get'),
      );
      await mustNotChange(
        'measure.region_stats',
        () => engine.executeAction('measure.region_stats', {
              'min_x': -50.0,
              'max_x': 50.0,
              'min_y': -50.0,
              'max_y': 50.0,
            }),
      );
      await mustNotChange(
        'pick.point',
        () => engine.executeAction('pick.point', {'x': 100, 'y': 80}),
      );

      // ── 出帧泵 ──
      final seq0 = engine.frameSequence;
      engine.requestFrame();
      _settle(engine);
      expect(
        engine.frameSequence,
        greaterThan(seq0),
        reason: 'requestFrame() 之后 frameSequence 没推进 = 出帧被跳过（B2 那类冻结）',
      );
    });
  }, skip: !enabled);

  testWidgets('已知原生缺陷 4（X-101）：卸载数据集后内核再也渲染不出一帧', (tester) async {
    await tester.runAsync(() async {
      final engine = Gs3dEngine.create(
        width: 256,
        height: 256,
        enableValidation: true,
      );
      addTearDown(engine.dispose);
      expect(engine.loadSample(), 0, reason: engine.lastError);

      final withData = await engine.renderFrame();
      expect(withData, isNotNull, reason: '前置不成立：有数据集时就渲染不出');
      withData?.dispose();

      engine.unloadDataset();
      String? err;
      try {
        final afterUnload = await engine.renderFrame();
        afterUnload?.dispose();
      } catch (e) {
        err = '$e';
      }
      // 本用例**钉住当前缺陷行为**：卸载后 renderFrame 抛 rc=-2。
      // 原生修好（无数据集时应画一帧纯背景并发布）之后这条会失败，
      // 那时必须同时关掉 docs/frontend-click-audit.md 的 X-101，
      // 并把 dataset.unload 加回上面 mustChange 名单。
      expect(
        err,
        contains('render prerequisites missing'),
        reason: 'X-101 似乎已修复：请删除本用例，并把 dataset.unload 加回'
            '「每类画面变更都产生新的不同画面」的 mustChange 名单',
      );
    });
  }, skip: !enabled);
}

/// 等 LOD 建好再渲染：按**状态**轮询，不按时间睡。
///
/// 实测用 `Future.delayed` 等待会让本用例假失败（fake-async 时钟与真实等待混用），
/// 而且"等够时间"本来就不是可靠前提——状态就绪才是前提。
void _settle(Gs3dEngine engine, {int maxTries = 40}) {
  for (var i = 0; i < maxTries; i++) {
    final env = engine.executeAction('diagnostics.get');
    final state = (env['state'] as Map?)?.cast<String, dynamic>() ?? const {};
    final lod = (state['lod'] as Map?)?.cast<String, dynamic>() ?? const {};
    final drawn = (lod['drawn_points'] as num?)?.toInt() ?? -1;
    final levels = (lod['level_count'] as num?)?.toInt() ?? -1;
    final source = (lod['source_points'] as num?)?.toInt() ?? -1;
    if (levels > 0 && (drawn > 0 || source == 0)) {
      return;
    }
    sleep(const Duration(milliseconds: 25));
  }
}
