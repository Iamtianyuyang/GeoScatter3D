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

  /// 当前数据集的可读名称（概览卡与面包屑尾节点用）。
  ///
  /// 引擎诊断里**没有**数据集名称字段（只有 `has_dataset`），因此这里反映的是
  /// "本 UI 通过哪个动作装载了什么"：内置示例 / 文件名 / `未加载`；若引擎里有
  /// 数据但不是本 UI 装的（例如通过 TCP 或 MCP 加载），如实显示为
  /// `外部加载（名称未知）`，不猜一个名字冒充真实读数。
  String get datasetLabel;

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

  String get gpuName;

  /// 当前引擎诊断快照（缓存值，**不在 `build()` 里碰 FFI**）。
  ///
  /// 结构对齐 `diagnostics.get`：`camera` / `render` / `viewport` / `lod` /
  /// `gpu` / `budget` / `has_dataset`。未就绪时为空 Map。
  Map<String, Object?> get diagnostics;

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

  /// 从 native 的 JSON 信封构造（信封结构见 `native/src/ffi/EngineActions.cpp`）。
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
