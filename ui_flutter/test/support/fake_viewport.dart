import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';

/// 一次 invoke 的记录（动作名 + 原样下发的参数）。
class ActionCall {
  ActionCall(this.action, this.params, [this.outcome]);

  final String action;
  final Map<String, Object?> params;

  /// 该次调用的返回信封。
  ///
  /// 只记动作名/参数无法证明"真有效果"：必须同时看到 ok 与回读 state，
  /// 否则 `ok=true` 会被当成生效证据（本轮契约明令禁止的那种自欺）。
  final ActionOutcome? outcome;
}

/// [ViewportController] 的内存替身：widget 测试用它观察动作与回读，
/// 不需要真的起 Vulkan 引擎。
class FakeViewport extends ChangeNotifier implements ViewportController {
  FakeViewport({
    this.ready = true,
    this.diagnosticsSnapshot,
    this.failure,
    this.datasetLabelText = 'terrain.gs3d',
    this.statusText,
    this.handler,
  });

  String? openPath;
  String? savePath;

  @override
  String? activeOperation;

  @override
  Future<ActionOutcome?> openDocument({bool folder = false}) async {
    final path = openPath;
    if (path == null) return null;
    final outcome = invoke('dataset.load', {'path': path});
    if (outcome.ok && outcome.state['applied'] != false) {
      final parts = path
          .split(RegExp(r'[/\\]'))
          .where((part) => part.isNotEmpty);
      switchScene({
        ...diagnostics,
        'has_dataset': true,
        'dataset_kind': 'file',
        'dataset_name': parts.lastOrNull ?? datasetLabelText,
      });
    }
    return outcome;
  }

  @override
  Future<ActionOutcome?> exportDocument(String format) async {
    if (savePath == null) return null;
    return invoke('dataset.export', {'path': savePath, 'format': format});
  }

  int analysisExports = 0;

  @override
  Future<ActionOutcome?> exportAnalysis() async {
    analysisExports++;
    if (savePath == null) return null;
    return ActionOutcome(ok: true, state: {'path': savePath});
  }

  final List<ActionCall> calls = <ActionCall>[];
  @override
  final bool ready;
  final ActionOutcome? failure;

  /// 可注入的"引擎行为"：返回回读 state 或拒绝信封，用来模拟原生语义。
  final ActionOutcome? Function(String action, Map<String, Object?> params)?
  handler;
  final String datasetLabelText;
  final String? statusText;
  Map<String, Object?>? diagnosticsSnapshot;

  @override
  ActionOutcome invoke(
    String action, [
    Map<String, Object?> params = const {},
  ]) {
    var result = handler?.call(action, params);
    if (result == null) {
      if (action == 'diagnostics.get') {
        // 真引擎的这个动作返回整份诊断快照，替身必须一致，否则面板测不到真路径。
        result = ActionOutcome(ok: true, state: diagnostics);
      } else {
        result =
            failure ?? const ActionOutcome(ok: true, state: {'applied': true});
      }
    }
    calls.add(ActionCall(action, Map<String, Object?>.of(params), result));
    return result;
  }

  @override
  void executeAction(String action, [Map<String, Object?> params = const {}]) =>
      invoke(action, params);

  @override
  Map<String, Object?> get diagnostics =>
      diagnosticsSnapshot ??
      const <String, Object?>{
        'has_dataset': true,
        'camera': {
          'azimuth_deg': 32.0,
          'elevation_deg': 18.0,
          'distance': 120.0,
          'fov_y_degrees': 60.0,
        },
        'viewport': {
          'width': 1600,
          'height': 900,
          'gpu_wait_ms': 1.2,
          'to_ui_ms': 0.4,
          'readback_bytes': 5662310,
        },
        'render': {
          'point_size': 1.5,
          'colormap_index': 6,
          'point_shape': 1,
          'value_clip_enabled': false,
        },
        'lod': {'level_index': 2, 'level_count': 6},
      };

  @override
  String get datasetLabel {
    final name = diagnosticsSnapshot?['dataset_name'];
    return name is String && name.isNotEmpty ? name : datasetLabelText;
  }

  @override
  int sceneVersion = 0;

  void switchScene(Map<String, Object?> snapshot) {
    sceneVersion++;
    diagnosticsSnapshot = snapshot;
    clearPick();
    regionStats = null;
    notifyListeners();
  }

  @override
  String? get error => null;
  @override
  double get fps => 59.6;
  @override
  double get frameTimeMs => 16.8;
  @override
  double get renderTimeMs => 2.4;
  @override
  ui.Image? get frame => frameImage;
  @override
  int get frameNumber => 128;
  @override
  String? get gpuName => 'NVIDIA GeForce RTX 4070';
  @override
  String get lodSummary => '12.4 万 / 3.9 万 点';
  @override
  int get pointCount => 39000;
  @override
  int get sourcePointCount => 124000;
  @override
  String get renderPath => frameImage == null ? '零拷贝纹理' : 'RGBA 回读';
  @override
  String get status => statusText ?? (ready ? '就绪' : '正在初始化…');
  @override
  String get debugStats => '';
  @override
  int? get textureId => frameImage == null ? 3 : null;
  @override
  PointPick? pickedPoint;

  @override
  RegionStats? regionStats;

  /// 最近一次拾取用的屏幕坐标与比例（DPI 换算断言靠它）。
  (double x, double y, double scale)? lastPickPx;

  @override
  void pickAt(ui.Offset logicalPosition, {required double pixelRatio}) {
    // 与真实服务同构：换算成引擎视口像素后交给动作。
    final scale = presentScale ?? 1.0;
    final outcome = invoke('pick.point', <String, Object?>{
      'x': logicalPosition.dx * scale,
      'y': logicalPosition.dy * scale,
      'tolerance': 14 * scale,
    });
    lastPickPx = (
      logicalPosition.dx * scale,
      logicalPosition.dy * scale,
      scale,
    );
    pickedPoint = outcome.ok
        ? PointPick.fromState(outcome.state)
        : PointPick.failed(outcome.message ?? outcome.code ?? '拾取失败');
    final hit = pickedPoint?.hit == true;
    pickMarker = hit ? logicalPosition : null;
    // 与真实服务同构：每次命中都是一个新事件，序号单调前进。
    if (hit) pickMarkerSerial++;
    notifyListeners();
  }

  @override
  ui.Offset? pickMarker;

  @override
  int pickMarkerSerial = 0;

  /// 与真实服务同构：只抹掉屏幕标记，保留坐标读数。
  @override
  void invalidatePickMarker() {
    if (pickMarker == null) return;
    pickMarker = null;
    notifyListeners();
  }

  @override
  void clearPick() {
    pickedPoint = null;
    pickMarker = null;
    notifyListeners();
  }

  @override
  Future<void> measureRegion({
    required double minX,
    required double maxX,
    required double minY,
    required double maxY,
  }) async {
    final outcome = invoke('measure.region_stats', <String, Object?>{
      'min_x': minX,
      'max_x': maxX,
      'min_y': minY,
      'max_y': maxY,
    });
    regionStats = outcome.ok
        ? RegionStats.fromState(
            outcome.state,
          ).withBounds(minX, maxX, minY, maxY)
        : RegionStats.failed(outcome.message ?? outcome.code ?? '统计失败');
    notifyListeners();
  }

  /// 覆盖拾取换算比例（模拟零拷贝通路下的 dpr：present 通路引擎视口是物理像素）。
  double? presentScale;

  /// 视口替身帧：给了它就走 RGBA 回读通路（RawImage），
  /// 这样截图证据能拍到视口内容与**命中标记**（纹理通路拍不到画面）。
  ui.Image? frameImage;

  @override
  Future<void> initialize({bool loadSample = true}) async {}
  @override
  void renderNextFrame() {}
  @override
  void requestSize(ui.Size size, {double pixelRatio = 1.0}) {}
  @override
  void setPaused(bool paused) {}
  @override
  void shutdown() {}
}
