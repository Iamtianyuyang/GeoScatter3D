import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// 六个方向等角排布。按钮直接对应引擎轴号，保留正负号，避免仅靠颜色区分。
class AxisGizmo extends StatelessWidget {
  const AxisGizmo({
    super.key,
    required this.onAxis,
    this.activeAxis,
    this.enabled = true,
    this.size,
  });
  final ValueChanged<int> onAxis;
  final int? activeAxis;
  final bool enabled;
  final double? size;

  static const poles = <(String, int, double, double)>[
    ('+Z', 4, 0, -1),
    ('-Z', 5, 0, 1),
    ('-X', 0, -0.8660254, -0.5),
    ('+X', 1, 0.8660254, 0.5),
    ('-Y', 2, 0.8660254, -0.5),
    ('+Y', 3, -0.8660254, 0.5),
  ];

  static String letterFor(int? axis) => switch (axis) {
    0 || 1 => 'X',
    2 || 3 => 'Y',
    _ => 'Z',
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final d = size ?? t.sizes.gizmoSize;
    final button = math.min(t.sizes.tapTarget, d / 3);
    final radius = (d - button) / 2;
    final hub = Offset(d / 2, d / 2);
    return Semantics(
      label: '标准视角',
      child: SizedBox.square(
        dimension: d,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: Size.square(d),
              painter: _AxisLines(t.colors, radius, activeAxis),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: t.colors.plate,
                shape: BoxShape.circle,
                border: Border.all(color: t.colors.border),
              ),
              child: SizedBox.square(
                dimension: t.sizes.gizmoCoreSize,
                child: Center(
                  child: Icon(
                    Icons.view_in_ar_outlined,
                    color: t.colors.textMuted,
                    size: 15,
                  ),
                ),
              ),
            ),
            for (final pole in poles)
              Positioned(
                left: hub.dx + pole.$3 * radius - button / 2,
                top: hub.dy + pole.$4 * radius - button / 2,
                width: button,
                height: button,
                child: _AxisButton(
                  key: ValueKey('gizmo_axis_${pole.$2}'),
                  label: pole.$1,
                  active: pole.$2 == activeAxis,
                  onPressed: enabled ? () => onAxis(pole.$2) : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AxisButton extends StatelessWidget {
  const _AxisButton({
    super.key,
    required this.label,
    required this.active,
    required this.onPressed,
  });
  final String label;
  final bool active;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    return Semantics(
      button: true,
      selected: active,
      enabled: onPressed != null,
      label: '视角 $label',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Center(
            child: Ink(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: active ? c.accent : c.plate,
                shape: BoxShape.circle,
                border: Border.all(color: active ? c.accent : c.border),
              ),
              child: Center(
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.25,
                  child: Text(
                    label,
                    style: t.typography.gizmoLabel.copyWith(
                      color: onPressed == null
                          ? c.textMuted
                          : active
                          ? c.onAccent
                          : label.startsWith('+')
                          ? c.textPrimary
                          : c.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AxisLines extends CustomPainter {
  const _AxisLines(this.colors, this.radius, this.axis);
  final AppColorTokens colors;
  final double radius;
  final int? axis;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final pen = Paint()
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (final pole in AxisGizmo.poles) {
      pen.color = pole.$2 == axis ? colors.accent : colors.textMuted;
      canvas.drawLine(center, center + Offset(pole.$3, pole.$4) * radius, pen);
    }
  }

  @override
  bool shouldRepaint(_AxisLines old) =>
      colors != old.colors || axis != old.axis || radius != old.radius;
}
