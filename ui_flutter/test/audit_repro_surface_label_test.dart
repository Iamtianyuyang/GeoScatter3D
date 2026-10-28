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
    Future<void> refresh(GeoScatter3dService service) async {
      for (var i = 0; i < 32; i++) {
        await service.renderNextFrame();
      }
    }

    test('UI 载入 A 后经 TCP/MCP 载入 B：标签不得停留在 A', () async {
      final engine = FakeEngine();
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
      engine.datasetEpoch = 1;
      await refresh(service);
      expect(service.datasetLabel, 'A.gs3d');

      // 外部进程（MCP / JSON-RPC）装载了 B：不经过本 Dart 服务的 invoke。
      engine.datasetName = 'B.gs3d';
      engine.datasetEpoch = 2;
      await refresh(service);
      expect(
        service.datasetLabel,
        'B.gs3d',
        reason:
            '数据集身份必须以原生一致性快照为准；_datasetPath 只在 UI 自己的 '
            'invoke 里更新，所以外部换数据后标签还停在 A.gs3d。',
      );
    });

    test('外部载入但原生叫不出名字时，宁可显示未知也不得沿用旧名', () async {
      final engine = FakeEngine();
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
      engine.datasetEpoch = 1;
      await refresh(service);

      // 合成数据/外部载入：原生没有文件名，但纪元变了 —— 名字必须降级为未知。
      engine.datasetName = '';
      engine.datasetEpoch = 2;
      await refresh(service);
      expect(
        service.datasetLabel.contains('A.gs3d'),
        isFalse,
        reason: '身份已变却认不出来时，显示旧名字比显示"未知"更危险',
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
