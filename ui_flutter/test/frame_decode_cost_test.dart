import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/*
 * 每帧「原生回读到 ui.Image」这半段的 Dart 侧成本。
 *
 * 为什么单独测：原生侧（录制 + 提交 + 等 GPU + 回读到 staging）已有
 * gs3d_ffi_probe 的实测（1196×591 / 100 万点：0.61 ms 中位数）。但前台
 * 每帧还要把 2.8 MB 像素变成可合成的 ui.Image —— 这一半从来没有数字。
 *
 * 它决定零拷贝呈现到底值不值得做：零拷贝能省下的正是「回读 + 解码 + 上传」
 * 三段。如果 Dart 侧解码本身就占掉 60 Hz 预算的可观比例，那 interop 有意义；
 * 如果只有零点几毫秒，就不该为它写几百行跨 API 同步代码。
 *
 * 口径说明（重要）：
 *   - `decodeImageFromPixels` 会把像素**同步拷贝**进 ImmutableBuffer，
 *     然后在引擎线程做解压/上传。本用例计时的区间只覆盖到 `ui.Image`
 *     回调就绪，因此包含拷贝与解码，**不包含** Flutter 合成器把它画上屏。
 *   - flutter_tester 用软件光栅器，绝对毫秒低于真机；这里要的是
 *     「和原生侧 0.61 ms 相比在同一量级吗」这个判断，不是绝对性能。
 */
void main() {
  // 与生产视口一致：1196 × 591 RGBA。
  const int width = 1196;
  const int height = 591;

  test('decodeImageFromPixels cost for one 1196x591 frame', () async {
    final bytes = Uint8List(width * height * 4);
    // 画一点渐变，避免全零缓冲让某些实现走快速路径。
    for (var i = 0; i < bytes.length; i += 4) {
      bytes[i] = i & 0xFF;
      bytes[i + 1] = (i >> 8) & 0xFF;
      bytes[i + 2] = (i >> 16) & 0xFF;
      bytes[i + 3] = 0xFF;
    }

    Future<ui.Image> decodeOnce() {
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        bytes,
        width,
        height,
        ui.PixelFormat.rgba8888,
        completer.complete,
      );
      return completer.future;
    }

    // 预热：首帧要建编解码器、分配纹理。
    for (var i = 0; i < 10; i++) {
      (await decodeOnce()).dispose();
    }

    const samples = 60;
    final timings = <double>[];
    for (var i = 0; i < samples; i++) {
      final watch = Stopwatch()..start();
      final image = await decodeOnce();
      watch.stop();
      timings.add(watch.elapsedMicroseconds / 1000.0);
      image.dispose();
    }

    timings.sort();
    final median = timings[timings.length ~/ 2];
    final p95 = timings[(timings.length * 95) ~/ 100];
    // ignore: avoid_print
    print(
      'FRAME_DECODE width=$width height=$height bytes=${bytes.length} '
      'median_ms=${median.toStringAsFixed(3)} p95_ms=${p95.toStringAsFixed(3)} '
      'n=$samples',
    );

    // 只钉一个「灾难级」上限：真机/软件光栅器差异很大，绝对阈值不该当
    // 硬指标（见 tests/RenderThroughputTests.cpp 的同一条原则）。
    expect(median, lessThan(50.0));
  });
}
