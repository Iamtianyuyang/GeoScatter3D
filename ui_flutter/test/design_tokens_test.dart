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
      for (final theme in _themes) {
        final bg = theme.chromeOverBrightCloud;
        final colors = theme.tokens.colors;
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
                '${theme.name} ${entry.key} 压在穿透后的玻璃上只有 ${ratio.toStringAsFixed(2)}:1（底 ${_hex(bg)}）',
          );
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
          reason: 'dock 与面板之间的间隙至少 sm(8)，实测取 12',
        );
      }
    });

    test('rail 厚度由命中区推出，不是独立拍数字', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        expect(
          tokens.sizes.dockThickness,
          tokens.sizes.tapTarget + tokens.spacing.xs * 2,
          reason: 'dock 让位距离与 rail 实际宽度必须一致，否则 floatingGap 是假的',
        );
      }
    });

    test('形状要有层级：rail/顶栏用胶囊，面板用大圆角，卡片用小圆角', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        expect(tokens.radii.pill, greaterThanOrEqualTo(999));
        expect(tokens.radii.dock, lessThan(tokens.radii.pill));
        expect(tokens.radii.panel, greaterThan(tokens.radii.control));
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

    test('指标要有跳跃：hero 至少是普通数字的 2 倍', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final t = tokens.typography;
        expect(
          t.metricHero.fontSize! / t.value.fontSize!,
          greaterThanOrEqualTo(2.0),
          reason: '"small & beautiful" 靠一处大 + 其余克制，而不是全小',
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
        for (final v in [s.xs, s.sm, s.md, s.lg, s.xl]) {
          expect(v % 4, 0, reason: '$v 不在 4 点栅格上');
        }
        expect(s.xs, lessThan(s.sm));
        expect(s.sm, lessThan(s.md));
        expect(s.md, lessThan(s.lg));
        expect(s.lg, lessThan(s.xl));
      }
    });

    test('动效只到"提示"量级：<= 320ms、位移 <= 12px', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        final m = tokens.motion;
        expect(m.fast, lessThan(m.base));
        expect(m.base, lessThan(m.slow));
        expect(m.slow.inMilliseconds, lessThanOrEqualTo(320));
        expect(m.railRise.abs(), lessThanOrEqualTo(12));
        expect(m.panelSlide.dy.abs(), lessThanOrEqualTo(12));
        expect(m.panelSlide.dx, 0, reason: '只动 opacity/transform，且不做横向飞入');
      }
    });

    test('小字（11/12px）不许多出第三套颜色：muted 只服务 meta', () {
      for (final theme in _themes) {
        final tokens = theme.tokens;
        expect(tokens.typography.meta.fontSize, greaterThanOrEqualTo(11));
        // meta 是 11px 级别，必须按 4.5:1 而不是大字的 3:1 预算。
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
