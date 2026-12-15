import 'package:flutter/material.dart';

/// 图框与应用启动图标共用的 32 单位矢量标记。
class ContourMark extends CustomPainter {
  const ContourMark(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32);
    final ink = Paint()
      ..color = color
      ..strokeWidth = 2.3
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final ridge = Path()
      ..moveTo(1.5, 12)
      ..lineTo(12, 5.7)
      ..quadraticBezierTo(16, 2.1, 20, 5.3)
      ..lineTo(30.5, 11.9)
      ..lineTo(16, 20)
      ..close();
    canvas.drawPath(ridge, ink);
    for (final y in [17.0, 22.0]) {
      canvas.drawPath(
        Path()
          ..moveTo(1.5, y)
          ..lineTo(16, y + 8)
          ..lineTo(30.5, y),
        ink,
      );
    }
    canvas.drawPath(
      Path()
        ..moveTo(9.7, 11.6)
        ..lineTo(16, 8.3)
        ..lineTo(22.3, 11.6)
        ..lineTo(16, 15.1)
        ..close(),
      ink..style = PaintingStyle.fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(ContourMark oldDelegate) => oldDelegate.color != color;
}
