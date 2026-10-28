import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/ffi/present_surface.dart';

import 'support/fake_engine.dart';
import 'support/fake_present_surface.dart';

/// docs/problem-audit-2026-10-27.md 的复现测试（清单 1-5）。
///
/// 规矩：每条**先红后修**，红的时候把失败输出原样存档
/// （tmp/surface-audit/repro.md），修完必须绿。测试只依赖测试替身，
/// 不连真引擎，所以默认模式就能跑——Android 真机时序另见 task-8。
void main() {
  // 本文件要用 `ui.PictureRecorder().toImageSync()` 造真帧，而真帧才能推动
  // 服务里“每 30 帧刷新一次诊断快照”那个开关。plain test() 默认不建 binding，
  // 所以显式初始化（同时开启泄漏检查）。
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 造一个可发布的小图引擎钩子：没有它 `readFrame()` 永远返回 null，
  /// `_frameNumber` 不增、诊断快照永不刷新 —— 那时侯的“红”是仪表坏了，
  /// 不是产品有问题（本轮实测踩过）。
  FakeEngine enginePublishing() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final source = picture.toImageSync(2, 2);
    picture.dispose();
    addTearDown(source.dispose);
    return FakeEngine()..render = () async => source.clone();
  }

  Future<GeoScatter3dService> boot(
    FakeEngine engine,
    FakePresentSurfaceBinder binder,
  ) async {
    final service = GeoScatter3dService(
      engine: engine,
      presentBinder: binder,
    );
    addTearDown(service.dispose);
    await service.initialize();
    service.requestSize(const ui.Size(800, 600), pixelRatio: 1.5);
    await service.renderNextFrame();
    return service;
  }

  group('清单 4 数据集文件名', () {
    test('_baseName 必须同时处理 \\ 与 /，不得把整条路径当名字', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: UnsupportedPresentSurfaceBinder(),
      );
      addTearDown(service.dispose);
      await service.initialize();

      // 每条路径都通过原生回读的 state.path 进入服务（唯一真相在 native）。
      final cases = <(String, String)>[
        (r'C:\data\demo.gs3d', 'demo.gs3d'),
        ('/var/data/demo.gs3d', 'demo.gs3d'),
        (r'D:\混合\中文 目录\样本.gs3d', '样本.gs3d'),
        ('demo.gs3d', 'demo.gs3d'),
        (r'C:\data\subdir\', 'subdir'),
      ];
      for (final (path, want) in cases) {
        engine.extraActions['dataset.load'] = {
          'ok': true,
          'state': <String, Object?>{'applied': true, 'path': path},
        };
        final outcome = service.invoke('dataset.load', {'path': path});
        expect(outcome.ok, isTrue, reason: '$path 应被接受');
        expect(
          service.datasetLabel,
          want,
          reason:
              '标签必须是文件名而不是整条路径（$path）。空模式 replaceAll(r"", "/") '
              '会在每个字符之间插入 /，于是 lastIndexOf 落在末尾、名字为空、'
              '回退返回原始路径——这就是当前显示整条路径的根因。',
        );
        expect(
          service.datasetLabel.contains(':'),
          isFalse,
          reason: '${service.datasetLabel} 里还有盘符冒号',
        );
      }
    });
  });

  group('清单 5 外部控制面换数据集后标签必须跟随', () {
    /// 服务每 30 帧刷新一次诊断快照；用它把原生身份推给 UI。
    ///
    /// 末尾两个 expect 是**仪表自检**：快照没真的刷新就必须在这里炸，
    /// 否则后面的标签断言红了也只是一个假结论。
    Future<void> refresh(
      GeoScatter3dService service,
      FakeEngine engine, {
      required String wantName,
      required String wantKind,
    }) async {
      for (var i = 0; i < 32; i++) {
        await service.renderNextFrame();
      }
      expect(
        service.diagnostics['dataset_name'],
        wantName,
        reason: '诊断快照未刷新到 dataset_name=$wantName（当前 '
            '${service.diagnostics['dataset_name']}）——是仪表没生效，'
            '不能当成产品结论',
      );
      expect(
        service.diagnostics['dataset_kind'],
        wantKind,
        reason: '诊断快照未刷新到 dataset_kind=$wantKind ——同上',
      );
    }

    test('UI 载入 A 后经 TCP/MCP 载入 B：标签不得停留在 A', () async {
      final engine = enginePublishing();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: UnsupportedPresentSurfaceBinder(),
      );
      addTearDown(service.dispose);
      await service.initialize();

      engine.extraActions['dataset.load'] = {
        'ok': true,
        'state': <String, Object?>{'applied': true, 'path': r'D:\a\A.gs3d'},
      };
      service.invoke('dataset.load', {'path': r'D:\a\A.gs3d'});
      engine.datasetName = 'A.gs3d';
      engine.datasetKind = 'file';
      await refresh(service, engine, wantName: 'A.gs3d', wantKind: 'file');
      expect(service.datasetLabel, 'A.gs3d');

      // 外部进程（MCP / JSON-RPC）装载了 B：不经过本 Dart 服务的 invoke。
      engine.datasetName = 'B.gs3d';
      engine.datasetKind = 'file';
      await refresh(service, engine, wantName: 'B.gs3d', wantKind: 'file');
      expect(
        service.datasetLabel,
        'B.gs3d',
        reason:
            '数据集身份必须以原生一致性快照为准；_datasetPath 只在 UI 自己的 '
            'invoke 里更新，所以外部换数据后标签还停在 A.gs3d。',
      );
    });

    test('外部载入但原生叫不出名字时，宁可显示未知也不得沿用旧名', () async {
      final engine = enginePublishing();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: UnsupportedPresentSurfaceBinder(),
      );
      addTearDown(service.dispose);
      await service.initialize();

      engine.extraActions['dataset.load'] = {
        'ok': true,
        'state': <String, Object?>{'applied': true, 'path': r'D:\a\A.gs3d'},
      };
      service.invoke('dataset.load', {'path': r'D:\a\A.gs3d'});
      engine.datasetName = 'A.gs3d';
      engine.datasetKind = 'file';
      await refresh(service, engine, wantName: 'A.gs3d', wantKind: 'file');

      // 外部走合成数据：原生没有文件名，但 kind 说得很清楚 —— 名字必须降级。
      engine.datasetName = '';
      engine.datasetKind = 'synthetic';
      await refresh(service, engine, wantName: '', wantKind: 'synthetic');
      expect(
        service.datasetLabel.contains('A.gs3d'),
        isFalse,
        reason: '身份已变却认不出来时，显示旧名字比显示"未知"更危险',
      );
      expect(service.datasetLabel, '合成数据（无文件）');
    });

    test('卸载后必须回到「未加载」（真快照以前只发 ready，这条分支从未生效）', () async {
      final engine = enginePublishing();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: UnsupportedPresentSurfaceBinder(),
      );
      addTearDown(service.dispose);
      await service.initialize();

      engine.extraActions['dataset.load'] = {
        'ok': true,
        'state': <String, Object?>{'applied': true, 'path': r'D:\a\A.gs3d'},
      };
      service.invoke('dataset.load', {'path': r'D:\a\A.gs3d'});
      engine.datasetName = 'A.gs3d';
      engine.datasetKind = 'file';
      await refresh(service, engine, wantName: 'A.gs3d', wantKind: 'file');
      expect(service.datasetLabel, 'A.gs3d');

      // dataset.unload：原生 has_dataset 变 false，名字不能再是 A.gs3d。
      engine.datasetName = '';
      engine.datasetKind = '';
      engine.hasDataset = false;
      await refresh(service, engine, wantName: '', wantKind: '');
      expect(
        service.datasetLabel,
        '未加载',
        reason:
            '旧实现读的是 diagnostics["has_dataset"]，而 C-ABI 快照只发 "ready"，'
            '所以真引擎上这个分支从未命中，卸载后依旧显示旧数据集名。',
      );
    });
  });

  group('清单 1/2/3 Android 零拷贝呈现生命周期', () {
    test('平台报告 Surface 失效后，服务不得继续按纹理通路请求帧', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = await boot(engine, binder);
      expect(service.zeroCopyPresent, isTrue, reason: '前置：纹理已接管');

      // 合成器丢弃 Surface（切后台）：平台层已经不能再用这个纹理了。
      binder.emitSurfaceLost();
      await Future<void>.delayed(Duration.zero);
      expect(
        service.zeroCopyPresent,
        isFalse,
        reason:
            '服务必须订阅平台 → Dart 的 Surface 失效通知并退回 RGBA 回读；'
            '现在 Dart 根本不知道纹理已被回收（textureId 原样留着）。',
      );

      // 恢复：必须重新 attach，而且只 attach 一次。
      binder.emitSurfaceRestored();
      await Future<void>.delayed(Duration.zero);
      await service.renderNextFrame();
      expect(
        service.zeroCopyPresent,
        isTrue,
        reason: 'Surface 重建后必须重新接管，否则永久停在回读路径',
      );
    });

    test('attach 在途时 shutdown：完成后必须解绑，且不得提前释放引擎', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder()..deferAttach = true;
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      await service.initialize();
      service.requestSize(const ui.Size(800, 600), pixelRatio: 1.5);
      unawaited(service.renderNextFrame()); // attach 卡在 await 上
      await Future<void>.delayed(Duration.zero);
      expect(binder.attachCount, 1, reason: '前置：attach 已发出');

      service.shutdown(); // 此刻 _textureId 仍是 null
      binder.attachGate.complete(42); // 平台随后真的建出了纹理
      await Future<void>.delayed(Duration.zero);

      expect(
        binder.detachCount,
        1,
        reason:
            '在途 attach 完成后留下的纹理必须被解绑，否则纹理泄漏，'
            '而 Kotlin 侧还攥着已经释放的引擎句柄。',
      );
      expect(
        engine.disposeCount,
        0,
        reason: 'nativeClearSurface 需要有效句柄：引擎必须排在解绑之后释放',
      );
    });

    test('restored 带纹理 id 时必须**认领**而不是再 attach 一次（真机实测暴露）', () async {
      // 设备现场：Kotlin 的 onSurfaceCreated 已经自己把引擎重挂到同一个 producer，
      // Dart 又发一次 attach → 3 次前后台切换产生 6 次 native attach、
      // 纹理 id 一路变（2→3→4）。带 id 的 restored 应该直接认领。
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder(textureId: 7);
      final service = await boot(engine, binder);
      expect(service.zeroCopyPresent, isTrue);
      expect(binder.attachCount, 1);

      binder.emitSurfaceLost();
      await Future<void>.delayed(Duration.zero);
      expect(service.zeroCopyPresent, isFalse, reason: '前置：已退回回读');

      binder.emitSurfaceRestored(textureId: 42);
      await Future<void>.delayed(Duration.zero);

      expect(service.zeroCopyPresent, isTrue, reason: '认领平台给的纹理就该恢复零拷贝');
      expect(service.textureId, 42);
      expect(
        binder.attachCount,
        1,
        reason: '不得再建一个 producer——那正是实测出的双倍 attach',
      );
      expect(binder.detachCount, 0, reason: '认领路径不该释放任何东西');
    });

    test('接管失败后收到 restored（没有前置 lost）也必须能救回来', () async {
      // 真机场景：冷启动时 Surface 条子还没就绪，attach 被平台拒了；
      // 稍后平台报 restored。此时 _presentAttemptedExtent 里已经记着那个尺寸，
      // 不重置就会命中"同一尺寸只试一次"而永久停在回读通路。
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder()..unsupported = true;
      final service = await boot(engine, binder);
      expect(service.zeroCopyPresent, isFalse, reason: '前置：接管被平台拒绝');
      expect(binder.attachCount, 1);

      // 平台现在支持了，并且直接报恢复（没有先报失效）。
      binder.unsupported = false;
      binder.emitSurfaceRestored();
      await Future<void>.delayed(Duration.zero);
      await service.renderNextFrame();

      expect(
        service.zeroCopyPresent,
        isTrue,
        reason: 'restored 必须重新给一次接管机会，不能因为"这个尺寸试过"而永久放弃',
      );
      expect(binder.attachCount, 2);
    });

    test('resize 连续失败到上限：必须明确退回回读，并正经解绑平台纹理', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder()..failResize = true;
      final service = await boot(engine, binder);
      expect(service.zeroCopyPresent, isTrue);

      // 同一个失败尺寸连推三轮（每轮 requestSize + 出帧）。
      for (var attempt = 0; attempt < 3; attempt++) {
        service.requestSize(const ui.Size(900, 600), pixelRatio: 1.5);
        await service.renderNextFrame();
      }
      expect(binder.resizeCount, 3, reason: '每一轮都必须真的重试，不能失败一次就当完成');
      expect(
        service.zeroCopyPresent,
        isFalse,
        reason: '到上限必须退回 RGBA 回读，不能抱着坑的 Surface 继续声称零拷贝',
      );
      expect(
        binder.detachCount,
        1,
        reason: '主动退回时纹理**还在**平台侧，必须 detach（它会顺手 nativeClearSurface）',
      );
    });

    test('平台报失效时不得再调 detach：重复释放已回收的纹理是未定义行为', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = await boot(engine, binder);
      expect(service.zeroCopyPresent, isTrue);

      binder.emitSurfaceLost();
      await Future<void>.delayed(Duration.zero);
      expect(service.zeroCopyPresent, isFalse);
      expect(
        binder.detachCount,
        0,
        reason: 'lost 路径只能本地失效：平台已经自己解绑了，再 detach 就是重复释放',
      );

      // 恢复：必须重新接管，而且只重挂一次（不是每帧都挂）。
      binder.emitSurfaceRestored();
      await Future<void>.delayed(Duration.zero);
      await service.renderNextFrame();
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);
      expect(binder.attachCount, 2, reason: '恢复后只应重挂一次');

      // 此时纹理是活的：关闭必须走 detach。
      service.shutdown();
      await Future<void>.delayed(Duration.zero);
      expect(binder.detachCount, 1);
    });

    test('resize 失败后同尺寸必须能重试（不得当作已完成）', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder()..failResize = true;
      final service = await boot(engine, binder);
      expect(service.zeroCopyPresent, isTrue);

      service.requestSize(const ui.Size(900, 600), pixelRatio: 1.5);
      await service.renderNextFrame();
      expect(binder.resizeCount, 1, reason: '前置：下发过一次 resize');

      // 用户没有改窗口，只是系统重试/回前台后再次上报同样的尺寸。
      service.requestSize(const ui.Size(900, 600), pixelRatio: 1.5);
      await service.renderNextFrame();
      expect(
        binder.resizeCount,
        greaterThan(1),
        reason:
            '失败的 resize 不能被记成已完成：_presentWidth/_presentHeight 在 await '
            '之前就写入了，于是同尺寸命中 unchanged 提前返回，画面永久停在旧尺寸。',
      );
    });
  });
}
