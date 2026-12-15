import 'dart:async';
import 'dart:ui' as ui;

import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';

import 'fake_engine.dart';
import 'fake_present_surface.dart';

/// 一次采样的服务可观测状态。
class SurfaceSample {
  const SurfaceSample({
    required this.at,
    required this.zeroCopy,
    required this.textureId,
    required this.renderPath,
  });

  final String at;
  final bool zeroCopy;
  final int? textureId;
  final String renderPath;

  String get row =>
      '| `$at` | ${zeroCopy ? '纹理' : '回读'} | $textureId | $renderPath |';
}

/// 一个生命周期场景的完整轨迹：`#` 开头是**驱动器**发出的步骤标记，
/// 其余是 binder 侧的真实调用（顺序即证据）。
class SurfaceTrace {
  SurfaceTrace({required this.scenario, required this.trace, required this.samples});

  final String scenario;
  final List<String> trace;
  final List<SurfaceSample> samples;

  List<String> get binderCalls =>
      trace.where((e) => !e.startsWith('#')).toList();

  List<String> get steps => trace.where((e) => e.startsWith('#')).toList();

  /// 某个 binder 事件在轨迹里的下标（不存在返回 -1）。
  int indexOf(String event) => trace.indexOf(event);

  bool has(String event) => trace.contains(event);

  String get block => <String>[
    '### 场景 `$scenario`',
    '',
    '```',
    ...trace.map((e) => e.startsWith('#') ? e : '    $e'),
    '```',
    '',
    '| 步骤 | 通路 | textureId | renderPath |',
    '|---|---|---|---|',
    ...samples.map((s) => s.row),
    '',
  ].join('\n');
}

/// 确定性驱动 create/cleanup/created/resize/shutdown 序列，记录**调用顺序**。
///
/// 为什么要有序流水而不是计数器：呈现生命周期本质是时序问题——
/// 「detach 发生过」和「detach 发生在 attach 完成之后、引擎释放之前」
/// 是两个完全不同的结论，计数器分不出后者。
class SurfaceScenarioRunner {
  SurfaceScenarioRunner({
    FakeEngine? engine,
    FakePresentSurfaceBinder? binder,
  }) : engine = engine ?? FakeEngine(),
       binder = binder ?? FakePresentSurfaceBinder();

  final FakeEngine engine;
  final FakePresentSurfaceBinder binder;
  final List<String> trace = <String>[];
  final List<SurfaceSample> samples = <SurfaceSample>[];

  int _drained = 0;
  GeoScatter3dService? _service;

  void _drain() {
    for (; _drained < binder.callLog.length; _drained++) {
      trace.add(binder.callLog[_drained]);
    }
  }

  void _sample(String at) {
    final service = _service;
    if (service == null) return;
    samples.add(
      SurfaceSample(
        at: at,
        zeroCopy: service.zeroCopyPresent,
        textureId: service.textureId,
        renderPath: service.renderPath,
      ),
    );
  }

  Future<void> _step(String name, Future<void> Function() body) async {
    trace.add('#$name');
    await body();
    _drain();
    _sample(name);
  }

  Future<void> _boot() async {
    final service = GeoScatter3dService(
      engine: engine,
      presentBinder: binder,
    );
    _service = service;
    await service.initialize();
  }

  Future<void> _size(double w, double h, {double dpr = 1.5}) async {
    _service!.requestSize(ui.Size(w, h), pixelRatio: dpr);
  }

  Future<void> _pump() => _service!.renderNextFrame();

  /// 只启动不等待：用来制造「attach 在途」的窗口。
  void _pumpNoAwait() => unawaited(_service!.renderNextFrame());

  Future<void> _settle() => Future<void>.delayed(Duration.zero);

  /// `shutdown()` 里的解绑看起来是 `unawaited` 的，但 `_releasePresent` 的函数体
  /// 在**第一个 await 之前同步执行**，所以 `detach()` 在 `shutdown()` 返回前就已进流水。
  /// 这里仍让出一个微任务只是防飘（实测：删掉这个 await 用例依旧全绿，
  /// 所以我先前写的“不让出就会漏记 detach”是错的，已按负例结果修正）。
  Future<void> _shutdown() async {
    _service!.shutdown();
    await Future<void>.delayed(Duration.zero);
  }

  Future<SurfaceTrace> run(String scenario) async {
    trace.clear();
    samples.clear();
    switch (scenario) {
      case 'happy':
        await _step('init', _boot);
        await _step('size-800x600@1.5', () => _size(800, 600));
        await _step('pump', _pump);
        await _step('shutdown', _shutdown);
      case 'background':
        await _step('init', _boot);
        await _step('size-800x600@1.5', () => _size(800, 600));
        await _step('pump', _pump);
        await _step('surface-lost', () async => binder.emitSurfaceLost());
        await _step('settle', _settle);
        await _step('pump-after-lost', _pump);
        await _step('surface-restored', () async => binder.emitSurfaceRestored());
        await _step('settle', _settle);
        await _step('pump-after-restored', _pump);
        await _step('shutdown', _shutdown);
      case 'rotate-fail':
        await _step('init', _boot);
        await _step('size-800x600@1.5', () => _size(800, 600));
        await _step('pump', _pump);
        binder.failResize = true;
        await _step('size-900x600(fail)', () => _size(900, 600));
        await _step('pump', _pump);
        await _step('size-900x600(retry)', () => _size(900, 600));
        await _step('pump', _pump);
        await _step('shutdown', _shutdown);
      case 'close-while-attaching':
        binder.deferAttach = true;
        await _step('init', _boot);
        await _step('size-800x600@1.5', () => _size(800, 600));
        await _step('pump-started-not-awaited', () async => _pumpNoAwait());
        await _step('settle', _settle);
        await _step('shutdown', _shutdown);
        await _step(
          'attach-resolves-42',
          () async => binder.attachGate.complete(42),
        );
        await _step('settle', _settle);
      default:
        throw ArgumentError('未知场景：$scenario');
    }
    return SurfaceTrace(
      scenario: scenario,
      trace: List<String>.of(trace),
      samples: List<SurfaceSample>.of(samples),
    );
  }
}

/// 全部场景（顺序即文档里的叙述顺序）。
const List<String> kSurfaceScenarios = <String>[
  'happy',
  'background',
  'rotate-fail',
  'close-while-attaching',
];
