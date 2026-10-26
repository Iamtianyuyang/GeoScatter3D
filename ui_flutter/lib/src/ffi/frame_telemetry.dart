import 'dart:core';

/// 帧率与耗时遥测（单一职责单元）。
///
/// 原先这些读数散落在 `GeoScatter3dService` 的 7 个字段与 6 处更新里：两个
/// `Stopwatch`、窗口帧数、fps、帧间隔、原生渲染耗时、present 刷新节拍，分别
/// 在初始化、暂停、诊断回读、零拷贝通路、回读通路、释放六处被改动。要判断
/// HUD 上那个数字从哪来，必须把六处拼齐——这正是状态中枢膨胀的典型形态。
/// 现在计时语义只在本类。
///
/// 两条取帧通路的分工不同，是有意保留的：
/// - 回读通路：帧间隔由本地 `frameClock` 量出（含 GPU 提交 + 像素回读），
///   fps 用 500ms 窗口内的出帧数折算；
/// - 零拷贝通路：不逐帧回读，改为周期性从引擎诊断读取（见
///   [applyEngineDiagnostics]），此时本地帧间隔不再有意义。
///
/// 时钟可注入，因此窗口折叠与节拍可用假时钟直接验证，不必等真实 500ms。
class FrameTelemetry {
  FrameTelemetry({
    Stopwatch? fpsClock,
    Stopwatch? frameClock,
    this.presentRefreshTicks = 30,
    this.fpsWindowMilliseconds = 500,
  }) : _fpsClock = fpsClock ?? Stopwatch(),
       _frameClock = frameClock ?? Stopwatch();

  /// present 通路下每多少个 tick 刷一次遥测（一次 FFI JSON 往返）。
  final int presentRefreshTicks;

  /// fps 统计窗口长度；太短读数抖动，太长响应迟钝。
  final int fpsWindowMilliseconds;

  final Stopwatch _fpsClock;
  final Stopwatch _frameClock;

  int _windowFrames = 0;
  int _presentTicks = 0;
  double _fps = 0;
  double _frameTimeMs = 0;
  double _renderTimeMs = 0;

  /// 滚动窗口折算出的帧率。
  double get fps => _fps;

  /// 本地量到的帧间隔（毫秒）；present 通路下由引擎诊断回填。
  double get frameTimeMs => _frameTimeMs;

  /// 原生渲染线程报告的帧耗时（毫秒）。
  double get renderTimeMs => _renderTimeMs;

  /// 启动计时（引擎就绪后调用一次）。
  void start() {
    _fpsClock.start();
    _frameClock.start();
  }

  /// 停止计时（释放路径）。
  void stop() {
    _fpsClock.stop();
    _frameClock.stop();
  }

  /// 暂停：丢弃窗口并**停表**。
  ///
  /// 必须停表：只归零而继续跑的话，恢复后的首帧会把整段后台时间算进
  /// fps 分母（1 帧 / 3s ≈ 0.3fps），HUD 会出现一个假低的帧率，直到下一个
  /// 窗口才恢复正常。
  void pause() {
    _windowFrames = 0;
    _fpsClock.stop();
    _frameClock.stop();
    _fpsClock.reset();
    _frameClock.reset();
  }

  /// 恢复：窗口从零重新计时，不沿用暂停前的任何读数。
  void resume() {
    _windowFrames = 0;
    _fpsClock.reset();
    _frameClock.reset();
    _fpsClock.start();
    _frameClock.start();
  }

  /// 回读通路：发布了一帧。[nativeRenderMs] 取引擎报告的渲染耗时。
  ///
  /// 只负责时序测量，不碰帧计数与 LOD 刷新（那属于帧管线，留在调用方）。
  void onFramePublished({required double nativeRenderMs}) {
    _frameTimeMs = _frameClock.elapsedMicroseconds / 1000;
    _frameClock.reset();
    _renderTimeMs = nativeRenderMs;
    _windowFrames++;
    if (_fpsClock.elapsedMilliseconds >= fpsWindowMilliseconds) {
      _fps = _windowFrames * 1000000 / _fpsClock.elapsedMicroseconds;
      _windowFrames = 0;
      _fpsClock.reset();
    }
  }

  /// 零拷贝通路：推进一个 tick，返回本 tick 是否该刷新遥测。
  bool onPresentTick() {
    _presentTicks++;
    return _presentTicks % presentRefreshTicks == 0;
  }

  /// 纹理接管发生后重新开始计数（尺寸变化会重建交换链，旧节拍无意义）。
  void resetPresentTicks() {
    _presentTicks = 0;
  }

  /// 用引擎诊断覆盖读数。非正值表示该字段本次没数据，保持上一次的读数。
  ///
  /// [nativeFrameTimeMs] 是内核报告的渲染耗时，落到 [renderTimeMs]；
  /// [fps] 存在时顺带折算出帧间隔，避免 HUD 两个数字互相矛盾。
  void applyEngineDiagnostics({double? fps, double? nativeFrameTimeMs}) {
    if (fps != null && fps > 0) {
      _fps = fps;
      _frameTimeMs = 1000 / fps;
    }
    if (nativeFrameTimeMs != null && nativeFrameTimeMs > 0) {
      _renderTimeMs = nativeFrameTimeMs;
    }
  }
}
