import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

/// 检查器（Inspector）内部的排版基元。
///
/// 设计真相：`examples/GeoScatter3D_LiquidGlass/DESIGN_SPEC.md` §3 的尺度阶梯与
/// `interactive_prototype.html` 的 CSS（`.sec-title` / `.control-head` / `.range`
/// /`.segments` / `.rowline` / `.metric` / `.notice` / `.chip` / `.outline-btn`）。
/// 这里只有结构与令牌，**不含任何动作名或业务判断**：面板组件负责把值送到
/// `ViewportController.invoke`。

/// 分区标题（稿 `.sec-title`：11px、字距 1.15、右侧可挂状态角标）。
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

  /// 右上角的状态语义（`只读已可用` / `待接线` / `native 4 种`）。
  final Widget? trailing;

  /// 分区之间是否画一条极细横线（稿 `.line`，间距 18）。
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
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.typography.sectionTitle.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
            ),
            if (trailing != null) ...<Widget>[
              SizedBox(width: tokens.spacing.sm),
              trailing!,
            ],
          ],
        ),
        SizedBox(height: tokens.spacing.md),
        for (final child in children) child,
      ],
    );
  }
}

/// 分区右上角的语义角标（稿 `.control-head small`：强调色、12px）。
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
      TagTone.warm => tokens.glass.ramps.noticeEmphasis,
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

/// 键值行（稿 `.rowline`：左标签、右值、底部 1px 横线）。
class PanelRow extends StatelessWidget {
  const PanelRow({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      padding: EdgeInsets.symmetric(vertical: tokens.sizes.rowPaddingY),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: tokens.colors.divider, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.typography.label.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ),
          SizedBox(width: tokens.spacing.md),
          Flexible(
            child: Text(
              value,
              key: ValueKey('row_$label'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: tokens.typography.rowValue.copyWith(
                color: valueColor ?? tokens.colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 面板内的大数字卡（稿 `.metric`：21px 数字 + 11px 说明）。
class MetricCard extends StatelessWidget {
  const MetricCard({
    super.key,
    required this.label,
    required this.value,
    this.hint,
  });

  final String label;
  final String value;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      key: ValueKey('metric_$label'),
      padding: EdgeInsets.all(tokens.sizes.statCardPadding),
      decoration: BoxDecoration(
        color: tokens.colors.field,
        borderRadius: tokens.radii.cardRadius,
        border: Border.all(color: tokens.colors.divider, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: tokens.typography.metric.copyWith(
                color: tokens.colors.textPrimary,
              ),
            ),
          ),
          SizedBox(height: tokens.spacing.sm),
          // label（这张卡在数什么）与 hint（数从哪来）不能互斥：
          // 旧的 hint ?? label 让调用方一给 hint 就把语义弄丢（D-056）。
          // 也不能各占一行：窄档数据面板因此把 4 个动作按钮顶出裁剪区
          // （度量门禁 OFFFOLD 抓到）。同一条基线上用字级与色分层，
          // 高度不变、两块信息都在。
          Text.rich(
            TextSpan(
              children: <InlineSpan>[
                TextSpan(
                  text: label,
                  style: tokens.typography.meta.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
                if (hint != null)
                  TextSpan(
                    // 间隔号不空两格（CJK 惯例），省下的 ~7px 让最长的一条
                    // 「当前绘制点数·诊断读取」在 109px 卡宽里放得下（D-057）。
                    text: '·$hint',
                    style: tokens.typography.micro.copyWith(
                      color: tokens.colors.textMuted,
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// 说明框（稿 `.notice`：field 底、13 圆角、`<b>` 用暖色强调）。
class NoticeBox extends StatelessWidget {
  const NoticeBox({
    super.key,
    required this.lede,
    required this.text,
    this.emphasis,
  });

  /// 加粗的开头词（稿里的 `<strong>`）。
  final String lede;
  final String text;

  /// 稿里 `<b>` 段用暖色强调（`ramps.noticeEmphasis`）：那是"用户必须看到的限制"，
  /// 用颜色而不是字号拉出来。
  final String? emphasis;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      key: const ValueKey('notice_box'),
      padding: EdgeInsets.all(tokens.sizes.noticePadding),
      decoration: BoxDecoration(
        color: tokens.colors.field,
        borderRadius: tokens.radii.cardRadius,
        border: Border.all(color: tokens.colors.divider, width: 1),
      ),
      child: Text.rich(
        TextSpan(
          children: <InlineSpan>[
            TextSpan(
              text: lede,
              style: TextStyle(color: tokens.colors.textPrimary),
            ),
            TextSpan(text: text),
            if (emphasis != null)
              TextSpan(
                text: emphasis!,
                style: TextStyle(
                  color: tokens.glass.ramps.noticeEmphasis,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
          style: tokens.typography.body.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// 次级按钮（稿 `.outline-btn`）。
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

  /// 紧凑档：作为 chip 使用（稿 `.chip` 的 padding 与字号）。
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final enabled = onPressed != null;
    final foreground = enabled
        ? tokens.colors.textPrimary
        : tokens.colors.textMuted;

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: InkWell(
        key: ValueKey('btn_$label'),
        onTap: onPressed,
        borderRadius: dense
            ? tokens.radii.chipRadius
            : tokens.radii.controlRadius,
        child: Container(
          height: dense ? null : tokens.sizes.buttonHeight,
          padding: EdgeInsets.symmetric(
            horizontal: dense ? tokens.spacing.md : tokens.spacing.lg,
            vertical: dense ? tokens.spacing.md : 0,
          ),
          decoration: BoxDecoration(
            color: tokens.colors.field,
            borderRadius: dense
                ? tokens.radii.chipRadius
                : tokens.radii.controlRadius,
            border: Border.all(color: tokens.colors.border, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(
                  icon,
                  size: tokens.sizes.controlIconSize,
                  color: foreground,
                ),
                SizedBox(width: tokens.spacing.sm),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style:
                      (dense ? tokens.typography.meta : tokens.typography.value)
                          .copyWith(color: foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分段选择器（稿 `.segments`：外框 13 圆角 + 内层 9 圆角的抬起块）。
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
    final tokens = context.tokens;

    return Container(
      padding: EdgeInsets.all(tokens.spacing.xs),
      decoration: BoxDecoration(
        color: tokens.colors.field,
        borderRadius: tokens.radii.controlRadius,
        border: Border.all(color: tokens.colors.divider, width: 1),
      ),
      child: Row(
        children: <Widget>[
          for (var index = 0; index < options.length; index++) ...<Widget>[
            if (index > 0) SizedBox(width: tokens.spacing.xs),
            Expanded(
              child: _SegmentCell(
                key: ValueKey('segment_${options[index]}'),
                label: options[index],
                selected: index == selectedIndex,
                onTap: () => onSelected(index),
              ),
            ),
          ],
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
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: tokens.radii.chipRadius,
        child: AnimatedContainer(
          duration: resolveMotion(context, tokens.motion.fast),
          curve: tokens.motion.standard,
          height: tokens.sizes.segmentHeight,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // 选中块用抬起玻璃（稿 .segment.active 用 --plate，圆角 9）。
            color: selected ? tokens.colors.plate : null,
            borderRadius: tokens.radii.segmentRadius,
            boxShadow: selected ? tokens.glass.elevation.control : null,
          ),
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

/// 带端点标注的滑标（稿 `.range` + `.range-labels`）。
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
                  style: tokens.typography.value.copyWith(
                    color: tokens.colors.textPrimary,
                  ),
                ),
              ),
              if (trailing != null) ...<Widget>[
                trailing!,
                SizedBox(width: tokens.spacing.md),
              ],
              // 值必须单行：实测 '1.5 px' 会被挤成两行（Row 里无 nowrap 约束），
              // 面板右缘出现"1.5 / px"断行（标准 A 逐张复核抓到）。
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    valueText,
                    key: ValueKey('slider_value_$label'),
                    maxLines: 1,
                    softWrap: false,
                    style: tokens.typography.metricUnit.copyWith(
                      color: tokens.colors.accent,
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.spacing.md),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: tokens.sizes.sliderTrackHeight,
              activeTrackColor: tokens.colors.accent,
              inactiveTrackColor: tokens.colors.divider,
              thumbColor: tokens.colors.textPrimary,
              overlayColor: tokens.colors.accentSoft,
              trackShape: const RoundedRectSliderTrackShape(),
              // 稿的滑块是 16px 实心白点 + 阴影。
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: tokens.sizes.sliderThumbSize / 2,
                elevation: 2,
              ),
            ),
            child: Slider(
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

/// 色条（稿 `.colorswatch`：48 高、13 圆角、内描边）。
class ColorSwatchBar extends StatelessWidget {
  const ColorSwatchBar({
    super.key,
    required this.ramp,
    required this.selectedName,
    required this.selectedIndexText,
    required this.options,
    required this.onSelected,
  });

  final Gradient ramp;
  final String selectedName;
  final String selectedIndexText;

  /// 展开后的候选列表（索引 + 名称 + 各自色条）。
  final List<SwatchOption> options;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InkWell(
          key: const ValueKey('swatch_toggle'),
          onTap: () => _showPicker(context),
          borderRadius: tokens.radii.cardRadius,
          child: Container(
            height: tokens.sizes.swatchHeight,
            decoration: BoxDecoration(
              gradient: ramp,
              borderRadius: tokens.radii.cardRadius,
              border: Border.all(color: tokens.colors.border, width: 1),
            ),
          ),
        ),
        SizedBox(height: tokens.spacing.md),
        InkWell(
          onTap: () => _showPicker(context),
          borderRadius: tokens.radii.chipRadius,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: tokens.spacing.xs),
            child: Row(
              children: <Widget>[
                Expanded(
                  // 名字过长时等比缩放而不是切掉（标准 C 在 340 宽下测到 TRUNC）
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      selectedName,
                      key: const ValueKey('swatch_name'),
                      maxLines: 1,
                      style: tokens.typography.value.copyWith(
                        color: tokens.colors.textPrimary,
                      ),
                    ),
                  ),
                ),
                Text(
                  selectedIndexText,
                  key: const ValueKey('swatch_index'),
                  style: tokens.typography.metricUnit.copyWith(
                    color: tokens.colors.accent,
                  ),
                ),
                SizedBox(width: tokens.spacing.sm),
                Icon(
                  Icons.expand_more_rounded,
                  size: tokens.sizes.controlIconSize,
                  color: tokens.colors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _showPicker(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => _SwatchPicker(
        options: options,
        onSelected: (index) {
          onSelected(index);
          Navigator.of(sheetContext).pop();
        },
      ),
    );
  }
}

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

class _SwatchPicker extends StatelessWidget {
  const _SwatchPicker({required this.options, required this.onSelected});

  final List<SwatchOption> options;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Padding(
      padding: EdgeInsets.all(tokens.spacing.lg),
      child: GlassSurface(
        tier: GlassTier.lens,
        borderRadius: tokens.radii.panelRadius,
        padding: EdgeInsets.all(tokens.spacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '色表（原生索引映射）',
              style: tokens.typography.sectionTitle.copyWith(
                color: tokens.colors.textMuted,
              ),
            ),
            SizedBox(height: tokens.spacing.md),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  for (final option in options)
                    ListTile(
                      key: ValueKey('swatch_option_${option.index}'),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: tokens.spacing.sm,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: tokens.radii.controlRadius,
                      ),
                      title: Text(
                        '${option.name}  ·  ${option.index}',
                        style: tokens.typography.value.copyWith(
                          color: tokens.colors.textPrimary,
                        ),
                      ),
                      subtitle: Container(
                        height: tokens.spacing.lg,
                        margin: EdgeInsets.only(top: tokens.spacing.sm),
                        decoration: BoxDecoration(
                          gradient: option.ramp,
                          borderRadius: tokens.radii.chipRadius,
                          border: Border.all(
                            color: tokens.colors.border,
                            width: 1,
                          ),
                        ),
                      ),
                      onTap: () => onSelected(option.index),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 5 档直方图（稿 `.histogram`：底部一条线，柱体用强调渐变）。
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
                              gradient: tokens.glass.ramps.histogram,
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

/// 只读键值行：null 一律显示成 `—`，不显示 0 冒充读数（设计稿 §0 准确性）。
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

    return Container(
      key: ValueKey('metric_$label'),
      padding: EdgeInsets.all(tokens.sizes.statCardPadding),
      decoration: BoxDecoration(
        color: tokens.colors.field,
        borderRadius: tokens.radii.cardRadius,
        border: Border.all(color: tokens.colors.divider, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value ?? '—',
              style: tokens.typography.metric.copyWith(
                color: value == null
                    ? tokens.colors.textMuted
                    : tokens.colors.textPrimary,
              ),
            ),
          ),
          SizedBox(height: tokens.spacing.sm),
          // label（这张卡在数什么）与 hint（数从哪来）不能互斥：
          // 旧的 hint ?? label 让调用方一给 hint 就把语义弄丢（D-056）。
          // 也不能各占一行：窄档数据面板因此把 4 个动作按钮顶出裁剪区
          // （度量门禁 OFFFOLD 抓到）。同一条基线上用字级与色分层，
          // 高度不变、两块信息都在。
          Text.rich(
            TextSpan(
              children: <InlineSpan>[
                TextSpan(
                  text: label,
                  style: tokens.typography.meta.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
                if (hint != null)
                  TextSpan(
                    // 间隔号不空两格（CJK 惯例），省下的 ~7px 让最长的一条
                    // 「当前绘制点数·诊断读取」在 109px 卡宽里放得下（D-057）。
                    text: '·$hint',
                    style: tokens.typography.micro.copyWith(
                      color: tokens.colors.textMuted,
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// 行内错误（稿：失败必须让用户看见原因，而不是弹一下就消失）。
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

/// 「高级」折叠开关：把次要分区收起来，保证稿上那几组主控件在首屏可见。
class AdvancedToggle extends StatelessWidget {
  const AdvancedToggle({super.key, required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return InkWell(
      key: const ValueKey('advanced_toggle'),
      onTap: onTap,
      borderRadius: tokens.radii.controlRadius,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spacing.md),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '高级（数值裁切 · 背景色）',
                style: tokens.typography.sectionTitle.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
            ),
            Icon(
              open
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: tokens.sizes.controlIconSize,
              color: tokens.colors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
