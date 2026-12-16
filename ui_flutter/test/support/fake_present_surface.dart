import 'dart:async';

import 'package:ui_flutter/src/ffi/present_surface.dart';

/// 测试替身：记录纹理通路的调用序列，用于验证零拷贝接管/回退/释放。
class FakePresentSurfaceBinder implements PresentSurfaceBinder {
  FakePresentSurfaceBinder({this.textureId = 42});

  /// 返回的纹理 id；注意 0 是合法 id（Flutter 首个纹理就是 0）。
  int textureId;

  /// true 时 attach 抛异常（模拟设备/驱动不支持）。
  bool failAttach = false;

  /// true 时 attach 返回 null（平台层没有纹理通路）。
  bool unsupported = false;

  /// true 时 attach 挂起，直到 [attachGate] 完成（模拟「在途 attach」）。
  bool deferAttach = false;

  /// 配合 [deferAttach]：由测试决定 attach 何时真正返回。
  final Completer<int?> attachGate = Completer<int?>();

  /// true 时 resize 抛异常（模拟 `nativeAttachSurface` 失败 / Surface 重建失败）。
  bool failResize = false;

  /// true 时 detach 抛异常（模拟平台层已先一步回收纹理）。
  bool failDetach = false;

  /// 平台 → Dart 的 Surface 生命周期事件（实现 [PresentSurfaceBinder.surfaceEvents]）。
  ///
  /// 清单第 1 项要的就是这条通道：合成器丢弃/重建 Surface 时 Dart 必须知道，
  /// 否则会继续按已失效的纹理 id 请求帧（黑屏或停在旧画面）。
  /// 每个替身实例一个控制器：多个用例并发时不会互相注入事件。
  final StreamController<PresentSurfaceEvent> _events =
      StreamController<PresentSurfaceEvent>.broadcast();

  @override
  Stream<PresentSurfaceEvent> get surfaceEvents => _events.stream;

  void emitSurfaceLost() {
    callLog.add('surface-lost');
    _events.add(const PresentSurfaceEvent(PresentSurfaceSignal.lost));
  }

  /// [textureId] 为空 = 模拟旧 Kotlin / 平台不报 id，Dart 应退回自己重挂；
  /// 带了 id = 平台已把引擎重挂到同一个 producer，Dart 应直接认领。
  void emitSurfaceRestored({int? textureId}) {
    callLog.add(
      textureId == null ? 'surface-restored' : 'surface-restored($textureId)',
    );
    _events.add(
      PresentSurfaceEvent(PresentSurfaceSignal.restored, textureId: textureId),
    );
  }

  int attachCount = 0;
  int resizeCount = 0;
  int detachCount = 0;

  /// **有序**调用流水（不只是计数器）：呈现生命周期是时序问题，
  /// 「做了几次」看不出「顺序对不对」。格式固定为
  /// `attach(WxH)` / `attach-pending` / `attach->id` / `resize(WxH)` /
  /// `resize-fail` / `detach(id)` / `surface-lost` / `surface-restored`。
  final List<String> callLog = <String>[];
  final List<int> engineHandles = [];
  final List<(int, int)> attachSizes = [];
  final List<(int, int)> resizeSizes = [];
  int? detachedTextureId;

  @override
  Future<int?> attach({
    required int engineHandle,
    required int width,
    required int height,
    int? dxgiSharedHandle,
  }) async {
    attachCount++;
    engineHandles.add(engineHandle);
    if (failAttach) {
      callLog.add('attach-fail');
      throw StateError('surface fixture unavailable');
    }
    if (unsupported) {
      callLog.add('attach-unsupported');
      return null;
    }
    attachSizes.add((width, height));
    callLog.add('attach(${width}x$height)');
    if (deferAttach) {
      callLog.add('attach-pending');
      return attachGate.future.then((value) {
        callLog.add('attach->$value');
        return value;
      });
    }
    callLog.add('attach->$textureId');
    return textureId;
  }

  @override
  Future<void> resize({
    required int textureId,
    required int width,
    required int height,
  }) async {
    resizeCount++;
    resizeSizes.add((width, height));
    callLog.add('resize(${width}x$height)');
    if (failResize) {
      callLog.add('resize-fail');
      throw StateError('surface resize fixture failure');
    }
  }

  @override
  Future<void> detach({required int textureId}) async {
    detachCount++;
    detachedTextureId = textureId;
    callLog.add('detach($textureId)');
    if (failDetach) {
      callLog.add('detach-fail');
      throw StateError('surface detach fixture failure');
    }
  }

  /// 逐帧标记的调用流水（Windows 零拷贝通路每帧一次）。
  final List<int> markedFrames = <int>[];

  @override
  bool markFrame(int textureId) {
    markedFrames.add(textureId);
    return true;
  }
}
