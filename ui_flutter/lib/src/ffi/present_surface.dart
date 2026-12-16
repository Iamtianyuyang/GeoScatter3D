import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 零拷贝呈现通路的平台绑定（Android：Kotlin `SurfaceProducer`）。
///
/// 引擎把交换链直接 present 到 Flutter 提供的 Surface，合成器把它当成普通
/// Flutter 纹理层合成，因此不再需要「GPU 回读 RGBA → 上传纹理」这两步
/// （真机 1M 点 + 瓦片时约 14 ms/帧的 UI 端开销）。
///
/// 失败必须显式返回不可用（[attach] 返回 0 或抛异常），由服务回退到回读路径；
/// 不允许静默地假装纹理通路可用。
/// 零拷贝纹理的像素密度（真机 A/B 开关，`--dart-define=GS3D_PRESENT_DPR=…`）：
///
/// - `0`（默认）：按设备 dpr 建纹理。纹理像素与物理屏幕 1:1，点阵最锐；
/// - `> 0`：强制该倍率（例如 `1` 复现「逻辑像素纹理被合成器放大」的旧行为）；
/// - `< 0`：显式回退到逻辑像素。
///
/// 物理像素会让填充率按 dpr² 增长（Tab S7 上 ×4.5），慢 GPU 上需要权衡，
/// 因此留一个不重编译 Dart 代码就能切换的入口。
const String kPresentPixelRatioOverrideRaw = String.fromEnvironment(
  'GS3D_PRESENT_DPR',
);

/// 解析后的 [kPresentPixelRatioOverrideRaw]（无法解析时按 0 = 跟随设备 dpr）。
final double kPresentPixelRatioOverride =
    double.tryParse(kPresentPixelRatioOverrideRaw) ?? 0;

/// 把设备 dpr 折算成实际建纹理用的像素倍率（见 [kPresentPixelRatioOverride]）。
double presentPixelRatioFor(double devicePixelRatio) {
  if (kPresentPixelRatioOverride < 0) return 1;
  if (kPresentPixelRatioOverride > 0) return kPresentPixelRatioOverride;
  if (!devicePixelRatio.isFinite || devicePixelRatio <= 0) return 1;
  return devicePixelRatio;
}

/// 平台侧 Surface 的生命周期信号（Android 切后台 / 合成器重建）。
///
/// 清单第 1 项：Dart 必须知道纹理已经不能用了。今天它不知道：
/// 平台层 `onSurfaceCleanup` 回收了 Surface，Dart 仍按旧 `textureId`
/// 继续请求帧 → 黑屏或停在旧画面，而且永远转不回回读通路。
enum PresentSurfaceSignal {
  /// 暂时失效：合成器丢弃了 Surface（切后台）。纹理**不可再用**，
  /// 但平台层已经自己解绑了，Dart 不得再调 [PresentSurfaceBinder.detach]。
  lost,

  /// 已恢复：新的 Surface 就绪，可以重新 attach。
  restored,
}

/// 一次平台 Surface 事件：类型 + （恢复时）平台侧仍在用的纹理 id。
///
/// 为什么带 id：真机实测发现，平台 `onSurfaceCreated` 已经自己把引擎重挂到了
/// **同一个** producer 上；Dart 再发一次 attach 会让平台先 `release` 旧 producer
/// 再建一个新的——3 次前后台切换实测出 6 次 `surface attached`，纹理 id 一路
/// 变（2→3→4）。带上 id 后 Dart 直接认领，一次恢复只对应一次 native attach。
class PresentSurfaceEvent {
  const PresentSurfaceEvent(this.signal, {this.textureId});

  final PresentSurfaceSignal signal;

  /// 仅 `restored` 事件携带；null = 平台没告诉我们（旧 Kotlin / 无法确定），
  /// 此时 Dart 退回“自己重新 attach”的保守路径。
  final int? textureId;
}

abstract class PresentSurfaceBinder {
  /// 建立纹理通路，返回 Flutter 纹理 id；null 表示当前平台/设备不支持。
  ///
  /// **尺寸是物理像素**（Flutter `SurfaceProducer.setSize` 的语义）：
  /// 传逻辑像素会被合成器按 dpr 放大，点云发软。折算由调用方负责。
  ///
  /// 注意：**0 是合法的 Flutter 纹理 id**（注册表的首个纹理就是 0），
  /// 因此「不可用」必须用 null 表达，不能用 0 当哨兵值。
  Future<int?> attach({
    required int engineHandle,
    required int width,
    required int height,
    int? dxgiSharedHandle,
  });

  /// 视口尺寸变化（旋转/分屏）；实现方负责让底层 Surface 与交换链跟上。
  ///
  /// 同样以**物理像素**为单位（见 [attach]）。
  Future<void> resize({
    required int textureId,
    required int width,
    required int height,
  });

  /// 释放纹理通路（引擎句柄必须仍然有效）。
  Future<void> detach({required int textureId});

  /// 平台 → Dart 的 Surface 生命周期事件（见 [PresentSurfaceSignal]）。
  ///
  /// 必须是 **broadcast** 流（多处订阅不会互相偷事件）；
  /// 没有这条通路的平台（桌面/测试）返回空流，订阅它应是无害的。
  Stream<PresentSurfaceEvent> get surfaceEvents;

  /// 通知 Flutter「共享纹理有新内容」（Windows 零拷贝通路每帧一次）。
  ///
  /// 与 [attach] 的方向相反：Android 是平台建 Surface 交给引擎，引擎自己
  /// present；Windows 是引擎建可导出图像，由平台标记新帧后合成器才会重采样，
  /// 不标记就会一直显示第一帧。
  ///
  /// 返回 false 表示本通路不需要/不支持标记（Android 走 present 语义）。
  bool markFrame(int textureId) => true;
}

/// Android 实现：走 `com.geoscatter3d.ui_flutter/surface` 通道。
class PlatformPresentSurfaceBinder implements PresentSurfaceBinder {
  const PlatformPresentSurfaceBinder();

  static const MethodChannel _channel = MethodChannel(
    'com.geoscatter3d.ui_flutter/surface',
  );

  static final StreamController<PresentSurfaceEvent> _events =
      StreamController<PresentSurfaceEvent>.broadcast();

  static bool _handlerInstalled = false;

  /// 装一次就够：通道是全进程单例，重复安装会把前一个 handler 顶掉。
  /// 必须在 attach 之前也装好——平台可能在 attach 刚完成就报失效。
  static void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onSurfaceLost':
          _events.add(const PresentSurfaceEvent(PresentSurfaceSignal.lost));
        case 'onSurfaceRestored':
          final args = call.arguments;
          final id = args is Map ? args['textureId'] : null;
          _events.add(
            PresentSurfaceEvent(
              PresentSurfaceSignal.restored,
              textureId: id is num ? id.toInt() : null,
            ),
          );
      }
      // 这些是单向通知，没有返回值；未知方法名直接忽略（不假装成功）。
      return null;
    });
  }

  @override
  Future<int?> attach({
    required int engineHandle,
    required int width,
    required int height,
    int? dxgiSharedHandle,  // Android 走 SurfaceProducer，不需要 DXGI 句柄。
  }) async {
    _ensureHandler();
    final result = await _channel.invokeMapMethod<Object?, Object?>('attach', {
      'engineHandle': engineHandle,
      'width': width,
      'height': height,
    });
    final id = result?['textureId'];
    if (id is! num) return null;
    return id.toInt();
  }

  @override
  Future<void> resize({
    required int textureId,
    required int width,
    required int height,
  }) async {
    await _channel.invokeMethod<void>('resize', {
      'textureId': textureId,
      'width': width,
      'height': height,
    });
  }

  @override
  Future<void> detach({required int textureId}) async {
    await _channel.invokeMethod<void>('detach', {'textureId': textureId});
  }

  @override
  Stream<PresentSurfaceEvent> get surfaceEvents {
    _ensureHandler();
    return _events.stream;
  }

  /// Android：引擎自己 present 到 SurfaceProducer，不需要逐帧标记。
  @override
  bool markFrame(int textureId) => true;
}

/// 桌面/测试等没有 Flutter Texture 通路的平台：始终不可用。
class UnsupportedPresentSurfaceBinder implements PresentSurfaceBinder {
  const UnsupportedPresentSurfaceBinder();

  @override
  Future<int?> attach({
    required int engineHandle,
    required int width,
    required int height,
    int? dxgiSharedHandle,
  }) async => null;

  @override
  Future<void> resize({
    required int textureId,
    required int width,
    required int height,
  }) async {}

  @override
  Future<void> detach({required int textureId}) async {}

  /// 桌面/测试没有 Surface 失效这回事：空流，订阅无害。
  @override
  Stream<PresentSurfaceEvent> get surfaceEvents =>
      const Stream<PresentSurfaceEvent>.empty();

  /// 没有纹理，标记必然失败——如实返回 false，不假装成功。
  @override
  bool markFrame(int textureId) => false;
}

/// 按平台选择默认绑定。
PresentSurfaceBinder defaultPresentSurfaceBinder() {
  if (kIsWeb) return const UnsupportedPresentSurfaceBinder();
  if (Platform.isAndroid) return const PlatformPresentSurfaceBinder();
  /*
   * Windows 零拷贝：引擎导出 NT 共享句柄，平台只把它注册成 Flutter 纹理。
   *
   * 默认关闭（GS3D_PRESENT_ZEROCOPY=1 才启用）。这条通路依赖一组可选
   * Vulkan 扩展，失败形态是黑屏/撕裂而不是优雅降级，因此默认必须走
   * 久经验证的 RGBA 回读。
   */
  if (Platform.isWindows && zeroCopyPresentRequested()) {
    return const WindowsPresentSurfaceBinder();
  }
  return const UnsupportedPresentSurfaceBinder();
}

/// 零拷贝呈现是否被显式要求（`GS3D_PRESENT_ZEROCOPY=1`）。
bool zeroCopyPresentRequested() {
  final raw = Platform.environment['GS3D_PRESENT_ZEROCOPY'];
  return raw == '1' || raw == 'true';
}

/// Windows 实现：引擎导出 NT 共享句柄，这里交给 Flutter 的 TextureRegistrar。
///
/// 方向与 Android 相反。Android：平台建 Surface → 交给引擎 → 引擎自己 present。
/// Windows：引擎建可导出图像 → 导出 NT 句柄 → 平台注册成 Flutter 纹理，并且
/// **每帧**标记新帧，否则合成器一直显示第一帧。
///
/// 已知限制：窗口尺寸变化会 detach 并退回 RGBA 回读通路（见 [resize]）。
/// 纹理尺寸由引擎侧分配，改尺寸必须重建整条链路，属后续工作；静默拉伸是更糟
/// 的行为。
class WindowsPresentSurfaceBinder implements PresentSurfaceBinder {
  const WindowsPresentSurfaceBinder();

  static const MethodChannel _channel = MethodChannel(
    'com.geoscatter3d.ui_flutter/surface',
  );

  @override
  Future<int?> attach({
    required int engineHandle,
    required int width,
    required int height,
    int? dxgiSharedHandle,
  }) async {
    if (dxgiSharedHandle == null || dxgiSharedHandle == 0) return null;
    final result = await _channel.invokeMapMethod<Object?, Object?>('attach', {
      'engineHandle': engineHandle,
      'width': width,
      'height': height,
      'dxgiSharedHandle': dxgiSharedHandle,
    });
    final id = result?['textureId'];
    if (id is! num) return null;
    return id.toInt();
  }

  /// 不支持原地改尺寸：抛出让服务层 detach 并退回回读通路。
  @override
  Future<void> resize({
    required int textureId,
    required int width,
    required int height,
  }) async {
    throw UnsupportedError('Windows 零拷贝纹理不支持原地改尺寸，请 detach 后重建');
  }

  @override
  Future<void> detach({required int textureId}) async {
    await _channel.invokeMethod<void>('detach', {'textureId': textureId});
  }

  @override
  bool markFrame(int textureId) {
    // 每帧必须标记。不 await：单向通知，等它就是给帧链路加一次往返。
    unawaited(_channel.invokeMethod<void>('markFrame', {'textureId': textureId}));
    return true;
  }

  /// 零拷贝纹理的生命周期由引擎持有，平台侧不上报失效事件。
  @override
  Stream<PresentSurfaceEvent> get surfaceEvents =>
      const Stream<PresentSurfaceEvent>.empty();
}
