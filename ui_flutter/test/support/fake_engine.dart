import 'dart:ui' as ui;
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';

/// 测试替身：把「渲染线程异步出帧」建模为 request → publish → read 三步，
/// 默认 request 立即产生新帧（与渲染线程空闲时的真实行为一致）。
class FakeEngine implements Gs3dEngine {
  int disposeCount = 0, loadCount = 0, renderCount = 0, resetCount = 0;
  int requestCount = 0, readCount = 0;
  /// 同步出帧被调用的次数（回读通路每 tick 一次）。
  int syncFrameCount = 0;
  int sampleResult = 0;
  int? syntheticPoints;
  int? pointBudget;
  int? colormap;
  double? pointSize;
  List<(int, int)> sizes = [];
  final List<double> viewScales = [];
  Map<String, double>? input;
  (double, double, double, double)? background;
  Future<ui.Image?> Function()? render;

  /// true 时 request 不产生新帧，用于验证「渲染中不重复读、不报错」。
  bool stallFrames = false;

  int _sequence = 0;
  int _sourcePointCount = 10000;
  int _drawnPointCount = 10000;
  int _lodLevel = 0;
  int _lodLevelCount = 1;

  /// 模拟 LOD 生效：源点远大于绘制量。
  void setLodScenario({
    required int source,
    required int drawn,
    int level = 2,
    int levelCount = 4,
  }) {
    _sourcePointCount = source;
    _drawnPointCount = drawn;
    _lodLevel = level;
    _lodLevelCount = levelCount;
  }

  @override
  bool get isDisposed => disposeCount > 0;
  @override
  int get nativeHandle => 0;
  @override
  int get pointCount => _drawnPointCount;
  @override
  int get sourcePointCount => _sourcePointCount;
  @override
  int get drawnPointCount => _drawnPointCount;
  @override
  String get lastError => 'fixture native failure';

  /// 原生一致性快照里的数据集身份（清单第 5 项新增的**只读**字段）。
  ///
  /// `dataset_name`：文件数据集的用户可见名（bundle 为目录名），合成/示例为空；
  /// `dataset_kind`：`file` | `sample` | `synthetic`，未加载为空。
  /// 键名与真实引擎严格一致（`Gs3dEngineApi.cpp` / `EngineActions.cpp`）。
  String datasetName = '';
  String datasetKind = '';

  /// 数据集存在性（真引擎上 name/kind 都由它带条作读侧守卫，这里同构）。
  bool hasDataset = true;

  @override
  Map<String, dynamic> get diagnostics => {
    'has_dataset': hasDataset,
    'ready': hasDataset,
    // 与真实引擎一致：未加载时身份一律为空（读侧守卫，不是写入点清理）。
    'dataset_name': hasDataset ? datasetName : '',
    'dataset_kind': hasDataset ? datasetKind : '',
    'gpu': {'name': 'fixture GPU'},
    'fps': 58.5,
    'frame_time_ms': 17.1,
    'lod': {
      'source_points': _sourcePointCount,
      'drawn_points': _drawnPointCount,
      'level_index': _lodLevel,
      'level_count': _lodLevelCount,
    },
  };

  @override
  int loadSynthetic(int pointCount) {
    syntheticPoints = pointCount;
    loadCount++;
    // 与真实引擎同构：合成数据没有文件名，kind = synthetic。
    datasetName = '';
    datasetKind = 'synthetic';
    hasDataset = true;
    return sampleResult;
  }

  @override
  void setPointBudget(int maxPoints) {
    pointBudget = maxPoints;
  }

  @override
  void setColormap(int index) {
    colormap = index;
  }

  @override
  void setPointSize(double size) {
    pointSize = size;
  }

  @override
  int get frameSequence => _sequence;

  @override
  double get lastRenderMs => 4.5;

  @override
  void requestFrame() {
    requestCount++;
    if (!stallFrames) _sequence++;
  }

  /// 同步出帧：与真引擎同构——画出了一帧就推进序号并返回 true，
  /// 「静止跳帧」（[stallFrames]）时不推进、返回 false。
  @override
  bool renderFrameSync() {
    syncFrameCount++;
    if (stallFrames) return false;
    _sequence++;
    return true;
  }

  @override
  Future<ui.Image?> readFrame() {
    readCount++;
    return render?.call() ?? Future.value(null);
  }

  @override
  int loadSample() {
    loadCount++;
    return sampleResult;
  }

  @override
  void dispose() {
    disposeCount++;
  }

  @override
  void setViewScale(double scale) {
    viewScales.add(scale);
  }

  @override
  void setBackground(double r, double g, double b, [double a = 1.0]) {
    background = (r, g, b, a);
  }

  @override
  void resize(int width, int height) {
    sizes.add((width, height));
  }

  @override
  Future<ui.Image?> renderFrame() {
    renderCount++;
    return render?.call() ?? Future.value(null);
  }

  @override
  void resetCamera() {
    resetCount++;
  }

  /// 已下发的动作调用（名字 + 参数），用于断言服务层确实把动作交给了引擎。
  final List<(String, Map<String, Object?>)> actionCalls = [];

  /// 引擎动作表的替身行为：与 C++ `ActionRegistry` 一致：
  /// `camera.input` / `camera.reset` 已注册，其余返回 unknown_action。
  /// 不在这里复刻参数夹取等语义（那是 C++ 的唯一真相）。
  /// 引擎侧新增动作的模拟：名字 → 返回信封。用于证明 Dart 分发不再硬编码。
  final Map<String, Map<String, dynamic>> extraActions = {};

  Future<void>? backgroundWait;

  @override
  Future<Map<String, dynamic>> executeBackgroundAction(
    String name,
    Map<String, Object?> params,
  ) async {
    final wait = backgroundWait;
    if (wait != null) await wait;
    return executeAction(name, params);
  }

  @override
  Map<String, dynamic> executeAction(
    String name, [
    Map<String, Object?> params = const {},
  ]) {
    actionCalls.add((name, Map<String, Object?>.of(params)));
    final extra = extraActions[name];
    if (extra != null) return extra;
    switch (name) {
      case 'camera.input':
        input = {
          'rotDx': (params['rotDx'] as num? ?? 0).toDouble(),
          'rotDy': (params['rotDy'] as num? ?? 0).toDouble(),
          'panDx': (params['panDx'] as num? ?? 0).toDouble(),
          'panDy': (params['panDy'] as num? ?? 0).toDouble(),
          'scrollY': (params['scrollY'] as num? ?? 0).toDouble(),
        };
        return {
          'ok': true,
          'state': {'applied': true},
          'warnings': <String>[],
        };
      case 'camera.reset':
        resetCount++;
        return {
          'ok': true,
          'state': {'applied': true},
          'warnings': <String>[],
        };
      default:
        return {
          'ok': false,
          'code': 'unknown_action',
          'error': 'unknown action: $name',
        };
    }
  }

  @override
  List<Map<String, dynamic>> actionsList() => const [
    {'name': 'camera.input', 'summary': '增量相机输入', 'affinity': 'render'},
    {'name': 'camera.reset', 'summary': '相机复位', 'affinity': 'render'},
  ];

  @override
  Map<String, dynamic> actionDescribe(String name) => {
    'name': name,
    'summary': '测试动作',
    'affinity': 'render',
    'params_schema': {'type': 'object'},
    'result_schema': {'type': 'object'},
  };

  @override
  void cameraInput({
    double rotDx = 0,
    double rotDy = 0,
    double panDx = 0,
    double panDy = 0,
    double scrollY = 0,
  }) {
    input = {
      'rotDx': rotDx,
      'rotDy': rotDy,
      'panDx': panDx,
      'panDy': panDy,
      'scrollY': scrollY,
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('$invocation');
}
