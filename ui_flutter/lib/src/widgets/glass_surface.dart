import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// 玻璃层级。
enum GlassTier {
  /// 常量面（dock、顶栏、状态条、面板）：只用分层模拟玻璃。
  ///
  /// 禁止叠加 `BackdropFilter`——它会强制上层内容逐帧重采样，成本由视口帧
  /// 预算承担。
  chrome,

  /// 浮层（诊断 HUD、视口控制条）：允许一次实时模糊，受
  /// [AppBlurTokens.realBlur] 与 [AppBlurTokens.lensSigma] 约束。
  lens,

  /// 展开中的检查器（设计稿 §3 的 L2）：全应用**唯一**允许实时模糊的常量面，
  /// 半径取 [AppBlurTokens.inspectorSigma]（稿 `blur(22px)`）。
  ///
  /// 稿里还有 `saturate(124%)`：`ui.ImageFilter` 没有色彩矩阵滤镜（只有空间
  /// 滤镜），无法在不额外叠一层 `ColorFiltered`（等于再一个合成层）的前提下
  /// 表达，因此用更饱和的填充渐变近似——这条偏差在保真度报告里如实记录。
  inspector,
}

/// 统一的「流体玻璃」材质。
///
/// 一次成型：`ClipRRect` →（浮层才有的）实时模糊 → 渐变底 → 柔光扫掠 →
/// 噪点 → 镜面描边 → 内容。所有视觉值来自 [AppTokens.glass]，本组件不含任何
/// 硬编码颜色、圆角或阴影。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.tier = GlassTier.chrome,
    this.strong = false,
    this.borderRadius,
    this.padding,
    this.shadows,
  });

  final Widget child;
  final GlassTier tier;

  /// 抬起层（面板里的卡片、按钮底）用更亮的渐变。
  final bool strong;

  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final glass = tokens.glass;
    final radius = borderRadius ?? tokens.radii.panelRadius;
    final isLens = tier == GlassTier.lens;
    final isInspector = tier == GlassTier.inspector;
    // 静态 chrome 的预算由 chromeSigma 决定（恒 0 = 不模糊）；浮层用 lensSigma，
    // 展开的检查器用 inspectorSigma。两条都受 realBlur 这个总降级开关约束。
    final sigma = isInspector
        ? glass.blur.inspectorSigma
        : isLens
        ? glass.blur.lensSigma
        : glass.blur.chromeSigma;
    final blurEnabled = glass.blur.realBlur && sigma > 0;
    final fill = isInspector
        ? glass.material.chromeFillStrong
        : isLens
        ? glass.material.lensFill
        : (strong
              ? glass.material.chromeFillStrong
              : glass.material.chromeFill);
    final elevation =
        shadows ??
        (isInspector || isLens
            ? glass.elevation.panel
            : (strong ? glass.elevation.panel : glass.elevation.dock));

    final surface = DecoratedBox(
      decoration: BoxDecoration(
        gradient: fill,
        borderRadius: radius,
        border: Border.all(
          color: tokens.colors.border,
          width: tokens.sizes.hairline,
        ),
        boxShadow: elevation,
      ),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: GlassHighlightPainter(
                    highlight: glass.highlight,
                    radius: radius,
                  ),
                  isComplex: true,
                ),
              ),
            ),
          ),
          if (padding == null)
            child
          else
            Padding(padding: padding!, child: child),
        ],
      ),
    );

    return ClipRRect(
      borderRadius: radius,
      child: blurEnabled
          ? BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: surface,
            )
          : surface,
    );
  }
}

/// 玻璃高光 painters 的结构常量。
///
/// 它们是「怎么画」而非「画成什么颜色」，因此不随主题变化，不进 [AppTokens]；
/// 主题可变的量（颜色与不透明度、噪点边长、描边宽度）全部来自
/// [AppHighlightTokens]。
const List<double> _sheenStops = <double>[0, 0.32, 0.72];

/// 柔光中段相对首段的不透明度比例。
const double _sheenTailRatio = 0.35;

/// 噪点落点密度（0-1），太高会糊成灰纱，太低看不出颗粒。
const double _noiseDensity = 0.45;

/// 噪点网格边长下限，防止令牌被改成 0 时点数爆炸。
const double _minNoiseCell = 2;

/// 镜面描边的竖向三段位置：上缘高光 → 中段透明 → 下缘暗边。
///
/// 必须是竖向而不是对角：对角渐变会让左下/右上落在中间调上，实测上缘比玻璃体
/// 亮 110 而 下缘只亮 12，玻璃读成"只有顶面有厚度的贴纸"。
const List<double> _rimStops = <double>[0, 0.45, 1];

/// 画玻璃的「高光三件套」：柔光扫掠、噪点纹理、镜面描边。
///
/// 噪点用单次 [Canvas.drawPoints] 绘制，不逐点建 widget；几何按尺寸缓存，
/// 只有尺寸或令牌变化才重新计算点位。
class GlassHighlightPainter extends CustomPainter {
  GlassHighlightPainter({required this.highlight, required this.radius});

  final AppHighlightTokens highlight;
  final BorderRadius radius;

  Size? _cachedSize;
  List<Offset> _cachedPoints = const <Offset>[];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect);

    canvas.save();
    canvas.clipRRect(rrect);

    // 1) 柔光扫掠：左上角斜向掠过高光，模拟液面反射。
    final sheenShader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: <Color>[
        highlight.sheen.withValues(alpha: highlight.sheenOpacity),
        highlight.sheen.withValues(
          alpha: highlight.sheenOpacity * _sheenTailRatio,
        ),
        highlight.sheen.withValues(alpha: 0),
      ],
      stops: _sheenStops,
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = sheenShader);

    // 2) 噪点：给玻璃一点颗粒，避免大色块看起来像纯色塑料。
    canvas.drawPoints(
      ui.PointMode.points,
      _pointsFor(size),
      Paint()
        ..color = highlight.noise.withValues(alpha: highlight.noiseOpacity)
        ..strokeWidth = 1
        ..strokeCap = StrokeCap.square,
    );

    canvas.restore();

    // 3) 镜面描边：上缘高光过渡到下缘暗边。
    final rimShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        highlight.specular,
        highlight.specular.withValues(alpha: 0),
        highlight.rim,
      ],
      stops: _rimStops,
    ).createShader(rect);
    canvas.drawRRect(
      rrect.deflate(highlight.rimWidth / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = highlight.rimWidth
        ..shader = rimShader,
    );
  }

  List<Offset> _pointsFor(Size size) {
    if (_cachedSize == size) return _cachedPoints;
    _cachedSize = size;
    final cell = math.max(_minNoiseCell, highlight.noiseCell);
    final columns = math.max(1, (size.width / cell).ceil());
    final rows = math.max(1, (size.height / cell).ceil());
    // 固定种子：同样的尺寸永远得到同样的颗粒，避免每次重建闪烁。
    final random = math.Random(columns * 73856093 ^ rows * 19349663);
    final points = <Offset>[];
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        if (random.nextDouble() > _noiseDensity) continue;
        points.add(
          Offset(
            column * cell + random.nextDouble() * cell,
            row * cell + random.nextDouble() * cell,
          ),
        );
      }
    }
    _cachedPoints = points;
    return points;
  }

  @override
  bool shouldRepaint(GlassHighlightPainter oldDelegate) {
    return oldDelegate.highlight != highlight || oldDelegate.radius != radius;
  }
}
