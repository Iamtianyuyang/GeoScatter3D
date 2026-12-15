import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';

/// 关闭图形保持克制，外层按钮仍提供完整触摸与键盘焦点范围。
class PanelCloseIcon extends StatelessWidget {
  const PanelCloseIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.tokens.colors;
    return Ink(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c.textPrimary.withValues(alpha: 0.08),
      ),
      child: Icon(Icons.close_rounded, size: 16, color: c.textSecondary),
    );
  }
}

/// 统计范围、着色上下界和绘制预算共用数值输入框。Android 使用完整触控高度。
InputDecoration panelNumberDecoration(
  BuildContext context, {
  String hint = '—',
  bool roomy = false,
}) {
  final t = context.tokens;
  final touch = Theme.of(context).platform == TargetPlatform.android;
  final highContrast = MediaQuery.highContrastOf(context);
  return InputDecoration(
    isDense: !touch,
    constraints: touch ? BoxConstraints(minHeight: t.sizes.tapTarget) : null,
    hintText: hint,
    hintStyle: t.typography.meta.copyWith(color: t.colors.textMuted),
    contentPadding: EdgeInsets.symmetric(
      horizontal: t.spacing.md,
      vertical: roomy && touch ? t.spacing.md : t.spacing.sm,
    ),
    filled: true,
    fillColor: t.colors.field,
    enabledBorder: OutlineInputBorder(
      borderRadius: t.radii.controlRadius,
      borderSide: BorderSide(
        color: highContrast ? t.colors.textSecondary : t.colors.border,
      ),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: t.radii.controlRadius,
      borderSide: BorderSide(color: t.colors.accent, width: 1.5),
    ),
  );
}

/// 检查器分区标题与次要状态。
class PanelSection extends StatelessWidget {
  const PanelSection({
    super.key,
    required this.title,
    required this.children,
    this.trailing,
    this.divideBefore = false,
  });

  final String title;
  final List<Widget> children;

  /// 补充当前状态或可选项总数。
  final Widget? trailing;

  /// 分区之间是否画一条极细横线。
  final bool divideBefore;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (divideBefore) SizedBox(height: tokens.sizes.sectionGapY),
        if (divideBefore)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.sizes.sectionGapY),
            child: Container(
              height: tokens.sizes.hairline,
              color: tokens.colors.divider,
            ),
          ),
        // 放大字体时将状态移到下一行，优先保留完整分区名称。
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: tokens.spacing.sm,
            runSpacing: tokens.spacing.xs,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: tokens.typography.sectionTitle.copyWith(
                    color: tokens.colors.textPrimary,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
        SizedBox(height: tokens.spacing.sm),
        ...children,
      ],
    );
  }
}

/// 分区右上角的语义角标。
class StatusTag extends StatelessWidget {
  const StatusTag({super.key, required this.label, this.tone = TagTone.accent});

  final String label;
  final TagTone tone;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final color = switch (tone) {
      TagTone.accent => tokens.colors.accent,
      TagTone.muted => tokens.colors.textMuted,
      TagTone.warm => tokens.colors.accentWarm,
    };

    return Text(
      label,
      key: ValueKey('tag_$label'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: tokens.typography.metricUnit.copyWith(color: color),
    );
  }
}

enum TagTone { accent, muted, warm }

/// 键值行。
class PanelRow extends StatelessWidget {
  const PanelRow({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.wrapValue = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool wrapValue;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, box) {
        final stacked =
            box.maxWidth / scale < 238 || (wrapValue && value.length > 24);
        final heading = Text(
          label,
          style: t.typography.label.copyWith(color: c.textSecondary),
          maxLines: stacked ? 2 : 1,
          overflow: TextOverflow.ellipsis,
        );
        final body = Text(
          value,
          key: ValueKey('row_$label'),
          maxLines: wrapValue ? null : 1,
          overflow: wrapValue ? TextOverflow.visible : TextOverflow.ellipsis,
          textAlign: stacked ? TextAlign.left : TextAlign.right,
          style: t.typography.rowValue.copyWith(
            color: valueColor ?? c.textPrimary,
          ),
        );
        return Padding(
          padding: EdgeInsets.symmetric(vertical: t.sizes.rowPaddingY),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    heading,
                    SizedBox(height: t.spacing.xs),
                    body,
                  ],
                )
              : Row(
                  children: [
                    heading,
                    SizedBox(width: t.spacing.sm),
                    Expanded(child: body),
                  ],
                ),
        );
      },
    );
  }
}

/// 普通命令和色表菜单共用一层轻薄的表面，悬停、按压与键盘焦点由 InkWell 绘制。
class _ControlSurface extends StatelessWidget {
  const _ControlSurface({required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final contrast = MediaQuery.highContrastOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: t.radii.controlRadius,
        boxShadow: enabled && !contrast
            ? const [
                BoxShadow(
                  color: Color(0x10000000),
                  offset: Offset(0, 1),
                  blurRadius: 2,
                ),
              ]
            : null,
      ),
      child: Material(
        color: enabled ? c.field : c.bar,
        shape: RoundedRectangleBorder(
          borderRadius: t.radii.controlRadius,
          side: BorderSide(color: contrast ? c.textSecondary : c.border),
        ),
        child: child,
      ),
    );
  }
}

class PanelOutlineButton extends StatelessWidget {
  const PanelOutlineButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.dense = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// 紧凑档：作为 chip 使用。
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final enabled = onPressed != null;
    final foreground = enabled
        ? tokens.colors.textPrimary
        : tokens.colors.textMuted;

    final height = Theme.of(context).platform == TargetPlatform.android
        ? tokens.sizes.tapTarget
        : tokens.sizes.buttonHeight;
    return _ControlSurface(
      enabled: enabled,
      child: Semantics(
        button: true,
        enabled: enabled,
        child: InkWell(
          key: ValueKey('btn_$label'),
          onTap: onPressed,
          borderRadius: tokens.radii.controlRadius,
          child: Container(
            constraints: BoxConstraints(minHeight: height),
            padding: EdgeInsets.symmetric(
              horizontal: dense ? tokens.spacing.sm : tokens.spacing.md,
              vertical: tokens.spacing.xs,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 17,
                    color: enabled ? tokens.colors.accent : foreground,
                  ),
                  SizedBox(width: tokens.spacing.sm),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style:
                        (dense
                                ? tokens.typography.label
                                : tokens.typography.body)
                            .copyWith(color: foreground),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PanelSegments extends StatelessWidget {
  const PanelSegments({
    super.key,
    required this.options,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> options;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final selected = selectedIndex;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final strong = MediaQuery.highContrastOf(context);
    // 只有一个选择面。切换或中途改选时从当前位置移动，文字与命中区始终不动。
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          c.textPrimary.withValues(alpha: dark ? 0.08 : 0.075),
          c.plate,
        ),
        borderRadius: t.radii.controlRadius,
      ),
      child: Stack(
        children: [
          if (selected != null && selected >= 0 && selected < options.length)
            Positioned.fill(
              child: AnimatedAlign(
                alignment: AlignmentDirectional(
                  options.length == 1
                      ? 0
                      : 2 * selected / (options.length - 1) - 1,
                  0,
                ),
                duration: resolveMotion(context, t.motion.fast),
                curve: t.motion.standard,
                child: FractionallySizedBox(
                  widthFactor: 1 / options.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: dark
                          ? Color.alphaBlend(
                              Colors.white.withValues(alpha: 0.15),
                              c.field,
                            )
                          : c.field,
                      borderRadius: t.radii.segmentRadius,
                      border: Border.all(
                        color: strong
                            ? c.accent
                            : c.textPrimary.withValues(alpha: 0.07),
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Material(
            type: MaterialType.transparency,
            child: Row(
              children: [
                for (var index = 0; index < options.length; index++)
                  Expanded(
                    child: _SegmentCell(
                      key: ValueKey('segment_${options[index]}'),
                      label: options[index],
                      selected: index == selected,
                      onTap: () => onSelected(index),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentCell extends StatelessWidget {
  const _SegmentCell({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: tokens.radii.segmentRadius,
        child: Container(
          constraints: BoxConstraints(
            minHeight: Theme.of(context).platform == TargetPlatform.android
                ? tokens.sizes.tapTarget
                : tokens.sizes.segmentHeight,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.typography.label.copyWith(
              color: selected
                  ? tokens.colors.textPrimary
                  : tokens.colors.textSecondary,
              fontWeight: selected ? FontWeight.w700 : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// 用柔化的圆形投影代替默认阴影，避免测试环境把阴影画成黑色描边。
class _PanelSliderThumb extends SliderComponentShape {
  const _PanelSliderThumb({required this.radius, required this.rim});

  final double radius;
  final Color rim;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final enabled = enableAnimation.value;
    final pressed = activationAnimation.value;
    if (enabled > 0) {
      canvas.drawCircle(
        center + Offset(0, 1 + 0.5 * pressed),
        radius,
        Paint()
          ..color = Colors.black.withValues(
            alpha: (0.16 + 0.05 * pressed) * enabled,
          )
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4),
      );
    }

    final fill = Color.lerp(
      sliderTheme.disabledThumbColor,
      sliderTheme.thumbColor,
      enabled,
    )!;
    canvas.drawCircle(center, radius, Paint()..color = fill);
    const width = 0.75;
    canvas.drawCircle(
      center,
      radius - width / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = rim,
    );
  }
}

/// 带端点标注的滑标。
///
/// 语义：滑杆本身是**本地草稿**，松手才提交（`onChanged` 只更新草稿，
/// `onCommit` 发一次动作）——避免每个像素都打一次控制面。
class PanelSlider extends StatelessWidget {
  const PanelSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.valueText,
    required this.onChanged,
    this.minText,
    this.maxText,
    this.trailing,
    this.enabled = true,
  });

  final String label;
  final double value;
  final double min;
  final double max;

  /// 右上角显示的实际值（来自 native 回读，而不是本地猜测）。
  final String valueText;
  final String? minText;
  final String? maxText;
  final Widget? trailing;
  final ValueChanged<(double draft, bool committed)> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final touch = Theme.of(context).platform == TargetPlatform.android;
    final thumbRadius = tokens.sizes.sliderThumbSize / 2 + (touch ? 2 : 0);
    final track = tokens.sizes.sliderTrackHeight;
    final height = touch ? tokens.sizes.tapTarget : tokens.sizes.segmentHeight;

    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.body.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
              ),
              if (trailing != null) ...<Widget>[
                trailing!,
                SizedBox(width: tokens.spacing.md),
              ],
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  valueText,
                  key: ValueKey('slider_value_$label'),
                  maxLines: 1,
                  style: tokens.typography.value.copyWith(
                    color: tokens.colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: track,
              activeTrackColor: tokens.colors.accent,
              inactiveTrackColor: tokens.colors.border,
              thumbColor: Colors.white,
              disabledThumbColor: Color.lerp(
                tokens.colors.field,
                tokens.colors.textSecondary,
                0.32,
              ),
              overlayColor: tokens.colors.accent.withValues(alpha: 0.12),
              overlayShape: RoundSliderOverlayShape(
                overlayRadius: thumbRadius + 6,
              ),
              trackShape: const RoundedRectSliderTrackShape(),
              thumbShape: _PanelSliderThumb(
                radius: thumbRadius,
                rim: MediaQuery.highContrastOf(context)
                    ? tokens.colors.textSecondary
                    : tokens.colors.textPrimary.withValues(alpha: 0.18),
              ),
            ),
            child: Slider(
              padding: EdgeInsets.symmetric(
                horizontal: thumbRadius,
                vertical: (height - track) / 2,
              ),
              key: ValueKey('slider_$label'),
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: enabled ? (next) => onChanged((next, false)) : null,
              onChangeEnd: enabled ? (next) => onChanged((next, true)) : null,
            ),
          ),
          if (minText != null || maxText != null)
            Padding(
              padding: EdgeInsets.only(right: tokens.spacing.xs),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    minText ?? '',
                    style: tokens.typography.meta.copyWith(
                      color: tokens.colors.textMuted,
                    ),
                  ),
                  Text(
                    maxText ?? '',
                    style: tokens.typography.meta.copyWith(
                      color: tokens.colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 色条。
class ColorSwatchBar extends StatelessWidget {
  const ColorSwatchBar({
    super.key,
    required this.ramp,
    required this.selectedName,
    required this.selectedIndex,
    required this.options,
    required this.onSelected,
  });

  final Gradient ramp;
  final String selectedName;
  final int selectedIndex;

  /// 展开后的候选列表（索引 + 名称 + 各自色条）。
  final List<SwatchOption> options;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final touch = Theme.of(context).platform == TargetPlatform.android;
    return _ControlSurface(
      child: InkWell(
        key: const ValueKey('swatch_toggle'),
        borderRadius: t.radii.controlRadius,
        onTap: () => _showPicker(context),
        child: Container(
          constraints: BoxConstraints(
            minHeight: touch ? t.sizes.tapTarget : t.sizes.buttonHeight + 4,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: t.spacing.md,
            vertical: t.spacing.sm,
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth / scale < 230;
              final band = Container(
                height: 18,
                decoration: BoxDecoration(
                  borderRadius: t.radii.chipRadius,
                  gradient: ramp,
                  border: Border.all(
                    color: c.textPrimary.withValues(alpha: 0.10),
                  ),
                ),
              );
              final label = Text(
                selectedName,
                key: const ValueKey('swatch_name'),
                style: t.typography.value.copyWith(color: c.textPrimary),
              );
              final index = Text(
                '索引 $selectedIndex',
                key: const ValueKey('swatch_index'),
                style: t.typography.meta.copyWith(color: c.textMuted),
              );
              final arrow = Icon(
                touch ? Icons.expand_more_rounded : Icons.unfold_more_rounded,
                size: 18,
                color: c.textSecondary,
              );
              if (narrow) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(child: label),
                        arrow,
                      ],
                    ),
                    SizedBox(height: t.spacing.sm),
                    Row(
                      children: [
                        Expanded(child: band),
                        SizedBox(width: t.spacing.sm),
                        index,
                      ],
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: band),
                  SizedBox(width: t.spacing.md),
                  label,
                  SizedBox(width: t.spacing.sm),
                  index,
                  SizedBox(width: t.spacing.xs),
                  arrow,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _showPicker(BuildContext context) async {
    final t = context.tokens;
    final screen = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final mobile =
        screen.width < t.sizes.compactBreakpoint ||
        Theme.of(context).platform == TargetPlatform.android;
    final int? next;
    if (mobile) {
      next = await showModalBottomSheet<int>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: false,
        backgroundColor: t.colors.plate,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(t.radii.control * 2),
          ),
        ),
        builder: (context) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: screen.height * 0.78),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    left: t.spacing.lg,
                    right: t.spacing.xs,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选择色表',
                          style: t.typography.sectionTitle.copyWith(
                            color: t.colors.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('swatch_close'),
                        tooltip: '关闭色表',
                        onPressed: () => Navigator.pop(context),
                        constraints: BoxConstraints.tightFor(
                          width: t.sizes.tapTarget,
                          height: t.sizes.tapTarget,
                        ),
                        icon: const PanelCloseIcon(),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    key: const ValueKey('swatch_scroll'),
                    primary: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final item in options)
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: t.spacing.sm,
                            ),
                            child: Material(
                              borderRadius: t.radii.controlRadius,
                              color: item.index == selectedIndex
                                  ? t.colors.accentSoft
                                  : Colors.transparent,
                              child: InkWell(
                                key: ValueKey('swatch_option_${item.index}'),
                                borderRadius: t.radii.controlRadius,
                                onTap: () => Navigator.pop(context, item.index),
                                child: Container(
                                  constraints: BoxConstraints(
                                    minHeight: t.sizes.tapTarget,
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: t.spacing.md,
                                  ),
                                  child: _swatchRow(context, item),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      final box = context.findRenderObject()! as RenderBox;
      final overlay =
          Navigator.of(context).overlay!.context.findRenderObject()!
              as RenderBox;
      final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
      final fitBelow =
          origin.dy + box.size.height + options.length * 42 + 24 <=
          overlay.size.height;
      final anchor = Offset(
        origin.dx,
        fitBelow ? origin.dy + box.size.height + 4 : origin.dy,
      );
      next = await showMenu<int>(
        context: context,
        position: RelativeRect.fromRect(
          anchor & box.size,
          Offset.zero & overlay.size,
        ),
        constraints: BoxConstraints.tightFor(width: box.size.width),
        color: t.colors.field,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: t.colors.border),
          borderRadius: t.radii.controlRadius,
        ),
        items: [
          for (final item in options)
            PopupMenuItem<int>(
              key: ValueKey('swatch_option_${item.index}'),
              value: item.index,
              height: scale > 1.4 ? 54 : 42,
              padding: EdgeInsets.symmetric(horizontal: t.spacing.md),
              child: _swatchRow(context, item),
            ),
        ],
      );
    }
    if (context.mounted && next != null) onSelected(next);
  }

  Widget _swatchRow(BuildContext context, SwatchOption item) {
    final t = context.tokens;
    final active = item.index == selectedIndex;
    return Semantics(
      selected: active,
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              item.name,
              style: t.typography.body.copyWith(
                color: active ? t.colors.accent : t.colors.textPrimary,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          SizedBox(width: t.spacing.sm),
          Expanded(
            flex: 5,
            child: Container(
              height: 14,
              decoration: BoxDecoration(
                gradient: item.ramp,
                borderRadius: t.radii.chipRadius,
                border: Border.all(color: t.colors.border),
              ),
            ),
          ),
          SizedBox(width: t.spacing.md),
          SizedBox(
            width: 20,
            child: active
                ? Icon(Icons.check_rounded, color: t.colors.accent, size: 18)
                : null,
          ),
        ],
      ),
    );
  }
}

@immutable
class SwatchOption {
  const SwatchOption({
    required this.index,
    required this.name,
    required this.ramp,
  });
  final int index;
  final String name;
  final Gradient ramp;
}

class PanelHistogram extends StatelessWidget {
  const PanelHistogram({super.key, required this.bins, required this.labels});

  final List<int> bins;

  /// 每档的横轴说明（可为空）。
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final peak = bins.fold<int>(0, (max, value) => value > max ? value : max);

    if (bins.isEmpty) {
      return const SizedBox.shrink();
    }

    // 柱体高度按"剩余空间 × 比例"来，不手算文字行高：字体实际行高随
    // 字体与缩放变化（这里就踩过 3px 溢出），让布局自己分配才不会漂。
    return SizedBox(
      key: const ValueKey('histogram'),
      height: tokens.sizes.histogramHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          for (var index = 0; index < bins.length; index++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: tokens.spacing.xs),
                child: Column(
                  children: <Widget>[
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) => Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            width: double.infinity,
                            height: peak == 0
                                ? tokens.spacing.xs
                                : (box.maxHeight * bins[index] / peak).clamp(
                                    4.0,
                                    box.maxHeight,
                                  ),
                            decoration: BoxDecoration(
                              color: tokens.colors.accent,
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(tokens.sizes.hairline * 4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: tokens.spacing.xs),
                    Text(
                      _compact(bins[index]),
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      textAlign: TextAlign.center,
                      style: tokens.typography.meta.copyWith(
                        color: tokens.colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _compact(int value) {
    if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
    return '$value';
  }
}

/// 只读键值行：null 一律显示成 `—`，不显示 0 冒充读数。
class ReadoutRow extends StatelessWidget {
  const ReadoutRow({
    super.key,
    required this.label,
    required this.value,
    this.accent = false,
  });

  final String label;
  final String? value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return PanelRow(
      label: label,
      value: value ?? '—',
      valueColor: accent ? tokens.colors.accent : null,
      wrapValue: true,
    );
  }
}

/// 大数字只读卡；未就绪显示占位与"从哪来"的提示，而不是猜一个值。
class ReadoutCard extends StatelessWidget {
  const ReadoutCard({
    super.key,
    required this.label,
    required this.value,
    this.hint,
  });

  final String label;
  final String? value;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Column(
      key: ValueKey('metric_$label'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: tokens.typography.label.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
        SizedBox(height: tokens.spacing.xs),
        Text(
          value ?? '—',
          style: tokens.typography.metric.copyWith(
            color: value == null
                ? tokens.colors.textMuted
                : tokens.colors.textPrimary,
          ),
        ),
        if (hint != null)
          Text(
            hint!,
            style: tokens.typography.meta.copyWith(
              color: tokens.colors.textMuted,
            ),
          ),
      ],
    );
  }
}

class InlineError extends StatelessWidget {
  const InlineError({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      key: const ValueKey('panel_error'),
      width: double.infinity,
      padding: EdgeInsets.all(tokens.sizes.noticePadding),
      decoration: BoxDecoration(
        color: tokens.colors.error.withValues(alpha: 0.12),
        borderRadius: tokens.radii.cardRadius,
        border: Border.all(
          color: tokens.colors.error,
          width: tokens.sizes.hairline,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.error_outline_rounded,
            size: tokens.sizes.controlIconSize,
            color: tokens.colors.error,
          ),
          SizedBox(width: tokens.spacing.sm),
          Expanded(
            child: Text(
              message,
              style: tokens.typography.body.copyWith(
                color: tokens.colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 控件级提示行（稿在「点形状」标题右侧挂 native 4 种 这类事实说明）。
class ControlHint extends StatelessWidget {
  const ControlHint({super.key, required this.label, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spacing.sm),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: tokens.typography.value.copyWith(
                color: tokens.colors.textPrimary,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 每一项展开入口都有独立的标签与键名，供触控、键盘与读屏使用。
class AdvancedToggle extends StatelessWidget {
  const AdvancedToggle({
    required super.key,
    required this.label,
    required this.open,
    required this.onTap,
  });

  final String label;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        borderRadius: t.radii.controlRadius,
        child: Container(
          constraints: BoxConstraints(
            minHeight: Theme.of(context).platform == TargetPlatform.android
                ? t.sizes.tapTarget
                : t.sizes.buttonHeight,
          ),
          padding: EdgeInsets.symmetric(vertical: t.spacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: t.typography.sectionTitle.copyWith(
                    color: t.colors.textPrimary,
                  ),
                ),
              ),
              AnimatedRotation(
                turns: open ? .25 : 0,
                duration: resolveMotion(context, t.motion.fast),
                curve: t.motion.standard,
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: t.sizes.controlIconSize,
                  color: t.colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
