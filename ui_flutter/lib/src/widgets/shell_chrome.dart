import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_tokens.dart';
import '../theme/contour_mark.dart';
import 'telemetry_hud.dart';

/// 等高线标识。所有路径使用同一套 32 单位坐标，适配不同屏幕密度。
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.size});
  final double size;
  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: ContourMark(context.tokens.colors.accent),
    );
  }
}

/// 只有源文件改变时才更新标题，避免在每帧重复排版。
class ShellTopBar extends StatelessWidget {
  const ShellTopBar({
    super.key,
    required this.sourceLabel,
    required this.sourcePointCount,
    required this.onSource,
    required this.onToggleTheme,
    required this.onOpen,
    required this.onToggleDiagnostics,
    required this.onToggleInspector,
    required this.inspectorOpen,
    required this.diagnosticsOpen,
    required this.compact,
  });

  final String sourceLabel;
  final int sourcePointCount;
  final VoidCallback onSource;
  final VoidCallback onToggleTheme;
  final VoidCallback? onOpen;
  final VoidCallback onToggleDiagnostics;
  final VoidCallback onToggleInspector;
  final bool inspectorOpen;
  final bool diagnosticsOpen;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, box) {
        final full = !compact && box.maxWidth >= 620 * scale;
        final centered = full && box.maxWidth >= 870 * scale;
        final mark = !compact || box.maxWidth >= 350;
        final stacked = box.maxHeight >= 45 * scale;
        final count = Text(
          '${formatThousands(sourcePointCount)} 点',
          key: const ValueKey('source_point_count'),
          style: t.typography.meta.copyWith(color: c.textMuted),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        final file = Text(
          sourceLabel,
          key: const ValueKey('dataset_name'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.typography.crumbCurrent.copyWith(
            color: c.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        );
        final source = Tooltip(
          key: const ValueKey('dataset_menu'),
          message: '$sourceLabel · 数据与导出',
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onSource,
              splashFactory: NoSplash.splashFactory,
              highlightColor: c.textPrimary.withValues(alpha: 0.1),
              borderRadius: t.radii.controlRadius,
              child: Container(
                constraints: BoxConstraints(minHeight: t.sizes.tapTarget),
                padding: EdgeInsets.symmetric(
                  horizontal: centered ? t.spacing.md : t.spacing.xs,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: centered
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (centered) ...[
                          Icon(
                            Icons.description_outlined,
                            size: 16,
                            color: c.textSecondary,
                          ),
                          SizedBox(width: t.spacing.xs),
                        ],
                        Flexible(child: file),
                        if (box.maxWidth >= 380 * scale || centered) ...[
                          SizedBox(width: t.spacing.xs),
                          Icon(
                            Icons.expand_more_rounded,
                            size: 16,
                            color: c.textMuted,
                          ),
                        ],
                      ],
                    ),
                    if (sourcePointCount > 0 && stacked) count,
                  ],
                ),
              ),
            ),
          ),
        );
        final brand = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (mark) ...[
              BrandMark(
                size: compact
                    ? t.sizes.brandMarkSizePhone
                    : t.sizes.brandMarkSize,
              ),
              SizedBox(width: compact ? t.spacing.xs : t.spacing.sm),
            ],
            if (full)
              Text(
                'GeoScatter 3D',
                style: t.typography.shellBrand.copyWith(color: c.textPrimary),
              ),
          ],
        );
        final actions = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (full) ...[
              Tooltip(
                message: Theme.of(context).platform == TargetPlatform.windows
                    ? '打开点云文件  Ctrl+O'
                    : '打开点云文件',
                child: FilledButton.icon(
                  key: const ValueKey('open_document'),
                  onPressed: onOpen,
                  style: FilledButton.styleFrom(
                    minimumSize: Size(0, 34 + math.max(0, (scale - 1) * 18)),
                    tapTargetSize: MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                    padding: EdgeInsets.symmetric(horizontal: t.spacing.md),
                    textStyle: t.typography.navLabel,
                    foregroundColor: c.onAccent,
                    backgroundColor: c.accent,
                    shape: RoundedRectangleBorder(
                      borderRadius: t.radii.controlRadius,
                    ),
                    splashFactory: NoSplash.splashFactory,
                    elevation: 1,
                    shadowColor: c.accent.withValues(alpha: 0.38),
                    backgroundBuilder: (context, states, child) {
                      if (states.contains(WidgetState.disabled)) return child!;
                      final pressed = states.contains(WidgetState.pressed);
                      final hover = states.contains(WidgetState.hovered);
                      return DecoratedBox(
                        decoration: _openButtonDecoration(
                          t,
                          pressed: pressed,
                          hovered: hover,
                        ),
                        child: child,
                      );
                    },
                  ),
                  icon: _Glyph(
                    Icons.folder_open_outlined,
                    size: 18,
                    color: onOpen == null ? c.textMuted : c.onAccent,
                  ),
                  label: const Text('打开点云'),
                ),
              ),
              SizedBox(width: t.spacing.sm),
            ] else
              ToolButton(
                key: const ValueKey('open_document'),
                icon: Icons.folder_open_outlined,
                tooltip: '打开点云文件',
                onPressed: onOpen,
                strong: true,
              ),
            _ToolGroup(
              children: [
                if (!compact)
                  ToolButton(
                    key: const ValueKey('toggle_diagnostics'),
                    icon: Icons.monitor_heart_outlined,
                    tooltip: diagnosticsOpen ? '收起性能诊断' : '性能诊断',
                    onPressed: onToggleDiagnostics,
                    selected: diagnosticsOpen,
                  ),
                ToolButton(
                  key: const ValueKey('theme_mode_toggle'),
                  icon: dark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  tooltip: dark ? '切换到浅色' : '切换到深色',
                  onPressed: onToggleTheme,
                ),
                ToolButton(
                  key: const ValueKey('toggle_inspector'),
                  icon: Icons.view_sidebar_outlined,
                  tooltip: inspectorOpen ? '收起检查器' : '展开检查器',
                  onPressed: onToggleInspector,
                  selected: inspectorOpen,
                ),
              ],
            ),
          ],
        );
        final edge = compact
            ? t.sizes.topBarPaddingPhone
            : t.sizes.topBarPadding;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color.lerp(c.bar, c.field, 0.55)!, c.bar],
            ),
            border: Border(bottom: BorderSide(color: c.divider)),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: edge),
            // 宽屏将文档标题与窗口中轴对齐。窄屏用左对齐保留更多文件名。
            child: Row(
              children: [
                if (centered)
                  Expanded(
                    child: Align(alignment: Alignment.centerLeft, child: brand),
                  )
                else
                  brand,
                if (full && !centered)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: t.spacing.md),
                    child: Container(
                      width: 1,
                      height: t.sizes.controlDividerHeight,
                      color: c.divider,
                    ),
                  ),
                if (centered)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.min(540, box.maxWidth - 610 * scale),
                    ),
                    child: source,
                  )
                else
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: source,
                    ),
                  ),
                if (centered)
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: actions,
                    ),
                  )
                else
                  actions,
              ],
            ),
          ),
        );
      },
    );
  }
}

BoxDecoration _openButtonDecoration(
  AppTokens t, {
  bool pressed = false,
  bool hovered = false,
}) {
  final c = t.colors;
  return BoxDecoration(
    borderRadius: t.radii.controlRadius,
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color.lerp(
          c.accent,
          pressed ? Colors.black : Colors.white,
          pressed
              ? 0.11
              : hovered
              ? 0.16
              : 0.08,
        )!,
        Color.lerp(
          c.accent,
          Colors.black,
          pressed
              ? 0.16
              : hovered
              ? 0
              : 0.045,
        )!,
      ],
    ),
  );
}

/// 只在工具行内部铺底，留出原有的完整触控范围。
class _ToolGroup extends StatelessWidget {
  const _ToolGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          left: 3,
          right: 3,
          top: 5,
          bottom: 5,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.field.withValues(alpha: 0.84),
              borderRadius: BorderRadius.circular(t.radii.control + 2),
              border: Border.all(color: c.divider.withValues(alpha: 0.68)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.045),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
        Row(mainAxisSize: MainAxisSize.min, children: children),
      ],
    );
  }
}

/// 图标视觉尺寸独立于命中区域，保持键盘、触摸和鼠标的操作反馈一致。
class ToolButton extends StatelessWidget {
  const ToolButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.strong = false,
    this.size,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final bool strong;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final extent = size ?? t.sizes.tapTarget;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        selected: selected,
        child: SizedBox.square(
          dimension: extent,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onPressed,
              splashFactory: NoSplash.splashFactory,
              hoverColor: c.textPrimary.withValues(alpha: 0.055),
              highlightColor: c.textPrimary.withValues(alpha: 0.12),
              focusColor: c.accent.withValues(alpha: 0.18),
              borderRadius: t.radii.controlRadius,
              child: Center(
                child: Ink(
                  width: math.min(extent, t.sizes.controlButtonSize),
                  height: math.min(extent, t.sizes.controlButtonSize),
                  decoration: strong && onPressed != null
                      ? _openButtonDecoration(t)
                      : BoxDecoration(
                          color: selected ? c.accentSoft : null,
                          borderRadius: t.radii.controlRadius,
                        ),
                  child: Center(
                    child: _Glyph(
                      icon,
                      size: t.sizes.controlIconSize,
                      color: onPressed == null
                          ? c.textMuted.withValues(alpha: 0.55)
                          : strong
                          ? c.onAccent
                          : selected
                          ? c.accent
                          : c.textPrimary,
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

@immutable
class RailItem {
  const RailItem({
    required this.keyName,
    required this.label,
    required this.icon,
  });
  final String keyName;
  final String label;
  final IconData icon;
}

/// 桌面工具栏和手机底栏使用相同顺序与状态。
class DomainNavigation extends StatelessWidget {
  const DomainNavigation({
    super.key,
    required this.items,
    this.selectedIndex,
    required this.onSelected,
    this.horizontal = false,
    this.camera,
  });
  final List<RailItem> items;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;
  final bool horizontal;
  final Widget? camera;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final line = BorderSide(color: t.colors.divider);
    final buttons = [
      for (var i = 0; i < items.length; i++)
        _DomainButton(
          key: ValueKey('${horizontal ? "nav" : "rail"}_${items[i].keyName}'),
          item: items[i],
          selected: i == selectedIndex,
          onTap: () => onSelected(i),
          horizontal: horizontal,
          index: i,
        ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: horizontal
            ? t.colors.plate
            : Color.lerp(t.colors.bar, t.colors.viewport, 0.4),
        border: horizontal ? Border(top: line) : Border(right: line),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: horizontal
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final b in buttons) Expanded(child: b)],
              )
            : LayoutBuilder(
                builder: (context, box) {
                  final buttonHeight = math.max(
                    t.sizes.tapTarget,
                    math.min(
                      t.sizes.railItemHeight,
                      (box.maxHeight - 16 - (camera == null ? 0 : 108)) /
                          items.length,
                    ),
                  );
                  final contents = Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: t.spacing.sm),
                        child: Column(
                          children: [
                            for (final b in buttons)
                              SizedBox(
                                height: buttonHeight,
                                width: double.infinity,
                                child: b,
                              ),
                          ],
                        ),
                      ),
                      if (camera != null)
                        Padding(
                          padding: EdgeInsets.only(bottom: t.spacing.sm),
                          child: camera,
                        ),
                    ],
                  );
                  if (box.maxHeight >= buttonHeight * items.length + 132) {
                    return contents;
                  }
                  return SingleChildScrollView(
                    key: const ValueKey('dock_scroll'),
                    primary: false,
                    child: contents,
                  );
                },
              ),
      ),
    );
  }
}

class _DomainButton extends StatelessWidget {
  const _DomainButton({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
    required this.horizontal,
    required this.index,
  });
  final RailItem item;
  final bool selected;
  final VoidCallback onTap;
  final bool horizontal;
  final int index;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final color = selected ? c.accent : c.textSecondary;
    final textScaler = MediaQuery.textScalerOf(context);
    final textSize = textScaler.scale(t.typography.navLabel.fontSize ?? 13);
    final desktop = Theme.of(context).platform == TargetPlatform.windows;
    return Tooltip(
      message: desktop ? '${item.label}  Ctrl+${index + 1}' : item.label,
      child: Semantics(
        selected: selected,
        button: true,
        label: item.label,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          borderRadius: t.radii.controlRadius,
          splashFactory: NoSplash.splashFactory,
          hoverColor: c.textPrimary.withValues(alpha: 0.055),
          highlightColor: c.textPrimary.withValues(alpha: 0.1),
          focusColor: c.accent.withValues(alpha: 0.15),
          child: LayoutBuilder(
            builder: (context, box) {
              final showText = horizontal
                  ? box.maxWidth >= 48 + textSize * 2
                  : box.maxHeight >= 34 + textSize * 1.4 &&
                        box.maxWidth >= 16 + textSize * 2;
              return Center(
                child: Ink(
                  width: horizontal
                      ? math.min(box.maxWidth - 12, 100 + textSize * 2)
                      : box.maxWidth - 16,
                  height: box.maxHeight - 8,
                  decoration: BoxDecoration(
                    color: selected ? c.accentSoft : null,
                    borderRadius: BorderRadius.circular(t.radii.control + 3),
                  ),
                  child: Flex(
                    direction: horizontal ? Axis.horizontal : Axis.vertical,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _Glyph(
                        item.icon,
                        color: color,
                        size: t.sizes.railIconSize,
                      ),
                      if (showText) ...[
                        SizedBox(width: t.spacing.sm, height: t.spacing.xs),
                        Text(
                          item.label,
                          style: t.typography.navLabel.copyWith(
                            color: color,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class CameraTools extends StatelessWidget {
  const CameraTools({
    super.key,
    required this.enabled,
    required this.onReset,
    required this.onStandardView,
    this.onDiagnostics,
    this.diagnosticsOpen = false,
  });
  final bool enabled;
  final VoidCallback onReset;
  final VoidCallback onStandardView;
  final VoidCallback? onDiagnostics;
  final bool diagnosticsOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final horizontal = onDiagnostics != null;
    final tools = Flex(
      mainAxisSize: MainAxisSize.min,
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      children: [
        if (!horizontal)
          SizedBox(
            width: 36,
            child: Divider(
              height: t.spacing.md,
              thickness: 1,
              color: t.colors.divider,
            ),
          ),
        ToolButton(
          key: const ValueKey('camera_reset'),
          icon: Icons.center_focus_strong_outlined,
          tooltip: '复位相机',
          onPressed: enabled ? onReset : null,
        ),
        ToolButton(
          key: const ValueKey('camera_standard_view'),
          icon: Icons.view_in_ar_outlined,
          tooltip: '切换标准视角',
          onPressed: enabled ? onStandardView : null,
        ),
        if (horizontal)
          ToolButton(
            key: const ValueKey('camera_diagnostics'),
            icon: Icons.monitor_heart_outlined,
            tooltip: diagnosticsOpen ? '收起诊断' : '性能诊断',
            onPressed: onDiagnostics,
            selected: diagnosticsOpen,
          ),
      ],
    );
    return tools;
  }
}

class ShellStatusStrip extends StatelessWidget {
  const ShellStatusStrip({
    super.key,
    required this.service,
    required this.onToggle,
    this.compact = false,
    this.showGpu = true,
    this.camera,
  });

  final ViewportController service;
  final VoidCallback? onToggle;
  final bool compact;

  /// GPU 名只在够宽的窗口里出现（窄档会被截断成半截）。
  final bool showGpu;
  final Widget? camera;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return DecoratedBox(
      key: ValueKey(compact ? 'status_strip_collapsed' : 'status_strip'),
      decoration: BoxDecoration(
        color: camera == null ? t.colors.bar : t.colors.plate,
        border: Border(top: BorderSide(color: t.colors.divider)),
      ),
      child: Row(
        children: [
          SizedBox(width: showGpu ? t.sizes.statusStripPaddingX : t.spacing.md),
          Expanded(
            child: ListenableBuilder(
              listenable: service,
              builder: (context, child) => TelemetryStatusBar(
                key: const ValueKey('telemetry_status_bar'),
                fps: service.fps,
                frameTimeMs: service.frameTimeMs,
                renderTimeMs: service.renderTimeMs,
                visiblePoints: service.pointCount,
                lodSummary: service.lodSummary,
                gpuName: service.gpuName,
                status: service.status,
                renderPath: service.renderPath,
                compact: compact,
                showGpu: showGpu,
              ),
            ),
          ),
          ?camera,
          ToolButton(
            key: const ValueKey('toggle_status_strip'),
            tooltip: onToggle == null
                ? '当前视图不显示色标'
                : camera != null
                ? (compact ? '显示色标' : '隐藏色标')
                : compact
                ? '展开状态条'
                : '折叠状态条',
            icon: camera != null
                ? Icons.gradient_outlined
                : compact
                ? Icons.keyboard_arrow_up_rounded
                : Icons.keyboard_arrow_down_rounded,
            selected: camera != null && onToggle != null && !compact,
            onPressed: onToggle,
          ),
        ],
      ),
    );
  }
}

/// 一组共享笔画粗细和圆角的工具图标。其他用途保留调用方指定的系统图标。
class _Glyph extends StatelessWidget {
  const _Glyph(this.icon, {required this.size, required this.color});
  final IconData icon;
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) {
    if (!_SymbolPainter.supports(icon)) {
      return Icon(icon, size: size, color: color);
    }
    return CustomPaint(
      size: Size.square(size),
      painter: _SymbolPainter(icon, color),
    );
  }
}

class _SymbolPainter extends CustomPainter {
  const _SymbolPainter(this.icon, this.color);
  final IconData icon;
  final Color color;

  static bool supports(IconData icon) => const <IconData>[
    Icons.layers_outlined,
    Icons.tune_outlined,
    Icons.query_stats_outlined,
    Icons.folder_open_outlined,
    Icons.monitor_heart_outlined,
    Icons.view_sidebar_outlined,
    Icons.view_in_ar_outlined,
    Icons.center_focus_strong_outlined,
  ].contains(icon);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24);
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(Offset(x1, y1), Offset(x2, y2), pen);
    switch (icon) {
      case Icons.folder_open_outlined:
        canvas.drawPath(
          Path()
            ..moveTo(4.5, 20)
            ..quadraticBezierTo(2, 20, 2, 17.5)
            ..lineTo(2, 6.5)
            ..quadraticBezierTo(2, 4, 4.5, 4)
            ..lineTo(9, 4)
            ..lineTo(11.5, 6.6)
            ..lineTo(19.5, 6.6)
            ..quadraticBezierTo(22, 6.6, 22, 9.1)
            ..lineTo(22, 17.5)
            ..quadraticBezierTo(22, 20, 19.5, 20)
            ..close(),
          pen,
        );
        line(2, 9.8, 22, 9.8);
      case Icons.layers_outlined:
        canvas.drawPath(
          Path()
            ..moveTo(2, 8)
            ..lineTo(12, 2.8)
            ..lineTo(22, 8)
            ..lineTo(12, 13.2)
            ..close()
            ..moveTo(2, 12.1)
            ..lineTo(12, 17.3)
            ..lineTo(22, 12.1)
            ..moveTo(2, 16.2)
            ..lineTo(12, 21.4)
            ..lineTo(22, 16.2),
          pen,
        );
      case Icons.tune_outlined:
        for (final (x, y) in const [(8.0, 5.0), (16.0, 12.0), (10.0, 19.0)]) {
          line(2.5, y, x - 2.25, y);
          line(x + 2.25, y, 21.5, y);
          canvas.drawCircle(Offset(x, y), 2.25, pen);
        }
      case Icons.query_stats_outlined:
        for (final (x, h) in const [(2.5, 7.0), (10.0, 17.0), (17.5, 12.0)]) {
          canvas.drawRRect(
            RRect.fromLTRBR(
              x,
              20.5 - h,
              x + 4.0,
              20.5,
              const Radius.circular(1.15),
            ),
            pen,
          );
        }
      case Icons.monitor_heart_outlined:
        canvas.drawPath(
          Path()
            ..moveTo(1.5, 12.8)
            ..lineTo(6, 12.8)
            ..lineTo(9.3, 4.1)
            ..lineTo(13.7, 20)
            ..lineTo(17.7, 9.5)
            ..lineTo(19.5, 12.8)
            ..lineTo(22.5, 12.8),
          pen,
        );
      case Icons.view_sidebar_outlined:
        canvas.drawRRect(
          RRect.fromLTRBR(1.8, 4, 22.2, 20, const Radius.circular(3.6)),
          pen,
        );
        line(14.6, 4, 14.6, 20);
        line(17.5, 8.5, 19.3, 8.5);
        line(17.5, 12, 19.3, 12);
      case Icons.center_focus_strong_outlined:
        canvas.drawCircle(const Offset(12, 12), 7.8, pen);
        line(12, 1, 12, 6.2);
        line(12, 17.8, 12, 23);
        line(1, 12, 6.2, 12);
        line(17.8, 12, 23, 12);
        canvas.drawCircle(
          const Offset(12, 12),
          2,
          pen..style = PaintingStyle.fill,
        );
      case Icons.view_in_ar_outlined:
        canvas.drawPath(
          Path()
            ..moveTo(3.4, 7)
            ..lineTo(12, 2.3)
            ..lineTo(20.6, 7)
            ..lineTo(20.6, 17)
            ..lineTo(12, 21.7)
            ..lineTo(3.4, 17)
            ..close()
            ..moveTo(3.4, 7)
            ..lineTo(12, 12)
            ..lineTo(20.6, 7)
            ..moveTo(12, 12)
            ..lineTo(12, 21.7),
          pen,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SymbolPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.icon != icon;
}
