import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/fake_engine.dart';
import 'support/fake_present_surface.dart';
import 'support/surface_scenario.dart';

/// 测试地基本身的验收（清单 task-2）。
///
/// 这一组用例**现在是绿的**——它们测的不是产品行为，而是"我这台记录仪可信不可信"：
/// 产品缺陷的红判据在 `audit_repro_surface_label_test.dart`（清单 1/2/3 那组）。
/// 记录仪如果不可信，后面所有时序结论都无意义，所以先给它单独上判据。
void main() {
  const evidencePath =
      r'C:/Users/tianyy/code/GeoScatter3D/tmp/surface-audit/lifecycle.md';

  test('记录仪：binder 每类事件都必须按真实顺序进流水，一条不丢不重', () async {
    final binder = FakePresentSurfaceBinder();
    await binder.attach(engineHandle: 7, width: 1200, height: 900);
    await binder.resize(textureId: 42, width: 900, height: 900);
    binder.emitSurfaceLost();
    binder.emitSurfaceRestored();
    await binder.detach(textureId: 42);

    expect(
      binder.callLog,
      <String>[
        'attach(1200x900)',
        'attach->42',
        'resize(900x900)',
        'surface-lost',
        'surface-restored',
        'detach(42)',
      ],
      reason: '顺序与内容都是逐条写死的：少记一类事件，时序结论就不可信',
    );
  });

  test('记录仪：失败注入也要留痕（attach-fail / resize-fail / detach-fail）', () async {
    final lost = FakePresentSurfaceBinder()..failAttach = true;
    await expectLater(
      lost.attach(engineHandle: 1, width: 10, height: 10),
      throwsStateError,
    );
    expect(lost.callLog, <String>['attach-fail']);

    final rs = FakePresentSurfaceBinder()..failResize = true;
    await expectLater(rs.resize(textureId: 1, width: 2, height: 2), throwsStateError);
    expect(rs.callLog, <String>['resize(2x2)', 'resize-fail']);

    final rd = FakePresentSurfaceBinder()..failDetach = true;
    await expectLater(rd.detach(textureId: 9), throwsStateError);
    expect(rd.callLog, <String>['detach(9)', 'detach-fail']);
  });

  group('四个生命周期场景的轨迹记录', () {
    final traces = <SurfaceTrace>[];

    for (final name in kSurfaceScenarios) {
      test('场景 $name：驱动器步骤与 binder 调用都进轨迹，且与计数器自洽', () async {
        final runner = SurfaceScenarioRunner(
          engine: FakeEngine(),
          binder: FakePresentSurfaceBinder(),
        );
        final trace = await runner.run(name);
        traces.add(trace);

        // ① 驱动器步骤必须都在（否则场景根本没跑完）
        expect(trace.steps, isNotEmpty);
        expect(trace.steps.first, '#init');

        // ② 双向自洽：轨迹里的 binder 事件 == binder 自己的流水（不丢不重）
        expect(trace.binderCalls, runner.binder.callLog);

        // ③ 与计数器交叉核对：计数器是"次数"，流水是"顺序"，两者必须同时成立
        expect(
          trace.binderCalls.where((e) => e.startsWith('attach(')).length,
          runner.binder.attachCount,
          reason: 'attach 次数与流水条数不一致 → 记录仪漏事件',
        );
        expect(
          trace.binderCalls.where((e) => e.startsWith('resize(')).length,
          runner.binder.resizeCount,
        );
        expect(
          trace.binderCalls.where((e) => e == 'detach(42)').length,
          runner.binder.detachCount,
        );
      });
    }

    test('happy 路径的轨迹必须逐条精确（这是记录仪的标尺）', () async {
      final runner = SurfaceScenarioRunner(
        engine: FakeEngine(),
        binder: FakePresentSurfaceBinder(),
      );
      final trace = await runner.run('happy');
      expect(
        trace.trace,
        <String>[
          '#init',
          '#size-800x600@1.5',
          '#pump',
          'attach(1200x900)',
          'attach->42',
          '#shutdown',
          'detach(42)',
        ],
        reason: 'attach 必须在拿到尺寸之后的那一帧；detach 必须在 shutdown 之内可见',
      );
      expect(trace.samples.last.zeroCopy, isFalse, reason: '关闭后不该还声称在用纹理');
    });

    test('close-while-attaching：必须看得见「attach 尚未完成时就 shutdown」这个窗口', () async {
      final runner = SurfaceScenarioRunner(
        engine: FakeEngine(),
        binder: FakePresentSurfaceBinder(),
      );
      final trace = await runner.run('close-while-attaching');
      final pending = trace.indexOf('attach-pending');
      final shutdown = trace.indexOf('#shutdown');
      final resolved = trace.indexOf('attach->42');
      expect(pending, greaterThan(-1), reason: '要能造出在途窗口');
      expect(shutdown, greaterThan(pending), reason: 'shutdown 落在在途窗口内');
      expect(resolved, greaterThan(shutdown), reason: 'attach 在关闭之后才返回');
      // 注意：这里**不断言**有没有 detach —— 那正是清单第 2 项的产品缺陷，
      // 由 audit_repro_surface_label_test.dart 负责红。地基只保证看得见这个时序。
    });

    test('轨迹存档（供人工复核时序）', () async {
      final runner = SurfaceScenarioRunner(
        engine: FakeEngine(),
        binder: FakePresentSurfaceBinder(),
      );
      final all = <String>[
        '# Android 零拷贝呈现 · 生命周期轨迹（task-2 地基产物）',
        '',
        '说明：`#` 开头是驱动器步骤，缩进行是 binder 真实调用。',
        '本文件只证明"记录仪可信"；产品缺陷的判据见 repro.md。',
        '',
      ];
      for (final name in kSurfaceScenarios) {
        all.add((await runner.run(name)).block);
      }
      final file = File(evidencePath);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(all.join('\n'));
      expect(file.existsSync(), isTrue);
      // 存档必须非空且包含四个场景标题（防止"写了个空文件当证据"）。
      final text = file.readAsStringSync();
      for (final name in kSurfaceScenarios) {
        expect(text, contains('### 场景 `$name`'));
      }
      // ignore: avoid_print
      print('EVIDENCE written: $evidencePath (${file.lengthSync()} bytes)');
    });
  });
}
