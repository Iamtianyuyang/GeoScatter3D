import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';

/// 六向导航球：点哪个轴，相机就站到那个轴的方向上。
///
/// 轴号与语义**必须与 native 一致**（`HeadlessRenderKernel::gizmo_axis`）：
/// `0=-X 1=+X 2=-Y 3=+Y 4=+Z(顶) 5=-Z(底)`，不自行交换正负（设计稿 §9）。
/// 视觉取自参考图的 `.axis`：圆盘 + 十字斜线 + 中心球，四个基本方位落在
/// 上下左右，±Y 走 42° 斜线（斜线在稿里就是深度轴的表达）。
class AxisGizmo extends StatelessWidget {
  const AxisGizmo({
    super.key,
    required this.onAxis,
    this.activeAxis,
    this.enabled = true,
    this.size,
  });

  /// 点击某个方位时回调原生轴号（0..5）。
  final ValueChanged<int> onAxis;

  /// 最近一次生效的轴号，只用于中心球的字母显示。
  final int? activeAxis;
  final bool enabled;
  final double? size;

  /// 方位标签 -> 原生轴号。顺序即命中顺序，测试逐项对账。
  static const List<(String label, int axis, double dx, double dy)> poles =
      <(String, int, double, double)>[
        ('+Z', 4, 0.0, -0.80),
        ('-Z', 5, 0.0, 0.80),
        ('-X', 0, -0.80, 0.0),
        ('+X', 1, 0.80, 0.0),
        // ±Y 走稿里那两条 42° 斜线。半径随球径缩放（见 _diagonalRadius）：
        // 之前固定 0.72 在 102 球上刚好，到窄档 90 / 手机 80 标签就被球边切掉。
        ('-Y', 2, 0.62, -0.62),
        ('+Y', 3, -0.62, 0.62),
      ];

  /// 斜向极点的有效半径：小球的标签占的相对比例更大，要往里收。
  static double _diagonalRadius(double diameter) {
    if (diameter >= 100) return 1.0;
    if (diameter >= 88) return 0.90;
    return 0.80;
  }

  static String letterFor(int? axis) => switch (axis) {
    0 => 'X',
    1 => 'X',
    2 => 'Y',
    3 => 'Y',
    4 => 'Z',
    5 => 'Z',
    _ => 'Z',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final diameter = size ?? tokens.sizes.gizmoSize;

    return Semantics(
      label: '导航球',
      child: SizedBox(
        width: diameter,
        height: diameter,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            CustomPaint(
              size: Size.square(diameter),
              painter: _GizmoPainter(tokens: tokens),
            ),
            // 中心字母：最近一次生效的轴（稿的 `.core` 里那个 Z）。
            GizmoCoreLetter(activeAxis: activeAxis),
            for (final pole in poles)
              Align(
                alignment: Alignment(
                  pole.$3 *
                      (pole.$3.abs() == 0.62 ? _diagonalRadius(diameter) : 1.0),
                  pole.$4 *
                      (pole.$4.abs() == 0.62 ? _diagonalRadius(diameter) : 1.0),
                ),
                child: _GizmoPole(
                  key: ValueKey('gizmo_axis_${pole.$2}'),
                  label: pole.$1,
                  enabled: enabled,
                  // 当前轴必须能被语义层看到：中心字母把 6 个轴压成 3 个字母
                  // （letterFor：±X→X、±Y→Y、±Z→Z，未点击也是 Z），
                  // 光靠字母无法判断"现在在哪根轴"，屏幕阅读器和自动化都测不到。
                  // 这里只加语义状态，不动任何像素。
                  active: pole.$2 == activeAxis,
                  onTap: () => onAxis(pole.$2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GizmoPole extends StatelessWidget {
  const _GizmoPole({
    super.key,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  /// 是否当前生效的轴（只体现在语义上）。
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    // 命中区不小于 32（稿的标签本身只有 ~14px），并用 Semantics 暴露轴名。
    return Semantics(
      button: true,
      selected: active,
      enabled: enabled,
      label: '视角 $label',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: EdgeInsets.all(tokens.spacing.sm),
          child: Text(
            label,
            style: tokens.typography.gizmoLabel.copyWith(
              color: enabled
                  ? tokens.colors.textPrimary
                  : tokens.colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _GizmoPainter extends CustomPainter {
  const _GizmoPainter({required this.tokens});

  final AppTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = size.width / 2;
    final ramps = tokens.glass.ramps;

    // 底盘：稿是 radial-gradient(circle at 32% 26%, 高光 -> 主体)。
    // 底盘必须先有一层**实底**再谈高光：只靠 13%/20% 半透层时，背后是
    // 高亮点云标签会被冲到 1.9-2.9:1（标准 C 实测）。实底取 chrome 主体的
    // 首色，保证标签对比度与玻璃其余部分同源。
    final plate = Paint()
      ..color = tokens.glass.material.chromeFill.colors.first
      ..shader = null;
    canvas.drawCircle(center, radius, plate);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(-0.36, -0.48),
          colors: <Color>[
            tokens.colors.textPrimary.withValues(alpha: 0.13),
            tokens.colors.viewport.withValues(alpha: 0.06),
          ],
          stops: const <double>[0, 1],
        ).createShader(rect),
    );
    canvas.drawCircle(center, radius, plate);

    // 深度轴两条斜线（稿 `.line` rotate(±42deg)）。
    final line = Paint()
      ..color = tokens.colors.border
      ..strokeWidth = tokens.sizes.hairline;
    for (final angle in <double>[42, -42]) {
      final vector =
          Offset(
            math.cos(angle * math.pi / 180),
            math.sin(angle * math.pi / 180),
          ) *
          radius *
          0.62;
      canvas.drawLine(center - vector, center + vector, line);
    }

    // 外圈描边。
    canvas.drawCircle(
      center,
      radius - tokens.sizes.hairline / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = tokens.sizes.hairline
        ..color = tokens.colors.border,
    );

    // 中心球：渐变 + 一圈光晕 + 高光描边（稿 `.core`）。
    final coreRadius = tokens.sizes.gizmoCoreSize / 2;
    canvas.drawCircle(
      center,
      coreRadius + tokens.spacing.xs + 1,
      Paint()..color = ramps.gizmoHalo,
    );
    final coreRect = Rect.fromCircle(center: center, radius: coreRadius);
    canvas.drawCircle(
      center,
      coreRadius,
      Paint()..shader = ramps.gizmoCore.createShader(coreRect),
    );
    canvas.drawCircle(
      center,
      coreRadius - tokens.sizes.hairline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = tokens.sizes.hairline * 2
        ..color = ramps.gizmoRim,
    );
    canvas.drawCircle(
      center,
      coreRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = tokens.sizes.hairline
        ..color = tokens.colors.border,
    );
  }

  @override
  bool shouldRepaint(_GizmoPainter oldDelegate) => oldDelegate.tokens != tokens;
}

/// 中心球上的字母：跟随最近一次生效的轴。
class GizmoCoreLetter extends StatelessWidget {
  const GizmoCoreLetter({super.key, required this.activeAxis});

  final int? activeAxis;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return IgnorePointer(
      child: Center(
        child: AnimatedDefaultTextStyle(
          duration: resolveMotion(context, tokens.motion.fast),
          style: tokens.typography.gizmoCore.copyWith(
            color: tokens.colors.textPrimary,
          ),
          child: Text(AxisGizmo.letterFor(activeAxis)),
        ),
      ),
    );
  }
}
