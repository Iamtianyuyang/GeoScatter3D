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
/// - [executeAction] 是唯一的变更入口，动作名与 C++ 侧 `ActionRegistry`
///   保持同名（见 `docs/architecture-target.md`）。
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

  /// 初始化引擎；重复调用应幂等。
  Future<void> initialize({bool loadSample = true});

  /// 推进一帧（由 Ticker 驱动）。
  void renderNextFrame();

  /// 请求视口逻辑尺寸；[pixelRatio] 用于折算纹理物理像素。
  void requestSize(ui.Size size, {double pixelRatio = 1.0});

  /// 执行一个原子动作。未实现的动作必须显式报错，不得静默成功。
  void executeAction(String action, [Map<String, double> values = const {}]);

  /// 应用生命周期切换：不可见时应暂停出帧。
  void setPaused(bool paused);

  /// 释放引擎与已接管资源；幂等。
  void shutdown();

  /// 释放监听者与自有资源；幂等。
  void dispose();
}
