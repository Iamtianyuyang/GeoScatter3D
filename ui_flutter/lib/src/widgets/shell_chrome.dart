import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';
import 'telemetry_hud.dart';

const double _degreesToRadians = math.pi / 180;

/// 主壳的 chrome 零件（顶栏、rail、概览卡、状态条、视口浮层按钮）。
///
/// 全部按 `examples/GeoScatter3D_LiquidGlass/interactive_prototype.html` 的
/// `.topbar` / `.rail` / `.context-card` / `.status` / `.viewport-fab` /
/// `.mobile-nav` 复刻，数值一律来自 [AppTokens]。这里没有任何业务判断与动作名，
/// 交互一律以回调上抛给 `MainShell`。

/// 品牌方块（稿 `.mark`：38 见方、圆角 12、-12° 旋转、2×2 四点，第 2/3 点半透）。
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size});

  final double? size;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final side = size ?? tokens.sizes.brandMarkSize;

    return Transform.rotate(
      // 稿 `.mark { transform: rotate(-12deg) }`
      angle: tokens.sizes.brandMarkAngleDegrees * _degreesToRadians,
      child: Container(
        width: side,
        height: side,
        padding: EdgeInsets.all(side * 0.21),
        decoration: BoxDecoration(
          gradient: tokens.glass.ramps.brandMark,
          borderRadius: tokens.radii.controlRadius,
          boxShadow: tokens.glass.elevation.control,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final cell = (constraints.maxWidth - tokens.spacing.xs / 2) / 2;
            return Wrap(
              spacing: tokens.spacing.xs / 2,
              runSpacing: tokens.spacing.xs / 2,
              children: <Widget>[
                for (var index = 0; index < 4; index++)
                  Container(
                    width: cell,
                    height: cell,
                    decoration: BoxDecoration(
                      color: tokens.glass.ramps.brandDot.withValues(
                        alpha: index == 1 || index == 2 ? 0.5 : 0.8,
                      ),
                      borderRadius: BorderRadius.circular(
                        tokens.sizes.hairline * 3,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 顶栏胶囊（稿 `.topbar`：通宽一条，高 66/62/57，圆角 23）。
///
/// 中间是面包屑（工作台 › 当前域 / 数据源），右侧三枚图标按钮。稿里的
/// `UI CONCEPT · DEMO` 标签与 `GeoScatter3D / VULKAN RENDER STUDY` 水印按
/// 用户决定**不实现**——真实应用不该自我标注为演示。
class ShellTopBar extends StatelessWidget {
  const ShellTopBar({
    super.key,
    required this.domainLabel,
    required this.sourceLabel,
    required this.onToggleTheme,
    required this.onToggleDiagnostics,
    required this.onToggleInspector,
    required this.inspectorOpen,
    required this.diagnosticsOpen,
    this.showBreadcrumb = true,
    this.brandSize,
    this.compactBrand = false,
  });

  final String? domainLabel;
  final String sourceLabel;
  final VoidCallback onToggleTheme;
  final VoidCallback onToggleDiagnostics;
  final VoidCallback onToggleInspector;
  final bool inspectorOpen;
  final bool diagnosticsOpen;
  final bool showBreadcrumb;
  final double? brandSize;

  /// 手机档：品牌名 14px、副行 8px（稿 @620），否则 430 宽会截成"GeoScatt…"。
  final bool compactBrand;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return GlassSurface(
      borderRadius: tokens.radii.topBarRadius,
      padding: EdgeInsets.symmetric(
        // 稿 `.topbar` 内距 17px，`@620` 收到 11px；之前一律用 spacing.lg(16)，
        // 412 宽下顶栏右组溢出 6.5px。
        horizontal: compactBrand
            ? tokens.sizes.topBarPaddingPhone
            : tokens.sizes.topBarPadding,
        vertical: tokens.spacing.sm,
      ),
      child: LayoutBuilder(
        builder: (context, barBox) {
          // 左簇只能占“剩余”，不能参与 flex 平分：之前 brand(Flexible) +
          // breadcrumb(Expanded) + Spacer 三个 flex 各自吃掉一份 slack，
          // 实测右组图标离条右边界差 416px；只留一个 flex 项时窄档又会溢出。
          final iconsWidth =
              tokens.sizes.tapTarget * 3 + tokens.sizes.iconGap * 2;
          final leftBudget = (barBox.maxWidth - iconsWidth - tokens.spacing.md)
              .clamp(0.0, 1e9);
          return Row(
            children: <Widget>[
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: leftBudget),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    BrandMark(size: brandSize),
                    SizedBox(width: tokens.spacing.md),
                    Flexible(
                      // 可压缩，但最宽 260：品牌不参与"平分 slack"，只吸收缺口。
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        // 顶栏高度是量出来的（66/62/57），不是随文字长高的：200% 字号时先弃掉
                        // 装饰性副行（SCIENTIFIC VIEWER），保住品牌名可读且不溢出（稿 §3）。
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final scaler = MediaQuery.textScalerOf(context);
                            final nameHeight = scaler.scale(
                              tokens.typography.shellBrand.fontSize ?? 18,
                            );
                            final subHeight = scaler.scale(
                              tokens.typography.brand.fontSize ?? 10,
                            );
                            // 手机档弃装饰性副行：'SCIENTIFIC VIEWER' 比品牌名宽，
                            // 360 下会把左簇撑成「GeoSca…」（标准 A 逐张复核抓到）。
                            final showSub =
                                !compactBrand &&
                                constraints.maxHeight >=
                                    nameHeight + subHeight + tokens.spacing.xs;

                            return Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  'GeoScatter 3D',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.typography.shellBrand.copyWith(
                                    fontSize: compactBrand
                                        ? tokens.sizes.brandNamePhone
                                        : tokens.typography.shellBrand.fontSize,
                                    color: tokens.colors.textPrimary,
                                  ),
                                ),
                                if (showSub) ...<Widget>[
                                  SizedBox(height: tokens.spacing.xs / 2),
                                  Text(
                                    'SCIENTIFIC VIEWER',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.typography.brand.copyWith(
                                      fontSize: compactBrand
                                          ? tokens.sizes.brandSubPhone
                                          : tokens.typography.brand.fontSize,
                                      letterSpacing: compactBrand ? 1.6 : 2.3,
                                      color: tokens.colors.textMuted,
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    if (showBreadcrumb) ...<Widget>[
                      SizedBox(width: tokens.spacing.lg),
                      Flexible(
                        child: _Breadcrumb(
                          domainLabel: domainLabel,
                          sourceLabel: sourceLabel,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Spacer(),
              GlassIconButton(
                key: const ValueKey('theme_mode_toggle'),
                icon: dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
                tooltip: dark ? '切换到浅色' : '切换到深色',
                onPressed: onToggleTheme,
              ),
              SizedBox(width: tokens.sizes.iconGap),
              GlassIconButton(
                key: const ValueKey('toggle_diagnostics'),
                icon: Icons.bar_chart_rounded,
                tooltip: diagnosticsOpen ? '收起性能诊断' : '展开性能诊断',
                selected: diagnosticsOpen,
                onPressed: onToggleDiagnostics,
              ),
              SizedBox(width: tokens.sizes.iconGap),
              GlassIconButton(
                key: const ValueKey('toggle_inspector'),
                icon: Icons.tune_rounded,
                tooltip: inspectorOpen ? '收起检查器' : '展开检查器',
                selected: inspectorOpen,
                onPressed: onToggleInspector,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.domainLabel, required this.sourceLabel});

  final String? domainLabel;
  final String sourceLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = domainLabel ?? '点云工作台';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Flexible(
          child: Text(
            '工作台',
            key: const ValueKey('crumb_root'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.typography.crumb.copyWith(
              color: tokens.colors.textMuted,
            ),
          ),
        ),
        SizedBox(width: tokens.spacing.md),
        Icon(
          Icons.chevron_right_rounded,
          size: tokens.sizes.controlIconSize,
          color: tokens.colors.textMuted,
        ),
        SizedBox(width: tokens.spacing.md),
        Flexible(
          child: RichText(
            key: const ValueKey('crumb_domain'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            text: TextSpan(
              style: tokens.typography.crumb.copyWith(
                color: tokens.colors.textSecondary,
              ),
              children: <InlineSpan>[
                TextSpan(
                  text: label,
                  style: tokens.typography.crumbCurrent.copyWith(
                    color: tokens.colors.textPrimary,
                  ),
                ),
                TextSpan(text: '  /  $sourceLabel'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 图标按钮（稿 `.iconbtn`：39 见方、圆角 12、hover 提亮、选中态填 field+描边）。
class GlassIconButton extends StatefulWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.size,
    this.strong = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;

  /// 纯图标（无选中态语义）时用主文本色：次级色在玻璃上实测只有 2.0-2.9:1，
  /// 达不到非文本 3:1 的底线（标准 C 抓到）。
  final bool strong;

  /// 视觉边长（稿 39 / 手机 35）。命中区另按 [AppSizeTokens.tapTarget] 兜底。
  final double? size;

  @override
  State<GlassIconButton> createState() => _GlassIconButtonState();
}

class _GlassIconButtonState extends State<GlassIconButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final side = widget.size ?? tokens.sizes.controlButtonSize;
    final enabled = widget.onPressed != null;
    final foreground = !enabled
        ? tokens.colors.textMuted
        : widget.selected || widget.strong
        ? tokens.colors.textPrimary
        : tokens.colors.textSecondary;

    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        excludeFromSemantics: true,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            child: AnimatedScale(
              // 稿 §4：按下 0.975，90-130ms。
              scale: _pressed ? tokens.motion.pressScale : 1,
              duration: resolveMotion(context, tokens.motion.press),
              curve: tokens.motion.standard,
              child: SizedBox(
                width: tokens.sizes.tapTarget,
                height: tokens.sizes.tapTarget,
                child: Center(
                  child: AnimatedContainer(
                    duration: resolveMotion(context, tokens.motion.fast),
                    curve: tokens.motion.standard,
                    width: side,
                    height: side,
                    decoration: BoxDecoration(
                      // 稿：hover/选中填 --field；未选中完全透明。
                      color: widget.selected || _hovered
                          ? tokens.colors.field
                          : Colors.transparent,
                      borderRadius: tokens.radii.controlRadius,
                      border: Border.all(
                        color: widget.selected
                            ? tokens.colors.border
                            : Colors.transparent,
                        width: tokens.sizes.hairline,
                      ),
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: widget.onPressed,
                        customBorder: RoundedRectangleBorder(
                          borderRadius: tokens.radii.controlRadius,
                        ),
                        child: Icon(
                          widget.icon,
                          size: tokens.sizes.controlIconSize,
                          color: foreground,
                        ),
                      ),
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

/// 左侧三域 rail（稿 `.rail`：宽 62、圆角 24、内距 7、项间 7）。
class RailDock extends StatelessWidget {
  const RailDock({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.axis = Axis.vertical,
    this.slideIn,
  });

  final List<RailItem> items;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;
  final Axis axis;
  final Offset? slideIn;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    final surface = GlassSurface(
      borderRadius: tokens.radii.dockRadius,
      padding: EdgeInsets.symmetric(
        horizontal: tokens.sizes.railPadding,
        vertical: tokens.sizes.railPaddingY,
      ),
      child: Flex(
        direction: axis,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var index = 0; index < items.length; index++) ...<Widget>[
            RailItemButton(
              key: ValueKey('rail_${items[index].keyName}'),
              item: items[index],
              selected: index == selectedIndex,
              onTap: () => onSelected(index),
            ),
            if (index != items.length - 1)
              SizedBox(
                width: axis == Axis.horizontal ? tokens.sizes.railGap : 0,
                height: axis == Axis.vertical ? tokens.sizes.railGap : 0,
              ),
          ],
        ],
      ),
    );

    // rail 厚度 = dockThickness（面板/概览卡让开的距离用它算，必须同源）。
    final sized = axis == Axis.vertical
        ? SizedBox(width: tokens.sizes.dockThickness, child: surface)
        : SizedBox(height: tokens.sizes.dockThickness, child: surface);

    if (slideIn == null) return sized;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: resolveMotion(context, tokens.motion.fast),
      curve: tokens.motion.standard,
      builder: (context, value, dock) => Opacity(
        opacity: value,
        child: Transform.translate(offset: slideIn! * (1 - value), child: dock),
      ),
      child: sized,
    );
  }
}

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

/// rail 单项（稿 `.rail-btn`：47×58、圆角 17、图标 21 + 10px 中文标签）。
class RailItemButton extends StatelessWidget {
  const RailItemButton({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final RailItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: Tooltip(
        message: item.label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: tokens.radii.cardRadius,
          child: AnimatedContainer(
            duration: resolveMotion(context, tokens.motion.fast),
            curve: tokens.motion.standard,
            width: tokens.sizes.railItemWidth,
            height: tokens.sizes.railItemHeight,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? tokens.colors.field : null,
              borderRadius: tokens.radii.cardRadius,
              // 稿 `.rail-btn.active`：box-shadow: inset 0 0 0 1px --faint
              // 语义就是"一圈极细内环"，用 border 表达，避免在组件里现编 BoxShadow。
              border: selected
                  ? Border.all(
                      color: tokens.colors.divider,
                      width: tokens.sizes.hairline,
                    )
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  item.icon,
                  size: tokens.sizes.railIconSize,
                  color: selected
                      ? tokens.colors.accent
                      : tokens.colors.textSecondary,
                ),
                SizedBox(height: tokens.spacing.xs),
                Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.navLabel.copyWith(
                    color: selected
                        ? tokens.colors.accent
                        : tokens.colors.textSecondary,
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

/// 窄档底部的三域切换胶囊（稿 `.mobile-nav`）。
class DomainNavPill extends StatelessWidget {
  const DomainNavPill({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<RailItem> items;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return GlassSurface(
      key: const ValueKey('domain_nav'),
      borderRadius: tokens.radii.cardRadius,
      padding: EdgeInsets.all(tokens.spacing.xs + 1),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var index = 0; index < items.length; index++) ...<Widget>[
            if (index > 0) SizedBox(width: tokens.spacing.xs + 1),
            InkWell(
              key: ValueKey('nav_${items[index].keyName}'),
              onTap: () => onSelected(index),
              borderRadius: tokens.radii.controlRadius,
              child: AnimatedContainer(
                duration: resolveMotion(context, tokens.motion.fast),
                curve: tokens.motion.standard,
                padding: EdgeInsets.symmetric(
                  horizontal: tokens.spacing.lg,
                  vertical: tokens.spacing.sm,
                ),
                decoration: BoxDecoration(
                  color: index == selectedIndex ? tokens.colors.field : null,
                  borderRadius: tokens.radii.controlRadius,
                ),
                child: Text(
                  items[index].label,
                  style: tokens.typography.meta.copyWith(
                    color: index == selectedIndex
                        ? tokens.colors.accent
                        : tokens.colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 左上「当前数据集」概览卡（稿 `.context-card`：252 宽、圆角 18）。
///
/// 内容全部来自真实状态：名称/规模来自 [ViewportController]，状态点来自
/// `ready/error`。稿里那句"示例状态，仅供版式预览"在真实应用里不成立，删掉。
class DatasetContextCard extends StatelessWidget {
  const DatasetContextCard({
    super.key,
    required this.service,
    required this.sourceLabel,
  });

  final ViewportController service;
  final String sourceLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ListenableBuilder(
      listenable: service,
      builder: (context, child) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: tokens.sizes.contextCardWidth),
        child: GlassSurface(
          key: const ValueKey('dataset_context_card'),
          borderRadius: tokens.radii.cardRadius,
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spacing.lg,
            vertical: tokens.spacing.md + 3,
          ),
          shadows: tokens.glass.elevation.lens,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'CURRENT DATASET',
                style: tokens.typography.micro.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
              SizedBox(height: tokens.spacing.sm),
              Text(
                service.error != null ? '引擎不可用' : sourceLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.typography.contextTitle.copyWith(
                  color: tokens.colors.textPrimary,
                ),
              ),
              SizedBox(height: tokens.spacing.sm),
              Text(
                service.ready
                    ? '${formatPointCount(service.pointCount)} 点云 · '
                          '${service.renderPath}'
                    : '等待引擎就绪',
                maxLines: 2,
                style: tokens.typography.body.copyWith(
                  color: tokens.colors.textSecondary,
                ),
              ),
              SizedBox(height: tokens.spacing.md),
              _CardFootnote(service: service),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardFootnote extends StatelessWidget {
  const _CardFootnote({required this.service});

  final ViewportController service;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final ready = service.ready && service.error == null;
    final dot = ready
        ? tokens.colors.statusReady
        : (service.error != null
              ? tokens.colors.error
              : tokens.colors.textMuted);

    return Row(
      children: <Widget>[
        Container(
          width: tokens.sizes.statusDot,
          height: tokens.sizes.statusDot,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        SizedBox(width: tokens.spacing.sm),
        // 脚注不重列 GPU（状态条已有），允许跳两行，避免被省略号截成「RTX 4…」
        Flexible(
          child: Text(
            ready
                ? (service.lodSummary.isEmpty
                      ? '单数据集模式 · 实时读取'
                      : service.lodSummary)
                : service.status,
            key: const ValueKey('context_card_state'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: tokens.typography.meta.copyWith(
              color: tokens.colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

/// 底部状态条（稿 `.status`：高 53/47/44、圆角 18、内距 18、项间 20）。
class ShellStatusStrip extends StatelessWidget {
  const ShellStatusStrip({
    super.key,
    required this.service,
    required this.onToggle,
    this.compact = false,
    this.showGpu = true,
  });

  final ViewportController service;
  final VoidCallback onToggle;
  final bool compact;

  /// GPU 名只在够宽的窗口里出现（窄档会被截断成半截）。
  final bool showGpu;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ListenableBuilder(
      listenable: service,
      builder: (context, child) => GlassSurface(
        key: ValueKey(compact ? 'status_strip_collapsed' : 'status_strip'),
        borderRadius: tokens.radii.cardRadius,
        padding: EdgeInsets.symmetric(
          horizontal: tokens.sizes.statusStripPaddingX,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TelemetryStatusBar(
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
            SizedBox(width: tokens.spacing.sm),
            GlassIconButton(
              key: const ValueKey('toggle_status_strip'),
              icon: compact
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              tooltip: compact ? '展开状态条' : '折叠状态条',
              strong: true,
              size: compact ? tokens.sizes.iconButtonPhone : null,
              onPressed: onToggle,
            ),
          ],
        ),
      ),
    );
  }
}

/// 视口右下角浮层（稿 `.viewport-fab`：圆角 17、内距 6、项间 4）。
///
/// 稿里三枚按钮是纯装饰的对话/3D/星号，按用户决定换成真实能力：
/// 复位相机、标准视角（导航球同源）、性能诊断。
class ViewportFab extends StatelessWidget {
  const ViewportFab({
    super.key,
    required this.enabled,
    required this.onReset,
    required this.onStandardView,
    required this.onDiagnostics,
    required this.diagnosticsOpen,
    this.iconSize,
  });

  final bool enabled;
  final VoidCallback onReset;
  final VoidCallback onStandardView;
  final VoidCallback onDiagnostics;
  final bool diagnosticsOpen;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return GlassSurface(
      key: const ValueKey('viewport_fab'),
      borderRadius: tokens.radii.cardRadius,
      padding: EdgeInsets.all(tokens.sizes.fabPadding),
      shadows: tokens.glass.elevation.lens,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          GlassIconButton(
            key: const ValueKey('camera_reset'),
            icon: Icons.refresh_rounded,
            tooltip: '复位相机',
            size: iconSize,
            onPressed: enabled ? onReset : null,
          ),
          SizedBox(width: tokens.sizes.fabGap),
          GlassIconButton(
            key: const ValueKey('camera_standard_view'),
            icon: Icons.crop_square_rounded,
            tooltip: '标准视角（六个预置方向循环）',
            size: iconSize,
            onPressed: enabled ? onStandardView : null,
          ),
          SizedBox(width: tokens.sizes.fabGap),
          GlassIconButton(
            key: const ValueKey('camera_diagnostics'),
            icon: Icons.speed_rounded,
            tooltip: diagnosticsOpen ? '收起诊断' : '性能诊断',
            size: iconSize,
            selected: diagnosticsOpen,
            onPressed: onDiagnostics,
          ),
        ],
      ),
    );
  }
}

/// 紧凑档底部浮层顶部的抓取条（稿 `.panel:after`）。
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Center(
      child: Container(
        width: tokens.sizes.grabHandleWidth,
        height: tokens.sizes.grabHandleHeight,
        decoration: BoxDecoration(
          color: tokens.colors.border,
          borderRadius: tokens.radii.pillRadius,
        ),
      ),
    );
  }
}
