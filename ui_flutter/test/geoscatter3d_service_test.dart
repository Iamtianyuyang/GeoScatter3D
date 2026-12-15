import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';
import 'support/fake_engine.dart';
import 'support/fake_present_surface.dart';

/// 只跟踪会排入渲染队列的诊断、点数查询和帧请求，精确断言次数与顺序。
class _TracingEngine extends FakeEngine {
  final calls = <String>[];
  Map<String, dynamic>? snapshot;

  @override
  Map<String, dynamic> get diagnostics {
    calls.add('diagnostics');
    return snapshot ?? super.diagnostics;
  }

  @override
  int get sourcePointCount {
    calls.add('source');
    return super.sourcePointCount;
  }

  @override
  int get drawnPointCount {
    calls.add('drawn');
    return super.drawnPointCount;
  }

  @override
  void requestFrame() {
    calls.add('request');
    super.requestFrame();
  }

  @override
  bool renderFrameSync() {
    calls.add('sync');
    return super.renderFrameSync();
  }
}

void main() {
  test('factory failure is explicit, never ready or a fake frame', () async {
    final service = GeoScatter3dService(
      createEngine: () async => throw StateError('no Vulkan'),
    );
    addTearDown(service.dispose);
    await service.initialize();
    expect(service.ready, isFalse);
    expect(service.error, contains('no Vulkan'));
    expect(service.frame, isNull);
  });
  test(
    'initialization is idempotent and borrowed engine is not destroyed',
    () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      await service.initialize();
      await service.initialize();
      expect(engine.loadCount, 1);
      expect(engine.background, (241 / 255, 243 / 255, 247 / 255, 1.0));
      expect(engine.colormap, 9);
      expect(engine.pointSize, 2.0);
      expect(service.ready, isTrue);
      expect(service.pointCount, 10000);
      service.dispose();
      expect(engine.disposeCount, 0);
    },
  );
  test(
    'shutdown before asynchronous creation releases the late owned engine',
    () async {
      final created = Completer<Gs3dEngine>();
      final engine = FakeEngine();
      final service = GeoScatter3dService(createEngine: () => created.future);
      final initializing = service.initialize();
      service.dispose();
      created.complete(engine);
      await initializing;
      expect(engine.disposeCount, 1);
      expect(engine.loadCount, 0);
    },
  );
  test('sample failure is not ready and shutdown is idempotent', () async {
    final engine = FakeEngine()..sampleResult = -3;
    final service = GeoScatter3dService(createEngine: () async => engine);
    await service.initialize();
    expect(service.error, contains('fixture native failure'));
    expect(service.ready, isFalse);
    service.shutdown();
    service.shutdown();
    service.dispose();
    expect(engine.disposeCount, 1);
  });
  test(
    'resize is deferred and coalesced; missing frame is not an error',
    () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(100, 100));
      service.requestSize(const ui.Size(320, 240));
      service.requestSize(const ui.Size(double.infinity, 240));
      expect(engine.sizes, isEmpty);
      await service.renderNextFrame();
      expect(engine.sizes, [(320, 240)]);
      // 引擎未回帧时不得当成致命错误，也不得伪造帧。
      expect(service.frame, isNull);
      expect(service.error, isNull);
      expect(engine.requestCount, greaterThanOrEqualTo(1));
    },
  );
  test(
    'no new sequence means no read and no error, only a sync render',
    () async {
      final engine = FakeEngine()..stallFrames = true;
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();
      final requests = engine.requestCount;
      await service.renderNextFrame();
      await service.renderNextFrame();
      expect(engine.readCount, 0);
      expect(service.error, isNull);
      expect(service.frame, isNull);
      /*
       * 回读通路每个 tick 都同步试画一帧（静止时内核直接返回「无变化」，
       * 一个像素都不画），但**不再**异步预约——那正是白送一个垂直同步的旧行为。
       */
      expect(engine.syncFrameCount, 2);
      expect(engine.requestCount, requests);
    },
  );
  test('published frame is decoded once and updates telemetry', () async {
    final engine = FakeEngine();
    final completer = Completer<ui.Image?>();
    engine.render = () => completer.future;
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();
    expect(service.frameNumber, 0);
    final rendering = service.renderNextFrame();
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(4, 4);
    picture.dispose();
    completer.complete(image);
    await rendering;
    expect(engine.readCount, 1);
    expect(service.frame, isNotNull);
    expect(service.frameNumber, 1);
    // 每个 tick 同步画一帧：解码一次、不重复读。
    expect(engine.syncFrameCount, 1);
    expect(engine.readCount, 1);
    // 帧所有权归服务：由 service.dispose() 释放，测试不重复 dispose。
  });
  test('pause and in-flight guard prevent extra frame reads', () async {
    final completing = Completer<ui.Image?>();
    final engine = FakeEngine()..render = () => completing.future;
    final service = GeoScatter3dService(engine: engine);
    await service.initialize();
    service.setPaused(true);
    await service.renderNextFrame();
    expect(engine.readCount, 0);
    service.setPaused(false);
    final rendering = service.renderNextFrame();
    await service.renderNextFrame();
    expect(engine.readCount, 1);
    service.dispose();
    completing.complete(null);
    await rendering;
  });
  test('启动与换数据各读一次诊断，合法零值不触发回退或卸载后的帧请求', () async {
    final engine = _TracingEngine();
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();
    expect(service.gpuName, 'fixture GPU');
    expect(service.fps, 0);
    expect(engine.calls, ['diagnostics', 'request']);

    engine.calls.clear();
    engine.setLodScenario(source: 50000, drawn: 1500);
    engine.extraActions['dataset.load_sample'] = {'ok': true};
    expect(service.invoke('dataset.load_sample').ok, isTrue);
    expect(service.sourcePointCount, 50000);
    expect(service.pointCount, 1500);
    expect(engine.calls, ['diagnostics', 'request']);

    engine.calls.clear();
    engine.snapshot = {
      'lod': {'source_points': 0, 'drawn_points': 0},
      'gpu': {'name': '  '},
    };
    engine.extraActions['dataset.unload'] = {'ok': true};
    expect(service.invoke('dataset.unload').ok, isTrue);
    expect(service.sourcePointCount, 0);
    expect(service.pointCount, 0);
    expect(service.gpuName, 'fixture GPU');
    expect(engine.calls, ['diagnostics']);
  });
  test('诊断缺失或点数无效时逐项回读，摘要和调试行使用同一组点数', () async {
    final engine = _TracingEngine()
      ..setLodScenario(source: 200, drawn: 27)
      ..snapshot = {
        'lod': {'drawn_points': 50.0, 'level_count': 2},
      };
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();
    expect(engine.calls, ['diagnostics', 'source', 'request']);
    expect(service.gpuName, isNull);
    expect(service.lodSummary, '50 / 200 点 · LOD 1/2');

    engine.extraActions['dataset.load_sample'] = {'ok': true};
    for (final bad in ['27', -1, 2.5, double.nan, double.infinity]) {
      engine.calls.clear();
      engine.snapshot = {
        'lod': {'source_points': 300, 'drawn_points': bad, 'level_count': 2},
      };
      expect(service.invoke('dataset.load_sample').ok, isTrue);
      expect(engine.calls, ['diagnostics', 'drawn', 'request'], reason: '$bad');
      expect(service.pointCount, 27);
      expect(service.lodSummary, '27 / 300 点 · LOD 1/2');
      expect(service.debugStats, endsWith('drawn=27'));
    }

    engine.calls.clear();
    engine.snapshot = {};
    expect(service.invoke('dataset.load_sample').ok, isTrue);
    expect(engine.calls, ['diagnostics', 'source', 'drawn', 'request']);
    expect(service.sourcePointCount, 200);
    expect(service.pointCount, 27);
    expect(service.lodSummary, isEmpty);
    expect(service.debugStats, isEmpty);
  });
  test('RGBA 首帧与第 30 帧各采样一次，保持本地帧率和原生渲染耗时', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final source = picture.toImageSync(2, 2);
    picture.dispose();
    addTearDown(source.dispose);
    final engine = _TracingEngine()..render = () async => source.clone();
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();
    for (var frame = 1; frame <= 30; frame++) {
      engine.calls.clear();
      engine.snapshot = {
        'lod': {'source_points': 100, 'drawn_points': frame},
        'fps': 9999,
        'frame_time_ms': 17.1,
      };
      await service.renderNextFrame();
      // 顺序反映真实调用序：先同步出帧，再（按需）回读诊断快照。
      expect(engine.calls, [
        'sync',
        if (frame == 1 || frame == 30) 'diagnostics',
      ], reason: '第 $frame 帧');
      expect(service.frameNumber, frame);
      expect(service.pointCount, frame < 30 ? 1 : 30);
      expect(service.renderTimeMs, 4.5);
      expect(service.fps, isNot(9999));
    }
  });
  test('回读失败后重试只请求当前场景，不重载样例或重新采样', () async {
    final engine = _TracingEngine()
      ..render = () async => throw StateError('解码失败');
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();
    await service.renderNextFrame();
    expect(service.error, contains('解码失败'));
    engine.calls.clear();
    await service.initialize();
    expect(service.ready, isTrue);
    expect(engine.loadCount, 1);
    expect(engine.calls, ['request']);
  });
  test('lod summary appears only when the source is scaled down', () async {
    final engine = FakeEngine();
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();
    // 10k 样例：绘制量等于源点，不显示 LOD 行。
    expect(service.lodSummary, isEmpty);
    expect(service.pointCount, 10000);
    expect(service.sourcePointCount, 10000);
  });
  test('lod summary reports drawn vs source and level', () async {
    final engine = FakeEngine()
      ..setLodScenario(
        source: 10000000,
        drawn: 393216,
        level: 5,
        levelCount: 6,
      );
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();
    expect(service.pointCount, 393216);
    expect(service.sourcePointCount, 10000000);
    expect(service.lodSummary, '39.3 万 / 1000 万 点 · LOD 6/6');
  });
  test('point count formatting uses chinese scales', () {
    expect(GeoScatter3dService.formatPointCount(9999), '9999');
    expect(GeoScatter3dService.formatPointCount(10000), '1.0 万');
    expect(GeoScatter3dService.formatPointCount(393216), '39.3 万');
    expect(GeoScatter3dService.formatPointCount(10000000), '1000 万');
    expect(GeoScatter3dService.formatPointCount(123456789), '1.2 亿');
  });
  test(
    'actions forward inputs and reject invalid or unknown requests',
    () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      expect(() => service.executeAction('camera.reset'), throwsStateError);
      await service.initialize();
      service.executeAction('camera.input', {'rotDx': 25, 'scrollY': 2});
      expect(engine.input!['rotDx'], 25);
      expect(engine.input!['scrollY'], 2);
      service.executeAction('camera.reset');
      expect(engine.resetCount, 1);
      expect(() => service.executeAction('missing'), throwsUnsupportedError);
      expect(
        () => service.executeAction('camera.input', {'rotDx': double.nan}),
        throwsArgumentError,
      );
      expect(service.ready, isTrue);
    },
  );

  test('动作表由引擎提供，Dart 不再硬编码动作名', () async {
    final engine = FakeEngine();
    final service = GeoScatter3dService(engine: engine);
    addTearDown(service.dispose);
    await service.initialize();

    // 引擎侧新增一个动作（模拟 C++ 注册表里新注册的 action）：
    // 旧实现会在 Dart 的 switch 里抛 UnsupportedError，因为那里没有它。
    engine.extraActions['dataset.export'] = {
      'ok': true,
      'state': {'applied': true},
      'warnings': <String>[],
    };
    service.executeAction('dataset.export', {'format': 1});
    expect(engine.actionCalls.last.$1, 'dataset.export');
    expect(engine.actionCalls.last.$2['format'], 1);

    // 未注册的动作由引擎报 unknown_action，服务层映射成 UnsupportedError。
    expect(() => service.executeAction('camera.bogus'), throwsUnsupportedError);
    // 引擎拒绝（code=rejected）映射成 StateError，不是 UnsupportedError。
    engine.extraActions['dataset.fail'] = {
      'ok': false,
      'code': 'rejected',
      'error': 'dataset.fail rejected (code -2)',
    };
    expect(
      () => service.executeAction('dataset.fail'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('code -2'),
        ),
      ),
    );
    // 引擎报 invalid_params 映射成 ArgumentError。
    engine.extraActions['camera.zoom'] = {
      'ok': false,
      'code': 'invalid_params',
      'error': 'camera.zoom: scale must be finite',
    };
    expect(() => service.executeAction('camera.zoom'), throwsArgumentError);
  });

  group('invoke：JSON 参数契约与三态结果（设计稿 §5 不伪装成功）', () {
    test('引擎不可用是 engine_unavailable，不抛也不静默成功', () async {
      final service = GeoScatter3dService(engine: FakeEngine());
      addTearDown(service.dispose);
      final outcome = service.invoke('camera.reset');
      expect(outcome.ok, isFalse);
      expect(outcome.code, 'engine_unavailable');
      expect(outcome.state, isEmpty);
    });

    test('未注册动作 -> unknown_action；非法参数 -> invalid_params', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();

      final unknown = service.invoke('no.such.action');
      expect(unknown.ok, isFalse);
      expect(unknown.code, 'unknown_action');

      engine.extraActions['render.set_point_shape'] = {
        'ok': false,
        'code': 'invalid_params',
        'error': 'render.set_point_shape: shape must be 0..3',
      };
      final rejected = service.invoke('render.set_point_shape', {'shape': 9});
      expect(rejected.ok, isFalse);
      expect(rejected.code, 'invalid_params');
      // 关键：shape=9 到了引擎但没被应用，Dart 也没替它"夹取"成合法值。
      expect(engine.actionCalls.last.$2['shape'], 9);
      expect(rejected.state, isEmpty, reason: '失败不许带回读状态，否则 UI 会以为生效');
    });

    test('bool / String / List 参数原样下发（稿 §6A 的解锁）', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();
      engine.extraActions['render.set_value_clip'] = {
        'ok': true,
        'state': {'value_clip_enabled': true, 'value_clip_min': 1.0},
      };
      engine.extraActions['dataset.load'] = {
        'ok': true,
        'state': {'applied': true, 'path': r'C:\data.gs3d'},
      };
      engine.extraActions['camera.look_at'] = {
        'ok': true,
        'state': {'applied': true},
      };

      final clip = service.invoke('render.set_value_clip', {
        'enabled': true,
        'min': 1.0,
        'max': 2.0,
      });
      expect(clip.ok, isTrue);
      expect(engine.actionCalls.last.$2['enabled'], isTrue);
      // 回读：UI 的最终显示值只能来自 state，不能来自本地猜测。
      expect(clip.state['value_clip_enabled'], isTrue);

      expect(
        service.invoke('dataset.load', {'path': r'C:\data.gs3d'}).ok,
        isTrue,
      );
      expect(engine.actionCalls.last.$2['path'], r'C:\data.gs3d');

      service.invoke('camera.look_at', {
        'position': <num>[1, 2, 3],
        'target': <num>[0, 0, 0],
      });
      expect(engine.actionCalls.last.$2['position'], <num>[1, 2, 3]);
    });

    test('数组里的 NaN 也拦在 ABI 之前，并回报 invalid_params', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();
      final calls = engine.actionCalls.length;
      final outcome = service.invoke('camera.look_at', {
        'position': <num>[double.nan, 0, 0],
      });
      expect(outcome.ok, isFalse);
      expect(outcome.code, 'invalid_params');
      expect(outcome.message, contains('position[0]'));
      expect(engine.actionCalls.length, calls, reason: '非法值不许下发给引擎');
    });

    test('diagnostics 是缓存快照，面板读它不再碰 FFI', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      expect(service.diagnostics, isEmpty, reason: '未就绪时不许有假读数');
      await service.initialize();
      expect(service.diagnostics, isNotEmpty);
      expect(service.diagnostics.containsKey('lod'), isTrue);
    });
  });

  group('拾取与区域统计（状态中枢是唯一换算点）', () {
    test('回读通路：引擎视口=逻辑像素，屏幕坐标不再乘 dpr', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(800, 600), pixelRatio: 2.5);
      engine.extraActions['pick.point'] = {
        'ok': true,
        'state': {
          'hit': true,
          'screen': <Object?>[400, 300],
          'point': <Object?>[1.0, 2.0, 3.0, 4.0],
        },
      };

      service.pickAt(const ui.Offset(400, 300), pixelRatio: 2.5);

      final call = engine.actionCalls.last;
      expect(call.$1, 'pick.point');
      expect(call.$2['x'], 400, reason: '未接管纹理时引擎就是逻辑像素');
      expect(call.$2['y'], 300);
      expect(call.$2['tolerance'], 14);
      expect(service.pickedPoint?.hit, isTrue);
      expect(service.pickedPoint?.x, 1.0);
      expect(service.pickedPoint?.value, 4.0);
    });

    test('零拷贝通路：按引擎视口/逻辑尺寸换算一次，dpr 不再重复乘', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(800, 600), pixelRatio: 1.5);
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);
      expect(binder.attachSizes.single, (1200, 900));

      engine.extraActions['pick.point'] = {
        'ok': true,
        'state': {
          'hit': false,
          'screen': <Object?>[600, 450],
          'point': null,
        },
      };
      service.pickAt(const ui.Offset(400, 300), pixelRatio: 1.5);

      final call = engine.actionCalls.last;
      expect(call.$2['x'], closeTo(600, 0.001), reason: '1200/800 = 1.5 只乘一次');
      expect(call.$2['y'], closeTo(450, 0.001));
      expect(call.$2['tolerance'], closeTo(21, 0.001));
    });

    test('不同 dpr 下同一屏幕分数落到引擎的同一相对位置', () async {
      // 引擎按自己的视口做屏幕投影，所以不变量是"分数一致"，不是"像素值一致"：
      // dpr 变了引擎总宽也变了。这条测试锁的就是"只换算一次"——
      // 若 widget 侧再乘一次 dpr，fraction 会随 dpr 漂移。
      Future<double> fractionAt(double dpr) async {
        final engine = FakeEngine();
        final binder = FakePresentSurfaceBinder();
        final service = GeoScatter3dService(
          engine: engine,
          presentBinder: binder,
        );
        addTearDown(service.dispose);
        await service.initialize();
        // 窗口逻辑尺寸固定，只有显示缩放变化 -> 引擎视口随 dpr 变。
        service.requestSize(const ui.Size(800, 600), pixelRatio: dpr);
        await service.renderNextFrame();
        engine.extraActions['pick.point'] = {
          'ok': true,
          'state': {
            'hit': false,
            'screen': <Object?>[0, 0],
            'point': null,
          },
        };
        service.pickAt(const ui.Offset(400, 300), pixelRatio: dpr);
        final engineWidth = binder.attachSizes.last.$1;
        return (engine.actionCalls.last.$2['x']! as double) / engineWidth;
      }

      for (final dpr in <double>[1.0, 1.25, 1.5, 2.0]) {
        expect(
          await fractionAt(dpr),
          closeTo(0.5, 0.002),
          reason: 'dpr=$dpr 时画面正中必须是引擎视口正中',
        );
      }
    });

    test('未命中是正常结果；查询失败才带原因', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();

      engine.extraActions['pick.point'] = {
        'ok': true,
        'state': {
          'hit': false,
          'screen': <Object?>[10, 10],
          'point': null,
        },
      };
      service.pickAt(const ui.Offset(10, 10), pixelRatio: 1);
      expect(service.pickedPoint?.hit, isFalse);
      expect(service.pickedPoint?.failed, isFalse, reason: '未命中不能当错误');
      expect(service.pickedPoint?.x, isNull);

      engine.extraActions['pick.point'] = {
        'ok': false,
        'code': 'rejected',
        'error': 'pick: no dataset',
      };
      service.pickAt(const ui.Offset(10, 10), pixelRatio: 1);
      expect(service.pickedPoint?.failed, isTrue);
      expect(service.pickedPoint?.failedMessage, 'pick: no dataset');

      service.clearPick();
      expect(service.pickedPoint, isNull);
    });

    test('measureRegion 逐字段对齐原生 state（含 5 档直方图）', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();
      engine.extraActions['measure.region_stats'] = {
        'ok': true,
        'state': <String, Object?>{
          'source': 'lod:2',
          'count': 1234,
          'mean': 42.5,
          'min': 1.0,
          'max': 99.0,
          'std_dev': 12.25,
          'histogram': <Object?>[10, 120, 604, 400, 100],
          // 真机 state 里带 rect（原生回显请求的矩形），界面用它而不是自己回填。
          'rect': <String, Object?>{
            'min_x': -5.0,
            'max_x': 5.0,
            'min_y': 0.0,
            'max_y': 10.0,
          },
        },
      };

      await service.measureRegion(minX: -5, maxX: 5, minY: 0, maxY: 10);

      final call = engine.actionCalls.last;
      expect(call.$1, 'measure.region_stats');
      expect(call.$2, {
        'min_x': -5.0,
        'max_x': 5.0,
        'min_y': 0.0,
        'max_y': 10.0,
      });
      final stats = service.regionStats!;
      expect(stats.count, 1234);
      expect(stats.mean, 42.5);
      expect(stats.min, 1.0);
      expect(stats.max, 99.0);
      expect(stats.stdDev, 12.25);
      expect(stats.histogram, <int>[10, 120, 604, 400, 100]);
      expect(stats.bounds, (-5.0, 5.0, 0.0, 10.0), reason: '范围来自原生 rect 回显');
      expect(stats.failed, isFalse);
    });

    test('统计在后台进行时不重复提交，关闭后丢弃迟到的结果', () async {
      final pending = Completer<void>();
      final engine = FakeEngine()..backgroundWait = pending.future;
      final service = GeoScatter3dService(engine: engine);
      await service.initialize();
      final operation = service.measureRegion(
        minX: 0,
        maxX: 1,
        minY: 0,
        maxY: 1,
      );
      expect(service.ready, isFalse);
      expect(service.activeOperation, '正在统计区域');
      await service.measureRegion(minX: 0, maxX: 2, minY: 0, maxY: 2);
      expect(service.regionStats, isNull);
      service.dispose();
      pending.complete();
      await operation;
      expect(
        engine.actionCalls.where((item) => item.$1 == 'measure.region_stats'),
        hasLength(1),
      );
      expect(service.regionStats, isNull);
    });

    test('统计被原生拒绝时是失败，不是"区域内 0 个点"', () async {
      final engine = FakeEngine();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(service.dispose);
      await service.initialize();
      engine.extraActions['measure.region_stats'] = {
        'ok': false,
        'code': 'invalid_params',
        'error': 'measure.region_stats: min_x must be < max_x',
      };
      await service.measureRegion(minX: 5, maxX: 1, minY: 0, maxY: 1);
      expect(service.regionStats?.failed, isTrue);
      expect(
        service.regionStats?.failedMessage,
        contains('min_x must be < max_x'),
      );
    });
  });

  group('零拷贝呈现通路', () {
    test('拿到视口尺寸后接管纹理，present 模式不再回读像素', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();
      expect(service.zeroCopyPresent, isFalse);

      service.requestSize(const ui.Size(320, 240));
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);
      expect(service.textureId, 42);
      expect(binder.attachCount, 1);
      expect(binder.attachSizes.single, (320, 240));
      // 纹理接管前仍需同步引擎宽高比（相机投影依赖它）。
      expect(engine.sizes, [(320, 240)]);

      final reads = engine.readCount;
      final requests = engine.requestCount;
      for (var i = 0; i < 5; i++) {
        await service.renderNextFrame();
      }
      // present 模式：每个 tick 推帧，但永不回读（frameSequence 不再变化）。
      expect(engine.readCount, reads);
      expect(engine.requestCount, requests + 5);
      expect(service.frame, isNull);
      expect(service.error, isNull);
    });

    test('present 每 30 tick 在请求下一帧前读一次诊断，随后通知 UI', () async {
      final engine = _TracingEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(320, 240));
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);

      expect(engine.calls, ['diagnostics', 'request', 'request']);
      engine.calls.clear();
      engine.setLodScenario(
        source: 1000000,
        drawn: 79400,
        level: 2,
        levelCount: 3,
      );
      service.addListener(() => engine.calls.add('notify'));
      final frameNumber = service.frameNumber;
      for (var i = 0; i < kPresentTelemetryTicks; i++) {
        await service.renderNextFrame();
      }
      expect(engine.calls, [
        ...List.filled(kPresentTelemetryTicks - 1, 'request'),
        'diagnostics',
        'request',
        'notify',
      ]);
      // 遥测（fps / 绘制点数 / LOD 摘要 / 帧计数）必须真的在动。
      expect(service.frameNumber, frameNumber + 1);
      expect(service.fps, 58.5);
      expect(service.frameTimeMs, closeTo(1000 / 58.5, 0.01));
      expect(service.pointCount, 79400);
      expect(service.sourcePointCount, 1000000);
      expect(service.lodSummary, contains('LOD 3/3'));
    });

    for (final legacy in [false, true]) {
      test(legacy ? '旧引擎沿用回读序号判断静止' : '纹理持续绘制时回读序号不变，帧率仍应更新', () async {
        final engine = _TracingEngine();
        final service = GeoScatter3dService(
          engine: engine,
          presentBinder: FakePresentSurfaceBinder(),
        );
        addTearDown(service.dispose);
        await service.initialize();
        service.requestSize(const ui.Size(320, 240));
        await service.renderNextFrame();
        expect(service.zeroCopyPresent, isTrue);
        final snapshot = engine.diagnostics;

        Future<double> sample(int completed) async {
          engine.snapshot = {
            ...snapshot,
            'frame_sequence': legacy ? completed : 7,
            if (!legacy) 'viewport': {'frames_rendered': completed},
          };
          // 暂停和恢复清空上一窗口的出帧记录，保留计数基线，无需等墙钟超时。
          service.setPaused(true);
          service.setPaused(false);
          for (var i = 0; i < kPresentTelemetryTicks; i++) {
            await service.renderNextFrame();
          }
          return service.fps;
        }

        expect(await sample(40), 58.5);
        expect(await sample(41), 58.5);
        expect(await sample(41), 0, reason: '静止后不能沿用诊断中的旧帧率');
        expect(await sample(42), 58.5);
      });
    }

    test('纹理 id 0 是合法 id，必须接管而不是当成不可用', () async {
      // 回归：Flutter 纹理注册表的首个纹理 id 就是 0；若用 0 当「不可用」哨兵，
      // 就会出现「Kotlin 已把引擎挂到 Surface、Dart 却走回读」的死屏状态。
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder(textureId: 0);
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(320, 240));
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);
      expect(service.textureId, 0);
      final reads = engine.readCount;
      await service.renderNextFrame();
      expect(engine.readCount, reads);
    });

    test('平台没有纹理通路时（attach 返回 null）保持回读', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder()..unsupported = true;
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(320, 240));
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isFalse);
      expect(service.textureId, isNull);
      final reads = engine.readCount;
      await service.renderNextFrame();
      expect(engine.readCount, greaterThan(reads));
    });

    test('纹理不可用时保持回读路径，并只记录一次', () async {
      final engine = FakeEngine();
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      final source = picture.toImageSync(2, 2);
      picture.dispose();
      // 每次读回一个新 clone（与真引擎一致）；clone 所有权归服务。
      engine.render = () async => source.clone();
      addTearDown(source.dispose);
      final failed = FakePresentSurfaceBinder()..failAttach = true;
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: failed,
      );
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(320, 240));
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isFalse);
      expect(failed.attachCount, 1);

      // 回读路径必须仍然工作（不得因纹理失败而主屏黑屏）。
      final reads = engine.readCount;
      await service.renderNextFrame();
      expect(engine.readCount, greaterThan(reads));
      expect(service.frame, isNotNull);
      expect(service.error, isNull);

      // 同一尺寸只尝试一次：后续 tick 不再反复调用平台层。
      await service.renderNextFrame();
      expect(failed.attachCount, 1);

      // 尺寸变化（旋转/分屏）后再给一次机会——此前只试一次会让一次失败永久失去纹理。
      service.requestSize(const ui.Size(640, 480));
      await service.renderNextFrame();
      expect(failed.attachCount, 2);
      expect(service.zeroCopyPresent, isFalse);
    });

    test('resize 在 present 模式下交给平台层，并同步引擎宽高比', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();
      service.requestSize(const ui.Size(320, 240));
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);

      service.requestSize(const ui.Size(640, 480));
      await service.renderNextFrame();
      expect(binder.resizeCount, 1);
      expect(binder.resizeSizes.single, (640, 480));
      expect(engine.sizes, [(320, 240), (640, 480)]);

      // 尺寸未变时不重复下发（避免每帧重建交换链）。
      service.requestSize(const ui.Size(640, 480));
      await service.renderNextFrame();
      expect(binder.resizeCount, 1);
    });

    test('纹理按物理像素建立，回读路径仍按逻辑像素', () async {
      // 回归：纹理尺寸用逻辑像素会被合成器放大到物理屏幕（Tab S7 上
      // 1204×704 → 2560×1600，点阵发软）；零拷贝通路必须按 dpr 折算。
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();

      service.requestSize(const ui.Size(1204, 704), pixelRatio: 2.125);
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);
      // (1204, 704) × 2.125 = (2558.5, 1496) → 四舍五入到整数像素。
      expect(binder.attachSizes.single, (2559, 1496));
      // 引擎视口必须与纹理同一坐标系（相机 aspect 与瓦片/LOD 像素门槛都用它）。
      expect(engine.sizes.last, (2559, 1496));
      // 像素汇率必须一起下发：内核的像素门槛按逻辑像素标定，物理像素不告知
      // 汇率会让投影像素整体放大 → 瓦片超预算被整层剔除（真机 10M 实测整屏空）。
      expect(engine.viewScales, [2.125]);

      // 尺寸变化（旋转/分屏）同样按物理像素下发。
      service.requestSize(const ui.Size(704, 1204), pixelRatio: 2.125);
      await service.renderNextFrame();
      expect(binder.resizeSizes.single, (1496, 2559));
      expect(engine.sizes.last, (1496, 2559));
      // 汇率未变不重复跨 FFI。
      expect(engine.viewScales, [2.125]);
    });

    test('接管失败后引擎视口必须退回逻辑像素', () async {
      // 否则回读帧会莫名变成 dpr² 像素（内存/填充率无谓×4.5）。
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder()..failAttach = true;
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();

      service.requestSize(const ui.Size(320, 240), pixelRatio: 2);
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isFalse);
      expect(binder.attachSizes, isEmpty);
      // 回读视口 → 尝试接管时的物理像素 + 汇率 → 失败后两者都必须退回。
      expect(engine.sizes, [(320, 240), (640, 480), (320, 240)]);
      expect(engine.sizes.last, (320, 240));
      expect(engine.viewScales, [2, 1]);
    });

    test('dpr 变化（显示缩放）会重试，但不重复下发相同纹理尺寸', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();

      service.requestSize(const ui.Size(320, 240), pixelRatio: 2);
      await service.renderNextFrame();
      expect(binder.attachCount, 1);

      // 同一逻辑尺寸 + 同一 dpr：不再往返平台层。
      service.requestSize(const ui.Size(320, 240), pixelRatio: 2);
      await service.renderNextFrame();
      expect(binder.attachCount, 1);
      expect(binder.resizeCount, 0);
      expect(engine.viewScales, [2]);
    });

    test('显示缩放变化（同尺寸、异 dpr）只重下汇率，不重建交换链', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();

      service.requestSize(const ui.Size(320, 240), pixelRatio: 2);
      await service.renderNextFrame();
      expect(binder.attachSizes.single, (640, 480));

      // dpr 变化但物理尺寸恰好相同（如 400×300 @2 → 320×240 @2.5）：
      // 汇率必须更新，交换链不重建。
      service.requestSize(const ui.Size(400, 300), pixelRatio: 1.6);
      await service.renderNextFrame();
      expect(engine.viewScales, [2, 1.6]);
      expect(binder.resizeCount, 0);
    });

    test('dispose 先解除纹理通路再释放引擎', () async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      await service.initialize();
      service.requestSize(const ui.Size(320, 240));
      await service.renderNextFrame();
      expect(service.zeroCopyPresent, isTrue);

      service.dispose();
      // detach 是异步的：等一拍确保已下发。
      await Future<void>.delayed(Duration.zero);
      expect(binder.detachCount, 1);
      expect(binder.detachedTextureId, 42);
      expect(service.textureId, isNull);
    });
  });
}
