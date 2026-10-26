import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/frame_telemetry.dart';

/// 假时钟：让窗口折叠与节拍可以被直接验证，不必等真实 500ms 墙钟。
class FakeStopwatch implements Stopwatch {
  int _micros = 0;
  bool _running = false;

  void advance(int micros) {
    if (_running) _micros += micros;
  }

  @override
  bool get isRunning => _running;
  @override
  void start() => _running = true;
  @override
  void stop() => _running = false;
  @override
  void reset() => _micros = 0;
  @override
  int get elapsedMicroseconds => _micros;
  @override
  int get elapsedMilliseconds => _micros ~/ 1000;
  @override
  int get elapsedTicks => _micros;
  @override
  int get frequency => 1000000;
  @override
  Duration get elapsed => Duration(microseconds: _micros);
}

void main() {
  late FakeStopwatch fpsClock;
  late FakeStopwatch frameClock;
  late FrameTelemetry telemetry;

  setUp(() {
    fpsClock = FakeStopwatch();
    frameClock = FakeStopwatch();
    telemetry = FrameTelemetry(
      fpsClock: fpsClock,
      frameClock: frameClock,
      presentRefreshTicks: 4,
    )..start();
  });

  test('帧间隔由本地时钟量出，原生耗时单独记录', () {
    frameClock.advance(16000); // 16ms
    telemetry.onFramePublished(nativeRenderMs: 12.5);

    expect(telemetry.frameTimeMs, closeTo(16.0, 0.001));
    expect(telemetry.renderTimeMs, 12.5);
    // 窗口还没满，不该提前给出 fps。
    expect(telemetry.fps, 0);
  });

  test('fps 只在窗口满时折算，避免逐帧抖动', () {
    for (var i = 0; i < 30; i++) {
      frameClock.advance(16000);
      fpsClock.advance(16000);
      telemetry.onFramePublished(nativeRenderMs: 10);
    }
    // 30 帧 × 16ms = 480ms < 500ms：窗口未折叠。
    expect(telemetry.fps, 0);

    frameClock.advance(16000);
    fpsClock.advance(16000);
    telemetry.onFramePublished(nativeRenderMs: 10);

    // 31 帧 / 496ms… 仍未满，再多两帧才越过 500ms。
    expect(telemetry.fps, 0);

    for (var i = 0; i < 2; i++) {
      frameClock.advance(16000);
      fpsClock.advance(16000);
      telemetry.onFramePublished(nativeRenderMs: 10);
    }
    // 32 帧 / 512ms ≥ 500ms：窗口折叠，fps = 32e6/512000 = 62.5。
    expect(telemetry.fps, closeTo(32 * 1000000 / 512000, 0.01));

    // 折叠后窗口计数归零，再走一帧不够 500ms，fps 保持上一次的值。
    frameClock.advance(16000);
    fpsClock.advance(16000);
    telemetry.onFramePublished(nativeRenderMs: 10);
    expect(telemetry.fps, closeTo(32 * 1000000 / 512000, 0.01));
  });

  test('暂停会停表：后台时间不能进 fps 分母', () {
    for (var i = 0; i < 10; i++) {
      frameClock.advance(16000);
      fpsClock.advance(16000);
      telemetry.onFramePublished(nativeRenderMs: 10);
    }
    telemetry.pause();

    // 应用切到后台 3s：已停表，这段推进应被假时钟忽略。
    fpsClock.advance(3000000);
    frameClock.advance(3000000);
    expect(fpsClock.elapsedMicroseconds, 0);

    telemetry.resume();
    for (var i = 0; i < 32; i++) {
      frameClock.advance(16000);
      fpsClock.advance(16000);
      telemetry.onFramePublished(nativeRenderMs: 10);
    }

    // 32 帧 / 512ms：只统计恢复后的出帧。不停表的话会被 3s 后台期
    // 拖成 ≈0.3fps，HUD 在恢复瞬间显示一个假的卡顿读数。
    expect(telemetry.fps, closeTo(32 * 1000000 / 512000, 0.01));
    expect(telemetry.fps, greaterThan(30));
    expect(telemetry.frameTimeMs, closeTo(16.0, 0.001));
  });

  test('present 通路每 N 个 tick 刷新一次遥测', () {
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isTrue); // 第 4 tick
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isTrue); // 第 8 tick
  });

  test('纹理接管后节拍重新开始计数', () {
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isFalse);
    telemetry.resetPresentTicks();
    // 重置后再走 4 tick 才刷新，而不是紧接着上一次的部分计数。
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isFalse);
    expect(telemetry.onPresentTick(), isTrue);
  });

  test('引擎诊断覆盖读数；缺字段时保留上一次的值', () {
    telemetry.applyEngineDiagnostics(fps: 58.5, nativeFrameTimeMs: 14.0);
    expect(telemetry.fps, 58.5);
    expect(telemetry.frameTimeMs, closeTo(1000 / 58.5, 0.01));
    expect(telemetry.renderTimeMs, 14.0);

    // 内核本次没给出数据（0/负值）：不能把 HUD 数字打回 0。
    telemetry.applyEngineDiagnostics(fps: 0, nativeFrameTimeMs: 0);
    expect(telemetry.fps, 58.5);
    expect(telemetry.frameTimeMs, closeTo(1000 / 58.5, 0.01));
    expect(telemetry.renderTimeMs, 14.0);

    // 只更新渲染耗时时，fps 折算出的帧间隔保持不变。
    telemetry.applyEngineDiagnostics(nativeFrameTimeMs: 20.0);
    expect(telemetry.renderTimeMs, 20.0);
    expect(telemetry.frameTimeMs, closeTo(1000 / 58.5, 0.01));
  });

  test('stop 后时钟推进不再影响帧间隔读数', () {
    frameClock.advance(16000);
    telemetry.onFramePublished(nativeRenderMs: 10);
    telemetry.stop();
    frameClock.advance(500000);

    // 读数保持最后一次发布的值，而不是被冻结前的推进继续放大。
    expect(telemetry.frameTimeMs, closeTo(16.0, 0.001));
  });
}
