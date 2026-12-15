import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// 视口呈现层契约（抽象类接口）。
///
/// 设计意图：`widgets/` 与 `layouts/` 只依赖本接口，不依赖 `ffi/` 目录下的
/// 具体实现。生产实现是 `GeoScatter3dService`（持有引擎与零拷贝纹理）；
/// 测试实现可以是纯内存替身。这样视口组件与原生传输层之间只有一条可审计的
/// 边，`scripts/check_engineering_guardrails.py` 会强制它。
///
/// 契约边界说明：
/// - 只暴露「呈现所需的只读状态 + 五类命令」；不暴露任何 GPU/Vulkan 句柄
///   （遵守 R2：图形句柄严禁穿透 UI 层）。
/// - [invoke] 是唯一的变更入口，动作名与 C++ 侧 `ActionRegistry`
///   保持同名（见 `docs/architecture-target.md`）。本契约**不含任何动作名、
///   参数映射或默认值**：参数按 JSON 值（bool/num/String/List）原样下发，
///   native 回读的 state 原样上抛，语义只有一份。
/// - [executeAction] 只是 [invoke] 的「抛异常便捷壳」（手势路径用），
///   不引入第二套语义。
/// - 生命周期由持有者负责：创建者调用 [dispose]。
abstract class ViewportController implements Listenable {
  /// 引擎是否可接受命令（已就绪、未失败、未释放）。
  bool get ready;

  /// 引擎初始化/运行失败原因；null 表示无错误。
  String? get error;

  /// 一行人类可读状态（HUD 用）。
  String get status;

  /// RGBA 回读通路的当前帧；零拷贝通路下通常为 null。
  ui.Image? get frame;

  /// Flutter 纹理 id；null 表示未接管零拷贝呈现（0 是合法 id）。
  int? get textureId;

  /// 当前取帧通路的展示名（HUD/诊断用）。
  String get renderPath;

  /// 当前数据集的可读名称，供文件栏和数据检查器使用。
  ///
  /// 引擎诊断里**没有**数据集名称字段（只有 `has_dataset`），因此这里反映的是
  /// "本 UI 通过哪个动作装载了什么"：内置示例 / 文件名 / `未加载`；若引擎里有
  /// 数据但不是本 UI 装的（例如通过 TCP 或 MCP 加载），如实显示为
  /// `外部加载（名称未知）`，不猜一个名字冒充真实读数。
  String get datasetLabel;

  /// 每次成功替换或卸载场景时递增，供依赖数据范围的表单复位。
  int get sceneVersion;

  int get frameNumber;

  /// 当前绘制点数。
  int get pointCount;

  /// 数据集源点数；无 LOD 时等于 [pointCount]。
  int get sourcePointCount;

  /// LOD 摘要（源点数远大于绘制量时才非空）。
  String get lodSummary;

  /// 调试用内核选取状态（tile/LOD 合成）。
  String get debugStats;

  double get fps;
  double get frameTimeMs;

  /// 原生渲染线程的帧耗时（毫秒）。
  double get renderTimeMs;

  /// GPU 设备名，来自原生 diagnostics 的 `gpu.name`（Vulkan physical_device_name）。
  /// null 表示尚未回读 —— 呈现层必须显示「未回读」，
  /// 不能拿 'Vulkan GPU' 这类占位串冒充设备事实（D-058）。
  String? get gpuName;

  /// 最近一次拾取结果（null = 还没点过）。
  ///
  /// 「未命中」是一次成功的查询、不是错误，因此 [PointPick.hit] 为 false 时
  /// 也要有这条记录（用来清空界面上的旧坐标），不能拿 null 混淆"没点过"。
  PointPick? get pickedPoint;

  /// 最近一次区域统计结果（null = 还没统计过）。
  RegionStats? get regionStats;

  /// 点选视口 -> `pick.point`。
  ///
  /// 入参是 **Flutter 逻辑像素**（`GestureDetector` 给的坐标）与当时的
  /// devicePixelRatio：原生 `pick_point` 用帧缓冲像素做屏幕投影比较
  /// （`world_to_screen(..., vp.width, vp.height)`），换算**只在这里做一次**，
  /// widget 侧不许再乘 dpr（设计稿 §7 的坐标系约束）。
  void pickAt(ui.Offset logicalPosition, {required double pixelRatio});

  /// 清掉拾取读数（关面板/换数据集时用）。
  /// 最近一次**命中**的屏幕位置（Flutter 逻辑像素），用于视口上的命中标记。
  ///
  /// 服务同时握着"引擎像素"与"逻辑像素"两套值，标记画在逻辑层：让 widget
  /// 自己再除一次 dpr 就会出现"150% 缩放下标记偏了"。null = 没有可显示的命中。
  ui.Offset? get pickMarker;

  /// 命中序号（每命中一次 +1）。标记动画的 key 用它：只编坐标的话，
  /// 同一位置重复命中拿到同一个 key → 同一个元素 → 动画不重播（清单第 6 项）。
  int get pickMarkerSerial;

  /// 让**屏幕坐标系**的拾取标记失效，但保留面板里的坐标读数。
  ///
  /// 相机一动、数据集一换，那个屏幕位置就不再指向命中的点；
  /// 而世界坐标读数仍然有效，所以不能用 [clearPick] 把两者一起抹掉。
  void invalidatePickMarker();

  void clearPick();

  /// 世界 XY 矩形统计 -> `measure.region_stats`。
  ///
  /// 注意语义：这四个值是**数据平面的世界坐标**，不是屏幕框选（稿 §6E）。
  Future<void> measureRegion({
    required double minX,
    required double maxX,
    required double minY,
    required double maxY,
  });

  /// 当前引擎诊断快照（缓存值，**不在 `build()` 里碰 FFI**）。
  ///
  /// 结构对齐 `diagnostics.get`：`camera` / `render` / `viewport` / `lod` /
  /// `gpu` / `budget` / `has_dataset`。未就绪时为空 Map。
  Map<String, Object?> get diagnostics;

  /// 文件操作或全量分析期间显示的进度说明。
  String? get activeOperation;

  /// 文件选择取消返回 null，不改变原数据。
  Future<ActionOutcome?> openDocument({bool folder = false});
  Future<ActionOutcome?> exportDocument(String format);

  /// 保存当前命中的点与最近一次区域统计，不改动点云文件。
  Future<ActionOutcome?> exportAnalysis();

  /// 初始化引擎；重复调用应幂等。
  Future<void> initialize({bool loadSample = true});

  /// 推进一帧（由 Ticker 驱动）。
  void renderNextFrame();

  /// 请求视口逻辑尺寸；[pixelRatio] 用于折算纹理物理像素。
  void requestSize(ui.Size size, {double pixelRatio = 1.0});

  /// 执行一个原子动作，返回统一结果（**不抛异常**）。
  ///
  /// 参数按 JSON 值原样下发（bool / num / String / List），因此 native 已支持的
  /// `render.set_value_clip.enabled`、`dataset.load.path` 等都能从 UI 表达；
  /// 这里不做类型翻译、不填默认值、不静默夹取。
  ///
  /// 失败不是异常而是 `ok == false` + [ActionOutcome.code]：`unknown_action` /
  /// `invalid_params` / `rejected` / `internal` / `engine_unavailable`。
  /// 成功时 [ActionOutcome.state] 是 native 回读后的权威状态。
  ActionOutcome invoke(String action, [Map<String, Object?> params = const {}]);

  /// [invoke] 的抛异常便捷壳：给不关心回包的手势/滚轮路径用。
  ///
  /// 语义与 [invoke] 完全一致（内部就是它），只是把失败映射成
  /// [UnsupportedError]（未注册）/ [ArgumentError]（参数非法）/ [StateError]。
  void executeAction(String action, [Map<String, Object?> params = const {}]);

  /// 应用生命周期切换：不可见时应暂停出帧。
  void setPaused(bool paused);

  /// 释放引擎与已接管资源；幂等。
  void shutdown();

  /// 释放监听者与自有资源；幂等。
  void dispose();
}

/// 一次动作调用的统一结果（呈现层类型，不带任何 FFI/句柄字段）。
///
/// 设计依据：「不伪装成功」——UI 只有在 `ok == true` 且拿到回读 [state] 之后
/// 才可以改「已应用」的显示值；失败必须把 [code] 与 [message] 原样呈现。
@immutable
class ActionOutcome {
  const ActionOutcome({
    required this.ok,
    this.code,
    this.message,
    this.state = const <String, Object?>{},
    this.warnings = const <String>[],
    this.evidence = const <String, Object?>{},
  });

  /// 从 native 的 JSON 信封构造（信封结构见 `src/ffi/EngineActions.cpp`）。
  factory ActionOutcome.fromEnvelope(Map<String, dynamic> envelope) {
    Map<String, Object?> asObjectMap(Object? value) => value is Map
        ? Map<String, Object?>.from(value)
        : const <String, Object?>{};
    return ActionOutcome(
      ok: envelope['ok'] == true,
      code: envelope['code'] as String?,
      message: (envelope['error'] ?? envelope['message']) as String?,
      state: asObjectMap(envelope['state']),
      warnings: <String>[
        if (envelope['warnings'] is List)
          ...?envelope['warnings'].cast<String>(),
      ],
      evidence: asObjectMap(envelope['evidence']),
    );
  }

  /// 引擎未就绪 / 已释放：明确失败，不是「没发生」。
  const ActionOutcome.unavailable(String why)
    : ok = false,
      code = 'engine_unavailable',
      message = why,
      state = const <String, Object?>{},
      warnings = const <String>[],
      evidence = const <String, Object?>{};

  final bool ok;

  /// 失败类别：`unknown_action` / `invalid_params` / `rejected` / `internal` /
  /// `engine_unavailable`。成功时为 null。
  final String? code;
  final String? message;

  /// native 回读到的权威状态（例如 `{'point_size': 2.4}`）。
  final Map<String, Object?> state;
  final List<String> warnings;

  /// 视觉证据等非状态载荷（例如 `frame.capture_png` 的 base64）。
  final Map<String, Object?> evidence;

  @override
  String toString() =>
      'ActionOutcome(ok: $ok, code: $code, message: $message, state: $state)';
}

/// 一次点拾取的投影结果（呈现层类型，字段对齐 `pick.point` 的 state）。
@immutable
class PointPick {
  const PointPick({
    required this.hit,
    this.x,
    this.y,
    this.z,
    this.value,
    this.screenX,
    this.screenY,
    this.failedMessage,
  });

  /// 由 `pick.point` 的回读 state 构造。
  factory PointPick.fromState(Map<String, Object?> state) {
    final point = state['point'];
    final screen = state['screen'];
    List<Object?>? list = point is List ? point : null;
    if (list != null && list.length < 4) list = null;
    final screenList = screen is List && screen.length >= 2 ? screen : null;
    double? numAt(List<Object?>? values, int index) =>
        values != null && values[index] is num
        ? (values[index]! as num).toDouble()
        : null;
    return PointPick(
      hit: state['hit'] == true,
      x: numAt(list, 0),
      y: numAt(list, 1),
      z: numAt(list, 2),
      value: numAt(list, 3),
      screenX: numAt(screenList, 0),
      screenY: numAt(screenList, 1),
    );
  }

  /// 查询本身失败（invalid_params / rejected）时带着原生原因。
  const PointPick.failed(String message)
    : hit = false,
      x = null,
      y = null,
      z = null,
      value = null,
      screenX = null,
      screenY = null,
      failedMessage = message;

  const PointPick.empty()
    : hit = false,
      x = null,
      y = null,
      z = null,
      value = null,
      screenX = null,
      screenY = null,
      failedMessage = null;

  final bool hit;
  final double? x;
  final double? y;
  final double? z;
  final double? value;

  /// 原生回读的屏幕坐标（帧缓冲像素），用于界面上画命中标记。
  final double? screenX;
  final double? screenY;

  /// 非 null 表示这次查询失败了（与"未命中"是两回事）。
  final String? failedMessage;

  bool get failed => failedMessage != null;
}

/// 一次区域统计的投影结果（字段对齐 `measure.region_stats` 的 state）。
@immutable
class RegionStats {
  const RegionStats({
    required this.count,
    required this.mean,
    required this.min,
    required this.max,
    required this.stdDev,
    required this.histogram,
    this.source,
    this.bounds,
    this.failedMessage,
  });

  factory RegionStats.fromState(Map<String, Object?> state) {
    double? real(String key) =>
        state[key] is num ? (state[key]! as num).toDouble() : null;
    final raw = state['histogram'];
    return RegionStats(
      count: state['count'] is num ? (state['count']! as num).toInt() : 0,
      mean: real('mean'),
      min: real('min'),
      max: real('max'),
      stdDev: real('std_dev'),
      histogram: <int>[
        if (raw is List)
          for (final bin in raw)
            if (bin is num) bin.toInt(),
      ],
      source: state['source'] as String?,
      // 原生把请求的矩形原样回显在 state.rect：界面用它，而不是回显自己发出去的值。
      bounds: _boundsOf(state['rect']),
    );
  }

  static (double, double, double, double)? _boundsOf(Object? raw) {
    if (raw is! Map) return null;
    final minX = raw['min_x'], maxX = raw['max_x'];
    final minY = raw['min_y'], maxY = raw['max_y'];
    if (minX is! num || maxX is! num || minY is! num || maxY is! num) {
      return null;
    }
    return (minX.toDouble(), maxX.toDouble(), minY.toDouble(), maxY.toDouble());
  }

  final int count;
  final double? mean;
  final double? min;
  final double? max;
  final double? stdDev;

  /// 5 档直方图（原生返回几档就显示几档）。
  final List<int> histogram;
  final String? source;

  /// 查询失败（invalid_params / rejected）。"区域内 0 个点"不算失败。
  const RegionStats.failed(String message)
    : count = 0,
      mean = null,
      min = null,
      max = null,
      stdDev = null,
      histogram = const <int>[],
      source = null,
      bounds = null,
      failedMessage = message;

  /// 回显用的矩形（世界坐标），由面板在发起时补上。
  final (double minX, double maxX, double minY, double maxY)? bounds;
  final String? failedMessage;

  bool get failed => failedMessage != null;

  RegionStats withBounds(double minX, double maxX, double minY, double maxY) =>
      RegionStats(
        count: count,
        mean: mean,
        min: min,
        max: max,
        stdDev: stdDev,
        histogram: histogram,
        source: source,
        bounds: (minX, maxX, minY, maxY),
      );

  bool get empty => count == 0;
}
