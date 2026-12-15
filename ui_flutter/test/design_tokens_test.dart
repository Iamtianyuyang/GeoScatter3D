import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/theme/app_render_presets.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

double _contrast(Color fg, Color surface) {
  final a = Color.alphaBlend(fg, surface).computeLuminance();
  final b = surface.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    final tokens = brightness == Brightness.dark
        ? AppTokens.dark
        : AppTokens.light;
    final t = tokens.typography;
    final c = tokens.colors;
    final surfaces = [c.bar, c.plate, c.viewport, c.field];
    group(brightness.name, () {
      test('固定工作区和输入槽均为实色，点云高亮不会改变读数对比度', () {
        for (final surface in surfaces) {
          expect(surface.a, 1);
          for (final underneath in [
            Colors.white,
            Colors.black,
            Colors.yellow,
            Colors.red,
          ]) {
            expect(Color.alphaBlend(surface, underneath), surface);
          }
        }
      });
      for (final entry in {
        '白字或主文字': c.textPrimary,
        '次级文字': c.textSecondary,
        '辅助文字': c.textMuted,
        '选择标记': c.accent,
        '提示': c.accentWarm,
        '错误': c.error,
      }.entries) {
        test('${entry.key}在每种工作底色上都能阅读', () {
          for (final surface in surfaces) {
            expect(
              _contrast(entry.value, surface),
              greaterThanOrEqualTo(4.5),
              reason: '${entry.value} 与 $surface',
            );
          }
        });
      }
      test('主操作与激活态具有足够对比度', () {
        expect(_contrast(c.onAccent, c.accent), greaterThanOrEqualTo(4.5));
        expect(_contrast(c.accent, c.accentSoft), greaterThanOrEqualTo(4.5));
        expect(_contrast(c.statusReady, c.bar), greaterThanOrEqualTo(3));
        expect(_contrast(c.textPrimary, c.plate), greaterThan(12));
      });
      test('正文、辅助、分区和数值共用已打包的中英文字体，无小字和合成粗体', () {
        for (final role in [
          t.micro,
          t.label,
          t.meta,
          t.body,
          t.navLabel,
          t.value,
          t.rowValue,
          t.status,
          t.sectionTitle,
          t.panelTitle,
          t.shellBrand,
          t.metricUnit,
          t.metric,
          t.metricHero,
          t.gizmoLabel,
          t.crumbCurrent,
        ]) {
          expect(role.fontFamily, 'GeoSans');
          expect(role.fontFamilyFallback, contains('NotoSansCJKsc'));
          expect(role.fontWeight, isIn([FontWeight.w400, FontWeight.w700]));
          expect(role.fontSize, inInclusiveRange(12, 22));
          expect(role.letterSpacing, inInclusiveRange(-0.25, 0.1));
          expect(role.height, greaterThanOrEqualTo(1.1));
        }
        expect(t.body.height, greaterThanOrEqualTo(1.35));
      });
      test('读数组使用等宽数字，标题与辅助文字按用途设置字距和字号', () {
        for (final role in [
          t.value,
          t.rowValue,
          t.metric,
          t.metricHero,
          t.status,
          t.meta,
        ]) {
          expect(
            role.fontFeatures,
            contains(const FontFeature.tabularFigures()),
          );
        }
        expect(t.panelTitle.letterSpacing, lessThan(0));
        expect(t.rowValue.letterSpacing, 0);
        expect(t.micro.letterSpacing, greaterThan(0));
        expect(t.meta.fontSize, lessThan(t.body.fontSize!));
        expect(t.body.fontSize, lessThan(t.sectionTitle.fontSize!));
        expect(t.sectionTitle.fontSize, lessThan(t.panelTitle.fontSize!));
        expect(t.panelTitle.fontSize, lessThan(t.metricHero.fontSize!));
      });
      test('Material 操作、输入和浮层均使用同一组令牌', () {
        final theme = buildAppTheme(tokens, brightness);
        expect(theme.extension<AppTokens>(), same(tokens));
        expect(theme.colorScheme.primary, c.accent);
        expect(theme.colorScheme.onPrimary, c.onAccent);
        expect(theme.textSelectionTheme.cursorColor, c.accent);
        expect(theme.inputDecorationTheme.fillColor, c.field);
        expect(
          theme.tooltipTheme.textStyle?.fontSize,
          greaterThanOrEqualTo(12),
        );
        expect(theme.textTheme.bodyMedium?.fontFamily, t.body.fontFamily);
        expect(
          theme.textTheme.bodyMedium?.fontFamilyFallback,
          t.body.fontFamilyFallback,
        );
      });
    });
  }

  test('初始浅色画布与雾白预设逐通道匹配，保留深色切换', () {
    final preset = backgroundPresets.first;
    final canvas = AppTokens.light.colors.viewport;
    expect(preset.name, '雾白');
    expect([canvas.r, canvas.g, canvas.b], [preset.r, preset.g, preset.b]);
    final controller = AppThemeController();
    addTearDown(controller.dispose);
    expect(controller.mode, ThemeMode.light);
    controller.toggle(Brightness.light);
    expect(controller.mode, ThemeMode.dark);
    controller.toggle(Brightness.dark);
    expect(controller.mode, ThemeMode.light);
  });
  test('图框固定，触控区不小于 48，控件圆角按层级递增', () {
    final s = AppTokens.dark.sizes;
    final r = AppTokens.dark.radii;
    expect(s.tapTarget, greaterThanOrEqualTo(48));
    expect(s.controlButtonSize, lessThanOrEqualTo(s.tapTarget));
    expect(s.dockThickness, greaterThanOrEqualTo(s.tapTarget));
    expect(s.railItemHeight, greaterThanOrEqualTo(s.tapTarget));
    expect(s.mobileNavHeight, greaterThanOrEqualTo(s.tapTarget));
    expect(s.gizmoSizePhone, greaterThanOrEqualTo(3 * s.tapTarget));
    expect(s.topBarHeight, inInclusiveRange(48, 56));
    expect(s.statusStripHeight, lessThanOrEqualTo(36));
    expect(s.panelWidth / s.narrowBreakpoint, lessThan(0.35));
    expect(r.panel, 0);
    expect([r.chip, r.segment, r.control, r.card], [6, 7, 9, 12]);
  });
  test('间距遵守四点基线，主题插值不改变字宽和几何', () {
    final dark = AppTokens.dark;
    final light = AppTokens.light;
    final p = dark.spacing;
    expect([p.xs, p.sm, p.md, p.lg, p.xl, p.xxl], [4, 8, 12, 16, 24, 32]);
    for (final phase in [0.0, 0.25, 0.5, 0.75, 1.0]) {
      final transition = dark.lerp(light, phase);
      expect(transition.sizes, same(dark.sizes));
      expect(transition.radii, same(dark.radii));
      expect(transition.typography, same(dark.typography));
      expect(transition.colors.plate.a, 1);
    }
    expect(dark.lerp(light, 1).colors.plate, light.colors.plate);
  });
  test('面板切换和点选反馈均在 200 毫秒内结束', () {
    final t = AppTokens.dark.motion;
    for (final duration in [t.fast, t.base, t.flash, t.crossfade]) {
      expect(duration.inMilliseconds, inInclusiveRange(80, 200));
    }
    expect(t.crossfade, lessThan(t.base));
  });
}
