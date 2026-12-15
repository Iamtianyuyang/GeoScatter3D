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
  int _lastFrameSequence = -1;
  double _fps = 0;
  double _frameTimeMs = 0;
  double _renderTimeMs = 0;

  /// 最近一次"确实出过帧"的证据时刻（相对 [_fpsClock]）；<0 = 从未出帧。
  /// 两条通路都会更新它：回读通路在 [onFramePublished]，
  /// 零拷贝通路在 [applyEngineDiagnostics]（那条路不逐帧回读，引擎诊断就是证据）。
  int _lastEvidenceUs = -1;

  /*
   * 滚动窗口折算出的帧率。
   *
   * 超过一个窗口没有新帧就报 0：静止跳帧（B2/B2b）之后画面不动时**根本不出帧**，
   * 而 `_fps` 只在出帧时更新 —— 原样读它就会在"一帧都没画"的时候继续显示
   * "39 fps"（真机实测：帧计数停在 83，fps 冻结 8 秒不变）。
   * 那不是"帧率很低"，是拿陈旧值冒充当前事实，违反读数诚实性。
   */
  double get fps {
    if (_fps <= 0 || _lastEvidenceUs < 0) {
      return 0;
    }
    // 两倍窗口：present 通路是每 N 个 tick 才读一次诊断（可能贴近一个窗口），
    // 用一倍边界会在正常刷新节奏上抖出假 0。
    if (_fpsClock.elapsedMicroseconds - _lastEvidenceUs >
        fpsWindowMilliseconds * 2000) {
      return 0;
    }
    return _fps;
  }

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
    _lastEvidenceUs = -1;
    _windowFrames = 0;
    _fpsClock.stop();
    _frameClock.stop();
    _fpsClock.reset();
    _frameClock.reset();
  }

  /// 恢复：窗口从零重新计时，不沿用暂停前的任何读数。
  void resume() {
    _lastEvidenceUs = -1; // 恢复后不许沿用暂停前的帧率读数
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
    // 必须在窗口折叠之后记录：比较的是同一个时钟基准。
    _lastEvidenceUs = _fpsClock.elapsedMicroseconds;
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
  void applyEngineDiagnostics({
    double? fps,
    double? nativeFrameTimeMs,
    int? frameSequence,
  }) {
    /*
     * 这里**不**把 fps=0 当成"引擎说现在 0 帧"：0 在这条通路上历史含义是
     * "本次没给数据"（现有用例钉着：不能让 HUD 因为一次空读数被打回 0）。
     * 静止时该报 0 由 [fps] getter 用"出帧证据"判定，两条通路同一规则，
     * 不把两种语义塞进同一个 0。
     */
    if (fps != null && fps > 0) {
      _fps = fps;
      _frameTimeMs = 1000 / fps;
    }
    if (nativeFrameTimeMs != null && nativeFrameTimeMs > 0) {
      _renderTimeMs = nativeFrameTimeMs;
    }
    if (frameSequence != null) {
      // 只有序号真的推进才算"刚出过一帧"。
      if (frameSequence > _lastFrameSequence) {
        _lastEvidenceUs = _fpsClock.elapsedMicroseconds;
      }
      _lastFrameSequence = frameSequence;
    } else if (fps != null && fps > 0) {
      _lastEvidenceUs = _fpsClock.elapsedMicroseconds;
    }
  }
}
