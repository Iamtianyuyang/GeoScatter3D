// 开发工具，运行 flutter test --no-pub tool/build_icons.dart 重新生成桌面与旧式启动器图标。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/theme/contour_mark.dart';

Future<Uint8List> icon(int size) async {
  final t = AppTokens.light;
  final page = ui.PictureRecorder();
  final canvas = ui.Canvas(page)..scale(size / 128);
  final shape = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(2, 2, 124, 124),
    const ui.Radius.circular(26),
  );
  canvas.drawRRect(shape, ui.Paint()..color = t.colors.viewport);
  canvas.drawRRect(
    shape,
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = t.colors.border,
  );
  canvas.translate(18, 15);
  ContourMark(t.colors.accent).paint(canvas, const ui.Size.square(92));
  final picture = page.endRecording();
  final image = await picture.toImage(size, size);
  final raw = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return raw!.buffer.asUint8List();
}

void main() {
  test('导出工作台标识', () async {
    for (final entry in {
      'mdpi': 48,
      'hdpi': 72,
      'xhdpi': 96,
      'xxhdpi': 144,
      'xxxhdpi': 192,
    }.entries) {
      final file = File(
        'android/app/src/main/res/mipmap-${entry.key}/ic_launcher.png',
      );
      await file.writeAsBytes(await icon(entry.value));
    }
    const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];
    final table = ByteData(6 + 16 * sizes.length)
      ..setUint16(2, 1, Endian.little)
      ..setUint16(4, sizes.length, Endian.little);
    final images = BytesBuilder();
    for (final (index, size) in sizes.indexed) {
      final png = await icon(size);
      final at = 6 + 16 * index;
      table
        ..setUint8(at, size % 256)
        ..setUint8(at + 1, size % 256)
        ..setUint16(at + 4, 1, Endian.little)
        ..setUint16(at + 6, 32, Endian.little)
        ..setUint32(at + 8, png.length, Endian.little)
        ..setUint32(
          at + 12,
          table.lengthInBytes + images.length,
          Endian.little,
        );
      images.add(png);
    }
    final output = File('windows/runner/resources/app_icon.ico');
    await output.writeAsBytes([
      ...table.buffer.asUint8List(),
      ...images.takeBytes(),
    ]);
  });
}
