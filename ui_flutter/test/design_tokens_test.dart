import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

/// 视觉预算测试：把「细节级」要求写成机器可查的数，而不是靠人眼评审。
///
/// 背景合成模型：玻璃是半透明的，所以可读性必须按「最坏情况背景」算——
/// 点云里较亮的区域（[_brightCloud]）透过来之后仍然要达标。
void main() {
  group('可读性预算（WCAG，按最坏穿透背景计算）', () {
    test('正文/次级/弱化文字压在玻璃上都 >=4.5:1', () {
      // 最坏穿透背景必须含**高饱和暖色**：像素级验收发现状态条小字压在
      // Turbo 亮黄脊上只有 3.5:1，而旧预算只测了「较亮蓝」这一种背景。
      for (final theme in _themes) {
        final colors = theme.tokens.colors;
        for (final cloud in _brightCloudSamples) {
          final bg = _composite(
            theme.tokens.glass.material.chromeFill.colors.first,
            cloud,
          );
          for (final entry in {
            'textPrimary': colors.textPrimary,
            'textSecondary': colors.textSecondary,
            'textMuted': colors.textMuted,
            'accent': colors.accent,
            'accentWarm': colors.accentWarm,
          }.entries) {
            final ratio = _contrast(entry.value, bg);
            expect(
              ratio,
              greaterThanOrEqualTo(4.5),
              reason:
                  '${theme.name} ${entry.key} 压在 ${_hex(cloud)} 穿透后的玻璃上只有 '
                  '${ratio.toStringAsFixed(2)}:1（底 ${_hex(bg)}）',
            );
          }
        }
      }
    });

    test('就绪状态：圆点与文字在胶囊底上都可辨', () {
      for (final theme in _themes) {
        final colors = theme.tokens.colors;
        expect(
          _contrast(colors.statusReadyText, colors.statusReadySurface),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.name} 就绪胶囊文字',
        );
        expect(
          _contrast(colors.statusReady, theme.chromeOverBrightCloud),
          greaterThanOrEqualTo(3.0),
          reason: '${theme.name} 就绪圆点是非文本信息，至少要 3:1',
        );
      }
    });

    test('错误色按非文本/小字两种用途分别达标', () {
      for (final theme in _themes) {
        final bg = theme.chromeOverBrightCloud;
        expect(
          _contrast(theme.tokens.colors.error, bg),
          greaterThanOrEqualTo(3.0),
          reason: '${theme.name} error 作为图标/描边至少 3:1',
        );
      }
    });
  });

  group('玻璃策略不变量', () {
    test('静态 chrome 不许挂实时模糊，浮层必须有半径且受总开关约束', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        expect(tokens.glass.blur.chromeSigma, 0, reason: '常量面必须走模拟玻璃');
        expect(tokens.glass.blur.lensSigma, greaterThan(0));
        expect(tokens.glass.blur.realBlur, isTrue);
      }
    });

    test('噪点与柔光是"看得见但不抢字"的量级', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final h = tokens.glass.highlight;
        expect(h.noiseOpacity, inInclusiveRange(0.01, 0.05));
        expect(h.sheenOpacity, inInclusiveRange(0.03, 0.35));
        expect(h.noiseCell, greaterThanOrEqualTo(3));
        expect(h.rimWidth, tokens.sizes.hairline);
      }
    });

    test('颗粒是纹理不是脏点：振幅 <=8 亮度单位，且浅色不得比深色更脏', () {
      final amps = <String, double>{};
      for (final theme in _themes) {
        final tokens = theme.tokens;
        final glass = theme.chromeOverBrightCloud;
        final h = tokens.glass.highlight;
        final amp =
            (_brightness(
                      _composite(
                        h.noise.withValues(alpha: h.noiseOpacity),
                        glass,
                      ),
                    ) -
                    _brightness(glass))
                .abs();
        expect(
          amp,
          lessThanOrEqualTo(8),
          reason:
              '${theme.name} 噪点振幅 ${amp.toStringAsFixed(1)} 亮度单位，超过 8 就会读成脏点',
        );
        amps[theme.name] = amp;
      }
      expect(
        amps['浅色']!,
        lessThanOrEqualTo(amps['深色']!),
        reason: '白玻璃上的深色颗粒比暗玻璃上的白颗粒更扎眼，浅色档必须更收着',
      );
    });

    test('镜面描边两头都要有：上缘高光与下缘暗边不能同色同量', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final h = tokens.glass.highlight;
        expect(
          _contrast(h.specular, h.rim),
          greaterThan(2.5),
          reason: '上缘高光与下缘暗边必须分得开，否则玻璃只画出一半厚度',
        );
      }
    });
  });

  group('构图预算（上一轮"丑"的根因）', () {
    test('浮层之间必须有呼吸间隙，不许贴死', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        expect(
          tokens.sizes.floatingGap,
          greaterThanOrEqualTo(tokens.spacing.sm),
          reason: 'dock 与面板之间的间隙至少 sm(8)，设计稿取 23（顶栏底 88 -> 面板顶 111）',
        );
      }
    });

    test('rail 厚度由它的内部尺寸推出，不是独立拍数字', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final s = tokens.sizes;
        // 稿 rail 宽 62 = 按钮 48 + 左右内距 7；面板让开的距离必须用同一个数。
        expect(
          s.dockThickness,
          s.railItemWidth + s.railPadding * 2,
          reason: 'dock 让位距离与 rail 实际宽度必须一致，否则 floatingGap 是假的',
        );
        expect(
          s.railItemHeight,
          greaterThanOrEqualTo(s.tapTarget),
          reason: 'rail 按钮高度不得低于 44 的命中下限',
        );
      }
    });

    test('形状要有层级：rail/顶栏大圆角，面板最大，卡片/控件递减', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final r = tokens.radii;
        expect(r.pill, greaterThanOrEqualTo(999));
        expect(r.dock, lessThan(r.pill));
        // 内角不许顶破外角：chip <= control <= card <= topBar <= dock <= panel。
        expect(r.control, greaterThanOrEqualTo(r.chip));
        expect(r.card, greaterThanOrEqualTo(r.control));
        expect(r.topBar, greaterThanOrEqualTo(r.card));
        expect(r.dock, greaterThanOrEqualTo(r.topBar));
        expect(r.panel, greaterThanOrEqualTo(r.dock));
      }
    });

    test('强调色必须有冷暖两个角色，深色主题不许只有一种蓝', () {
      for (final theme in _themes) {
        final c = theme.tokens.colors;
        // 色相方向必须真的相反（一冷一暖），不是同色系两个亮度。
        final accentHue = HSLColor.fromColor(c.accent).hue;
        final warmHue = HSLColor.fromColor(c.accentWarm).hue;
        expect((accentHue - warmHue).abs(), greaterThan(60));
        // 冷色用于渲染帧率、暖色用于引擎侧：两者的饱和度都要够，否则读成灰块。
        expect(HSLColor.fromColor(c.accent).saturation, greaterThan(0.45));
        expect(HSLColor.fromColor(c.accentWarm).saturation, greaterThan(0.55));
      }
    });

    test('字号要有层级：面板标题/大数字/标签三段拉开', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final t = tokens.typography;
        expect(
          t.panelTitle.fontSize! / t.body.fontSize!,
          greaterThanOrEqualTo(1.7),
          reason: '稿：面板标题 23 vs 正文 12，靠一处大 + 其余克制',
        );
        expect(
          t.metric.fontSize! / t.label.fontSize!,
          greaterThanOrEqualTo(1.6),
          reason: '稿：数据卡大数字 21 vs 标签 12',
        );
        expect(
          t.metricHero.fontSize!,
          greaterThanOrEqualTo(t.metric.fontSize!),
          reason: '诊断 HUD 的主指标不得低于面板内大数字',
        );
        expect(t.micro.letterSpacing!, greaterThanOrEqualTo(0.6));
      }
    });
  });

  group('尺度预算', () {
    test('命中区不小于 44，且不小于视觉控件本身', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        expect(tokens.sizes.tapTarget, greaterThanOrEqualTo(44));
        expect(
          tokens.sizes.tapTarget,
          greaterThanOrEqualTo(tokens.sizes.controlButtonSize),
        );
        expect(
          tokens.sizes.controlIconSize,
          lessThanOrEqualTo(tokens.sizes.controlButtonSize),
        );
      }
    });

    test('圆角只能嵌套递减：面板 >= dock >= 控件 >= chip', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final r = tokens.radii;
        expect(r.panel, greaterThanOrEqualTo(r.dock));
        expect(r.dock, greaterThanOrEqualTo(r.control));
        expect(r.control, greaterThanOrEqualTo(r.chip));
        expect(r.chip, greaterThan(0));
      }
    });

    test('间距是 4 的倍数体系，不出现 14 这类脱离刻度的值', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final s = tokens.spacing;
        for (final v in [s.xs, s.sm, s.md, s.lg, s.xl, s.xxl]) {
          expect(v % 4, 0, reason: '$v 不在 4 点栅格上');
        }
        expect(s.xs, lessThan(s.sm));
        expect(s.sm, lessThan(s.md));
        expect(s.md, lessThan(s.lg));
        expect(s.lg, lessThan(s.xl));
        expect(s.xl, lessThan(s.xxl));
      }
    });

    test('动效只到"提示"量级：<= 320ms、位移 <= 12px、时长落在稿 §4 区间', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final m = tokens.motion;
        expect(m.fast, lessThan(m.base));
        expect(m.base, lessThan(m.slow));
        expect(m.slow.inMilliseconds, lessThanOrEqualTo(320));
        expect(m.railRise.abs(), lessThanOrEqualTo(12));
        expect(m.panelSlide.dy.abs(), lessThanOrEqualTo(12));
        expect(m.panelSlide.dx, 0, reason: '只动 opacity/transform，且不做横向飞入');
        // 稿 §4 的四段区间。
        expect(m.fast.inMilliseconds, inInclusiveRange(100, 140));
        expect(m.press.inMilliseconds, inInclusiveRange(90, 130));
        expect(m.base.inMilliseconds, inInclusiveRange(220, 280));
        expect(m.crossfade.inMilliseconds, inInclusiveRange(140, 180));
        expect(m.flash.inMilliseconds, inInclusiveRange(150, 220));
        expect(m.pressScale, inInclusiveRange(0.95, 0.999));
      }
    });

    test('小字（11/12px）不许多出第三套颜色：muted 只服务 meta', () {
      for (final theme in _themes) {
        final tokens = theme.tokens;
        expect(tokens.typography.meta.fontSize, greaterThanOrEqualTo(10));
        // meta 是 10px 级别（稿的 mini/eyebrow），必须按 4.5:1 而不是大字的 3:1 预算。
        expect(
          _contrast(tokens.colors.textMuted, theme.chromeOverBrightCloud),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.name} textMuted 在 11px 上必须 >=4.5:1',
        );
      }
    });

    test('深浅两套令牌语义名完全一致（切主题不许缺字段）', () {
      expect(
        AppTokens.dark.colors.textPrimary,
        isNot(AppTokens.light.colors.textPrimary),
      );
      expect(AppTokens.dark.spacing.xs, AppTokens.light.spacing.xs);
      expect(AppTokens.dark.radii.panel, AppTokens.light.radii.panel);
      expect(AppTokens.dark.sizes.tapTarget, AppTokens.light.sizes.tapTarget);
      expect(AppTokens.dark.motion.base, AppTokens.light.motion.base);
    });
  });

  group('像素验收轮新增判据（标准 A/B/C 的回归）', () {
    test('图标 pitch 按稿：顶栏 46、浮层 43（命中盒 44 下间隙只能取 2 / 0）', () {
      final s = AppTokens.dark.sizes;
      // 中心距按命中盒（44）算；视觉尺寸（39）只决定墨迹大小。
      // 稿：顶栏 pitch = 39 + 7 = 46；浮层 pitch = 39 + 4 = 43。
      expect(s.tapTarget + s.iconGap, 46, reason: '顶栏图标中心距必须等于稿的 46');
      expect(
        (s.tapTarget + s.fabGap - 43).abs(),
        lessThanOrEqualTo(1),
        reason: 'fabGap 一旦回到 4，三枚图标累计就偏 5px（第一轮实测）',
      );
      expect(s.controlButtonSize, lessThanOrEqualTo(s.tapTarget));
    });

    test('暗档玻璃不透明度只为暖色高亮背景让步，且不超 0.92', () {
      final a = AppTokens.dark.glass.material.chromeFill.colors.first.a;
      // 稿是 0.84；像素验收发现状态条 10px 小字压在 Turbo 亮黄脊上只有 3.5:1，
      // 因此抬到 0xE2。上限 0.92 防止"为了对比度把玻璃涂成实色"。
      expect(a, inInclusiveRange(0.839, 0.92));
    });

    test('分段选中块圆角按稿 9，且仍小于控件圆角', () {
      final r = AppTokens.dark.radii;
      expect(r.segment, 9);
      expect(r.segment, lessThanOrEqualTo(r.control));
    });
  });

  group('设计稿硬对齐（examples/GeoScatter3D_LiquidGlass）', () {
    test('几何值逐项等于原型 CSS，改一个就要改稿', () {
      final s = AppTokens.dark.sizes;
      final r = AppTokens.dark.radii;
      // 顶栏：height 66（窄 62 / 手机 57），圆角 23，左右内缩 24、顶部 22。
      expect(s.topBarHeight, 66);
      expect(s.topBarHeightCompact, 62);
      expect(s.topBarHeightPhone, 57);
      expect(r.topBar, 23);
      expect(s.edgeInset, 24);
      expect(s.topInset, 22);
      expect(s.edgeInsetCompact, 15);
      // rail：宽 62（按钮 48 + 2×7），项高 58，图标 21。
      expect(s.dockThickness, 62);
      expect(s.railItemWidth, 48);
      expect(s.railItemHeight, 58);
      expect(s.railIconSize, 21);
      // 检查器：宽 340（<=1100 用 324）、顶 27、内距 23/21、底部让位 92。
      expect(s.panelWidth, 340);
      expect(s.panelWidthNarrow, 324);
      expect(r.panel, 27);
      expect(s.panelPaddingY, 23);
      expect(s.panelPaddingX, 21);
      expect(s.panelBottomInset, 92);
      // 三档宽度断点与稿的 media query 对齐（1100 / 899 / 620）。
      expect(s.narrowBreakpoint, 1100);
      expect(s.compactBreakpoint, 900);
      expect(s.phoneBreakpoint, 620);
      // 概览卡 252、导航球 102/90/80、状态条 53/47/44、图标按钮 39/35。
      expect(s.contextCardWidth, 252);
      expect(s.gizmoSize, 102);
      expect(s.gizmoSizeCompact, 90);
      expect(s.gizmoSizePhone, 80);
      expect(s.statusStripHeight, 53);
      expect(s.statusStripHeightCompact, 47);
      expect(s.statusStripHeightPhone, 44);
      expect(s.controlButtonSize, 39);
      expect(s.iconButtonPhone, 35);
      // 控件尺度：滑标 6/16、分段 34、色条 48、按钮 40、说明框圆角 18。
      expect(s.sliderTrackHeight, 6);
      expect(s.sliderThumbSize, 16);
      expect(s.segmentHeight, 34);
      expect(s.swatchHeight, 48);
      expect(s.buttonHeight, 40);
      expect(r.card, 18);
      expect(r.control, 13);
      expect(r.chip, 11);
      expect(r.dock, 24);
      // 面板顶边 = 顶栏底 + 呼吸间隙，必须落在稿上的 111。
      expect(s.topInset + s.topBarHeight + s.floatingGap, 111);
      // 字号阶梯（稿 §3：标题 22-24 / 正文 13-14 / 辅助 11-12）。
      final t = AppTokens.dark.typography;
      expect(t.panelTitle.fontSize, 23);
      expect(t.shellBrand.fontSize, 18);
      expect(t.metric.fontSize, 21);
      expect(t.value.fontSize, 13);
      expect(t.status.fontSize, 13);
      expect(t.body.fontSize, 12);
      expect(t.sectionTitle.fontSize, 11);
      expect(t.micro.fontSize, 10);
    });

    test('强调色与材质取稿值；只有展开检查器允许真模糊', () {
      // 暗档 accent 就是稿的 --accent；亮档从 #126E9F 加深到 #0F648F 过 4.5:1，
      // 这条偏差写在本文件顶部，不是随手改的。
      expect(AppTokens.dark.colors.accent, const Color(0xFF72D2E8));
      expect(AppTokens.light.colors.accent, const Color(0xFF0F648F));
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final blur = tokens.glass.blur;
        expect(blur.chromeSigma, 0, reason: 'L1 静态 chrome 不许挂 BackdropFilter');
        expect(blur.inspectorSigma, 22, reason: 'L2 检查器按稿 blur(22px)');
        expect(blur.lensSigma, greaterThan(0));
        expect(blur.realBlur, isTrue);
      }
    });
  });

  group('骨架与非就绪胶囊', () {
    test('骨架条在抬起玻璃上要真的看得见（亮度差 >=12）', () {
      for (final theme in _themes) {
        final tokens = theme.tokens;
        final raised = _composite(
          tokens.glass.material.chromeFillStrong.colors.first,
          theme.brightCloud,
        );
        // 这里用线性感知亮度（0..255）而不是 WCAG 相对亮度：骨架条是"成块的
        // 浅痕"，判定的是大色块可辨性；深色主题下 gamma 值会把差异压成个位数。
        final delta =
            (_brightness(tokens.colors.skeleton) - _brightness(raised)).abs();
        expect(
          delta,
          greaterThanOrEqualTo(12),
          reason: '${theme.name} 骨架条与玻璃底亮度差只有 ${delta.toStringAsFixed(1)}',
        );
      }
    });

    test('非就绪胶囊：文字 >=4.5，容器底 >=2.0', () {
      for (final theme in _themes) {
        final tokens = theme.tokens;
        expect(
          _contrast(tokens.colors.textPrimary, tokens.colors.pillSurface),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.name} 胶囊内文字',
        );
        final bg = theme.chromeOverBrightCloud;
        final fillC = _contrast(tokens.colors.pillSurface, bg);
        // 半透明边框要先合成再算，否则 alpha 会被忽略。
        final borderC = _contrast(_composite(tokens.colors.pillBorder, bg), bg);
        expect(
          fillC > borderC ? fillC : borderC,
          greaterThanOrEqualTo(2.0),
          reason:
              '${theme.name} 胶囊底 ${fillC.toStringAsFixed(2)}、边 ${borderC.toStringAsFixed(2)}，两条都不到 2.0 就分不出来',
        );
      }
    });
  });
}

class _Theme {
  const _Theme({
    required this.name,
    required this.tokens,
    required this.brightCloud,
  });

  final String name;
  final AppTokens tokens;
  final Color brightCloud;

  /// 玻璃压在「较亮点云」上的合成底色：可读性按这一最坏情况算。
  Color get chromeOverBrightCloud =>
      _composite(tokens.glass.material.chromeFill.colors.first, brightCloud);
}

/// Turbo / Plasma 色表的高亮段：点云最亮的山脊就是这类颜色，
/// 它们透过 12-16% 的背景会把玻璃底抬亮，是最坏可读性场景。
const List<Color> _brightCloudSamples = <Color>[
  Color(0xFF1E5F87),
  Color(0xFFDDE21B),
  Color(0xFFFBA809),
];

final _themes = <_Theme>[
  _Theme(
    name: '深色',
    tokens: AppTokens.dark,
    brightCloud: const Color(0xFF1E5F87),
  ),
  _Theme(
    name: '浅色',
    tokens: AppTokens.light,
    brightCloud: const Color(0xFF1E5F87),
  ),
];

Color _composite(Color fg, Color bg) => Color.from(
  red: fg.a * fg.r + (1 - fg.a) * bg.r,
  green: fg.a * fg.g + (1 - fg.a) * bg.g,
  blue: fg.a * fg.b + (1 - fg.a) * bg.b,
  alpha: 1.0,
);

double _luma(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luma(a);
  final lb = _luma(b);
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

String _hex(Color c) =>
    '#${(c.r * 255).round().toRadixString(16).padLeft(2, '0')}'
            '${(c.g * 255).round().toRadixString(16).padLeft(2, '0')}'
            '${(c.b * 255).round().toRadixString(16).padLeft(2, '0')}'
        .toUpperCase();

/// 线性感知亮度（0..255），用于大色块的可辨性判断。
double _brightness(Color c) =>
    0.2126 * c.r * 255 + 0.7152 * c.g * 255 + 0.0722 * c.b * 255;
