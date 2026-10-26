import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../presentation/viewport_controller.dart';
import '../presentation/viewport_controller_factory.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import '../widgets/glass_surface.dart';
import '../widgets/telemetry_hud.dart';
import '../widgets/viewport_canvas.dart';

/// 全屏点云工作台：画布是底层，其余全部是浮在玻璃上的按需 chrome。
///
/// 宽屏为「顶栏 + 左右浮动 dock + 底部状态条」；紧凑档（窄窗口 / 手机竖屏）
/// 收敛为「顶栏 + 底部单条 dock + 溢出工具面板 + 底部状态条」，面板改作底部
/// 浮层，保证竖屏不挤压视口。
class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    this.viewport,
    this.service,
    this.createController,
  });

  /// 测试可注入轻量占位；正式应用默认创建真实 Vulkan 视口。
  final Widget? viewport;

  /// 外部已有状态中枢时可注入；否则由 Shell 负责创建与释放。
  final ViewportController? service;
  final ViewportController Function()? createController;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int? _workspaceIndex;
  int? _toolIndex;
  bool? _statusExpanded;
  bool _overflowOpen = false;
  late final bool _ownsService;
  late final ViewportController _service;

  @override
  void initState() {
    super.initState();
    _ownsService = widget.service == null;
    _service =
        widget.service ??
        (widget.createController ?? createViewportController)();
  }

  @override
  void dispose() {
    if (_ownsService) _service.dispose();
    super.dispose();
  }

  void _toggleWorkspace(int index) {
    setState(() {
      _overflowOpen = false;
      _workspaceIndex = _workspaceIndex == index ? null : index;
      if (_workspaceIndex != null) _toolIndex = null;
    });
  }

  void _toggleTool(int index) {
    setState(() {
      _overflowOpen = false;
      _toolIndex = _toolIndex == index ? null : index;
      if (_toolIndex != null) _workspaceIndex = null;
    });
  }

  String get _activeSectionTitle {
    final workspace = _workspaceIndex;
    if (workspace != null) return _workspaceSections[workspace].title;
    final tool = _toolIndex;
    if (tool != null) return _rightTools[tool].title;
    return '点云工作台';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final brightness = Theme.of(context).brightness;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: appOverlayStyle(tokens, brightness),
      child: Scaffold(
        backgroundColor: tokens.colors.viewport,
        body: LayoutBuilder(
          builder: (context, window) {
            final compact = window.maxWidth < tokens.sizes.compactBreakpoint;
            final short = window.maxHeight < tokens.sizes.shortBreakpoint;
            final statusExpanded = _statusExpanded ?? !short;
            final statusHeight = statusExpanded
                ? tokens.sizes.statusStripHeight
                : tokens.sizes.statusStripCollapsedHeight;
            // 视口自带的相机控制条要让开 chrome，避免叠在 dock 之上。
            final viewportInsets = EdgeInsets.only(
              right: compact
                  ? tokens.spacing.lg
                  : tokens.sizes.dockThickness + tokens.spacing.lg,
              bottom:
                  statusHeight +
                  tokens.spacing.lg +
                  (compact
                      ? tokens.sizes.dockThickness + tokens.spacing.md
                      : 0),
            );

            return Stack(
              children: <Widget>[
                Positioned.fill(
                  child: KeyedSubtree(
                    key: const ValueKey('center_viewport_panel'),
                    child:
                        widget.viewport ??
                        ViewportCanvas(
                          key: const ValueKey('main_viewport'),
                          service: _service,
                          embedded: true,
                          controlInsets: viewportInsets,
                        ),
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spacing.md),
                    child: _buildChrome(
                      context,
                      tokens,
                      compact: compact,
                      statusExpanded: statusExpanded,
                      statusHeight: statusHeight,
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

  Widget _buildChrome(
    BuildContext context,
    AppTokens tokens, {
    required bool compact,
    required bool statusExpanded,
    required double statusHeight,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final panelTop = tokens.sizes.topBarHeight + tokens.sizes.floatingGap;
        final dockReserve = compact
            ? tokens.sizes.dockThickness + tokens.spacing.sm
            : 0.0;
        final contentBottom = statusHeight + tokens.spacing.sm + dockReserve;
        final panelWidth = math.min(
          tokens.sizes.panelMaxWidth,
          math.max(
            0.0,
            width - tokens.sizes.dockThickness - tokens.spacing.md * 2,
          ),
        );
        final panelHeight = math.min(
          height * tokens.sizes.panelMaxHeightFactor,
          math.max(0.0, height - panelTop - contentBottom),
        );
        final workspaceOpen = _workspaceIndex != null;
        final toolOpen = _toolIndex != null;

        return Stack(
          children: <Widget>[
            if (_overflowOpen)
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey('overflow_dismiss_layer'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _overflowOpen = false),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: resolveMotion(context, tokens.motion.slow),
                    curve: tokens.motion.standard,
                    builder: (context, value, scrim) =>
                        Opacity(opacity: value, child: scrim),
                    child: ColoredBox(color: tokens.glass.material.scrim),
                  ),
                ),
              ),

            // ---- 面板：宽屏贴在 dock 内侧，紧凑档升为底部浮层 ----
            if (workspaceOpen)
              Positioned(
                left: compact
                    ? 0
                    : tokens.sizes.dockThickness + tokens.sizes.floatingGap,
                right: compact ? 0 : null,
                top: compact ? null : panelTop,
                bottom: compact ? 0 : null,
                width: compact ? null : panelWidth,
                height: panelHeight,
                child: _PanelEntrance(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: panelHeight),
                      child: _GlassPanel(
                        key: const ValueKey('left_project_drawer'),
                        title: _workspaceSections[_workspaceIndex!].title,
                        onClose: () => setState(() => _workspaceIndex = null),
                        child: _WorkspaceDrawerContent(
                          section: _workspaceSections[_workspaceIndex!],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (toolOpen)
              Positioned(
                left: compact ? 0 : null,
                right: compact
                    ? 0
                    : tokens.sizes.dockThickness + tokens.sizes.floatingGap,
                top: compact ? null : panelTop,
                bottom: compact ? 0 : null,
                width: compact ? null : panelWidth,
                height: panelHeight,
                child: _PanelEntrance(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: panelHeight),
                      child: _GlassPanel(
                        key: const ValueKey('right_property_drawer'),
                        title: _rightTools[_toolIndex!].title,
                        onClose: () => setState(() => _toolIndex = null),
                        child: const _PropertySkeleton(),
                      ),
                    ),
                  ),
                ),
              ),

            // ---- 顶栏：左品牌胶囊 + 右动作胶囊，中间让给点云 ----
            Positioned(
              left: 0,
              top: 0,
              height: tokens.sizes.topBarHeight,
              child: _ChromeEntrance(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _TopBar(
                    key: const ValueKey('top_bar'),
                    title: _activeSectionTitle,
                    maxWidth: width * 0.52,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              height: tokens.sizes.topBarHeight,
              child: _ChromeEntrance(
                child: const Align(
                  alignment: Alignment.centerRight,
                  child: _TopActions(key: ValueKey('top_actions')),
                ),
              ),
            ),

            // ---- dock ----
            if (!compact) ...<Widget>[
              Positioned(
                left: 0,
                top: panelTop,
                bottom: contentBottom,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _Dock(
                    key: const ValueKey('workspace_dock'),
                    axis: Axis.vertical,
                    children: <Widget>[
                      for (
                        var index = 0;
                        index < _workspaceSections.length;
                        index++
                      )
                        _DockButton(
                          key: ValueKey(
                            'dock_${_workspaceSections[index].keyName}',
                          ),
                          tooltip: _workspaceSections[index].label,
                          icon: _workspaceSections[index].icon,
                          selected: _workspaceIndex == index,
                          onPressed: () => _toggleWorkspace(index),
                        ),
                    ],
                  ),
                ),
              ),
              Positioned(
                right: 0,
                top: panelTop,
                bottom: contentBottom,
                child: Align(
                  alignment: Alignment.topRight,
                  child: _Dock(
                    key: const ValueKey('property_dock'),
                    axis: Axis.vertical,
                    slideIn: Offset(tokens.motion.railRise, 0),
                    children: <Widget>[
                      for (var index = 0; index < _rightTools.length; index++)
                        _DockButton(
                          key: ValueKey('dock_${_rightTools[index].keyName}'),
                          tooltip: _rightTools[index].label,
                          icon: _rightTools[index].icon,
                          selected: _toolIndex == index,
                          onPressed: () => _toggleTool(index),
                        ),
                    ],
                  ),
                ),
              ),
            ] else
              Positioned(
                left: 0,
                right: 0,
                bottom: statusHeight + tokens.spacing.sm,
                child: Center(
                  child: _Dock(
                    key: const ValueKey('workspace_dock'),
                    axis: Axis.horizontal,
                    slideIn: Offset(0, tokens.motion.railRise),
                    children: <Widget>[
                      for (
                        var index = 0;
                        index < _workspaceSections.length;
                        index++
                      )
                        _DockButton(
                          key: ValueKey(
                            'dock_${_workspaceSections[index].keyName}',
                          ),
                          tooltip: _workspaceSections[index].label,
                          icon: _workspaceSections[index].icon,
                          selected: _workspaceIndex == index,
                          onPressed: () => _toggleWorkspace(index),
                        ),
                      _DockDivider(axis: Axis.vertical),
                      _DockButton(
                        key: const ValueKey('dock_more'),
                        tooltip: '更多工具',
                        icon: Icons.more_horiz_rounded,
                        selected: _toolIndex != null || _overflowOpen,
                        onPressed: () =>
                            setState(() => _overflowOpen = !_overflowOpen),
                      ),
                    ],
                  ),
                ),
              ),

            // ---- 紧凑档工具溢出面板 ----
            if (compact && _overflowOpen)
              Positioned(
                left: 0,
                right: 0,
                bottom: contentBottom,
                child: _PanelEntrance(
                  child: GlassSurface(
                    key: const ValueKey('compact_tool_sheet'),
                    borderRadius: tokens.radii.panelRadius,
                    padding: EdgeInsets.symmetric(
                      horizontal: tokens.spacing.lg,
                      vertical: tokens.spacing.sm,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (var index = 0; index < _rightTools.length; index++)
                          _SheetRow(
                            key: ValueKey(
                              'sheet_${_rightTools[index].keyName}',
                            ),
                            icon: _rightTools[index].icon,
                            label: _rightTools[index].title,
                            selected: _toolIndex == index,
                            onPressed: () => _toggleTool(index),
                          ),
                      ],
                    ),
                  ),
                ),
              ),

            // ---- 底部状态条 ----
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: statusHeight,
              child: _ChromeEntrance(
                fromAbove: false,
                child: statusExpanded
                    ? _StatusStrip(
                        key: const ValueKey('status_strip'),
                        service: _service,
                        onToggle: () => setState(() => _statusExpanded = false),
                      )
                    : _StatusStrip(
                        key: const ValueKey('status_strip_collapsed'),
                        service: _service,
                        compact: true,
                        onToggle: () => setState(() => _statusExpanded = true),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 顶栏：品牌 + 当前面板标题 + 主题切换。
class _TopBar extends StatelessWidget {
  const _TopBar({super.key, required this.title, required this.maxWidth});

  /// 当前分区名；null 表示紧凑档，只显示品牌。
  final String? title;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: GlassSurface(
        borderRadius: tokens.radii.pillRadius,
        padding: EdgeInsets.symmetric(horizontal: tokens.spacing.lg),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: Text(
                'GeoScatter 3D',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.typography.shellBrand.copyWith(
                  color: tokens.colors.textPrimary,
                ),
              ),
            ),
            if (title != null) ...<Widget>[
              SizedBox(width: tokens.spacing.md),
              Container(
                width: tokens.sizes.hairline,
                height: tokens.sizes.controlDividerHeight,
                color: tokens.colors.divider,
              ),
              SizedBox(width: tokens.spacing.md),
              Flexible(
                child: Text(
                  title!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.navLabel.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 顶栏右侧动作胶囊：主题切换单独成组，不再贴在通宽条的尽头。
class _TopActions extends StatelessWidget {
  const _TopActions({super.key});

  @override
  Widget build(BuildContext context) {
    // 没有 AppThemeScope（组件被单独挂载、或将来关掉主题切换）时整枚胶囊
    // 不出现——留一颗空玻璃泡比没有胶囊更难看。
    if (AppThemeScope.maybeOf(context) == null) return const SizedBox.shrink();
    final tokens = context.tokens;

    return GlassSurface(
      borderRadius: tokens.radii.pillRadius,
      padding: EdgeInsets.all(tokens.spacing.xs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: const <Widget>[_ThemeToggleButton()],
      ),
    );
  }
}

/// 主题切换：深 ↔ 浅。没有 [AppThemeScope]（例如组件被单独挂载）时不渲染。
class _ThemeToggleButton extends StatelessWidget {
  const _ThemeToggleButton();

  @override
  Widget build(BuildContext context) {
    final controller = AppThemeScope.maybeOf(context)!;
    final tokens = context.tokens;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return IconButton(
      key: const ValueKey('theme_mode_toggle'),
      tooltip: isDark ? '切换到浅色' : '切换到深色',
      iconSize: tokens.sizes.controlIconSize,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(
        width: tokens.sizes.tapTarget,
        height: tokens.sizes.tapTarget,
      ),
      style: IconButton.styleFrom(
        foregroundColor: tokens.colors.textSecondary,
        shape: RoundedRectangleBorder(borderRadius: tokens.radii.chipRadius),
      ),
      onPressed: () =>
          controller.toggle(MediaQuery.platformBrightnessOf(context)),
      icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
    );
  }
}

/// 浮动 dock：一排图标，玻璃底。
class _Dock extends StatelessWidget {
  const _Dock({
    super.key,
    required this.axis,
    required this.children,
    this.slideIn,
  });

  final Axis axis;
  final List<Widget> children;

  /// 入场方向；null 表示不做起飞位移。
  final Offset? slideIn;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    final surface = GlassSurface(
      borderRadius: tokens.radii.dockRadius,
      padding: EdgeInsets.all(tokens.spacing.xs),
      child: Flex(
        direction: axis,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var index = 0; index < children.length; index++) ...<Widget>[
            children[index],
            if (index != children.length - 1)
              SizedBox(
                width: axis == Axis.horizontal ? tokens.spacing.xs : 0,
                height: axis == Axis.vertical ? tokens.spacing.xs : 0,
              ),
          ],
        ],
      ),
    );

    // rail 的厚度必须等于 sizes.dockThickness：面板让位距离和状态条预留高度都按
    // 这个值算，交给子项固有尺寸（IconButton 最小 48）会让"呼吸间隙"少掉 4px。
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

class _DockButton extends StatelessWidget {
  const _DockButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Semantics(
      button: true,
      selected: selected,
      label: tooltip,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        iconSize: tokens.sizes.controlIconSize,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: tokens.sizes.tapTarget,
          height: tokens.sizes.tapTarget,
        ),
        style: IconButton.styleFrom(
          foregroundColor: selected
              ? tokens.colors.accent
              : tokens.colors.textSecondary,
          backgroundColor: selected ? tokens.colors.accentSoft : null,
          shape: RoundedRectangleBorder(borderRadius: tokens.radii.chipRadius),
        ),
        icon: Icon(icon),
      ),
    );
  }
}

class _DockDivider extends StatelessWidget {
  const _DockDivider({required this.axis});

  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return SizedBox(
      width: axis == Axis.horizontal
          ? tokens.spacing.xs
          : tokens.sizes.hairline,
      height: axis == Axis.vertical
          ? tokens.spacing.xs
          : tokens.sizes.controlDividerHeight,
      child: Center(
        child: axis == Axis.horizontal
            ? Container(
                width: tokens.sizes.hairline,
                height: tokens.sizes.controlDividerHeight,
                color: tokens.colors.divider,
              )
            : Container(
                width: tokens.spacing.md,
                height: tokens.sizes.hairline,
                color: tokens.colors.divider,
              ),
      ),
    );
  }
}

/// 紧凑档溢出面板里的一行工具入口。
class _SheetRow extends StatelessWidget {
  const _SheetRow({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final foreground = selected
        ? tokens.colors.accent
        : tokens.colors.textPrimary;

    return InkWell(
      onTap: onPressed,
      borderRadius: tokens.radii.controlRadius,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spacing.xs),
        child: Row(
          children: <Widget>[
            Icon(icon, size: tokens.sizes.controlIconSize, color: foreground),
            SizedBox(width: tokens.spacing.md),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.typography.navLabel.copyWith(color: foreground),
              ),
            ),
            if (selected)
              Icon(
                Icons.check_rounded,
                size: tokens.sizes.controlIconSize,
                color: tokens.colors.accent,
              ),
          ],
        ),
      ),
    );
  }
}

/// chrome 入场：淡入 + [AppMotionTokens.railRise] 的轻微位移。
///
/// 时长走 [AppMotionTokens.fast]、曲线走 [AppMotionTokens.standard]；系统开启
/// 「减少动效」时位移与淡入同时归零。
class _ChromeEntrance extends StatelessWidget {
  const _ChromeEntrance({required this.child, this.fromAbove = true});

  final Widget child;
  final bool fromAbove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final offset = fromAbove ? -tokens.motion.railRise : tokens.motion.railRise;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: resolveMotion(context, tokens.motion.fast),
      curve: tokens.motion.standard,
      builder: (context, value, surface) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * offset),
          child: surface,
        ),
      ),
      child: child,
    );
  }
}

/// 面板入场：淡入 + 轻微上浮；系统「减少动效」时立即到位。
class _PanelEntrance extends StatelessWidget {
  const _PanelEntrance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: resolveMotion(context, tokens.motion.base),
      curve: tokens.motion.emphasized,
      builder: (context, value, panel) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * tokens.motion.panelSlide.dy),
          child: panel,
        ),
      ),
      child: child,
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({
    super.key,
    required this.title,
    required this.onClose,
    required this.child,
  });

  final String title;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return GlassSurface(
      padding: EdgeInsets.all(tokens.spacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.sectionTitle.copyWith(
                    color: tokens.colors.textPrimary,
                  ),
                ),
              ),
              SizedBox(width: tokens.spacing.sm),
              IconButton(
                tooltip: '关闭面板',
                onPressed: onClose,
                iconSize: tokens.sizes.controlIconSize,
                constraints: BoxConstraints.tightFor(
                  width: tokens.sizes.tapTarget,
                  height: tokens.sizes.tapTarget,
                ),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  foregroundColor: tokens.colors.textSecondary,
                  shape: RoundedRectangleBorder(
                    borderRadius: tokens.radii.chipRadius,
                  ),
                ),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          SizedBox(height: tokens.spacing.sm),
          Container(
            height: tokens.sizes.hairline,
            color: tokens.colors.divider,
          ),
          SizedBox(height: tokens.spacing.md),
          // 短内容就短面板；超过 maxHeight 才滚（Expanded 会把面板撑成空洞）。
          Flexible(child: child),
        ],
      ),
    );
  }
}

class _WorkspaceDrawerContent extends StatelessWidget {
  const _WorkspaceDrawerContent({required this.section});

  final _WorkspaceSection section;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ListView(
      // shrinkWrap 让面板跟着内容走，不预留一整屏空白。
      shrinkWrap: true,
      physics: const ClampingScrollPhysics(),
      children: <Widget>[
        Text(
          section.description,
          style: tokens.typography.meta.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
        SizedBox(height: tokens.spacing.xl),
        const _PlaceholderBar(widthFactor: 1),
        SizedBox(height: tokens.spacing.md),
        const _PlaceholderBar(widthFactor: 0.72),
        SizedBox(height: tokens.spacing.xl),
        const _PlaceholderBar(widthFactor: 0.88),
        SizedBox(height: tokens.spacing.md),
        const _PlaceholderBar(widthFactor: 0.56),
      ],
    );
  }
}

class _PropertySkeleton extends StatelessWidget {
  const _PropertySkeleton();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    // 卡片按内容排列并可滚动：矮窗口里 3 张卡片摊不平会直接溢出，
    // 而 Expanded 平铺会把面板拉出一整块空洞。
    return ListView(
      shrinkWrap: true,
      physics: const ClampingScrollPhysics(),
      children: <Widget>[
        for (var index = 0; index < 3; index++) ...<Widget>[
          const SizedBox(height: 76, child: _PropertyCard()),
          if (index != 2) SizedBox(height: tokens.spacing.md),
        ],
      ],
    );
  }
}

class _PropertyCard extends StatelessWidget {
  const _PropertyCard();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return GlassSurface(
      strong: true,
      borderRadius: tokens.radii.controlRadius,
      padding: EdgeInsets.all(tokens.spacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const _PlaceholderBar(widthFactor: 0.76),
          SizedBox(height: tokens.spacing.md),
          const _PlaceholderBar(widthFactor: 0.56),
        ],
      ),
    );
  }
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({
    super.key,
    required this.service,
    required this.onToggle,
    this.compact = false,
  });

  final ViewportController service;
  final VoidCallback onToggle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ListenableBuilder(
      listenable: service,
      builder: (context, child) => GlassSurface(
        borderRadius: tokens.radii.dockRadius,
        padding: EdgeInsets.symmetric(horizontal: tokens.spacing.lg),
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
                showStatusPill: !compact,
              ),
            ),
            SizedBox(width: tokens.spacing.sm),
            IconButton(
              key: const ValueKey('toggle_status_strip'),
              tooltip: compact ? '展开状态条' : '折叠状态条',
              onPressed: onToggle,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: tokens.sizes.tapTarget,
                height: tokens.sizes.tapTarget,
              ),
              iconSize: tokens.sizes.controlIconSize,
              style: IconButton.styleFrom(
                foregroundColor: tokens.colors.textSecondary,
                shape: RoundedRectangleBorder(
                  borderRadius: tokens.radii.chipRadius,
                ),
              ),
              icon: Icon(
                compact
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaceholderBar extends StatelessWidget {
  const _PlaceholderBar({this.widthFactor = 1});

  final double widthFactor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: SizedBox(
        height: tokens.sizes.placeholderBarHeight,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.colors.skeleton,
            borderRadius: tokens.radii.pillRadius,
          ),
        ),
      ),
    );
  }
}

class _WorkspaceSection {
  const _WorkspaceSection({
    required this.keyName,
    required this.label,
    required this.title,
    required this.description,
    required this.icon,
  });

  final String keyName;
  final String label;
  final String title;
  final String description;
  final IconData icon;
}

class _RightTool {
  const _RightTool({
    required this.keyName,
    required this.label,
    required this.title,
    required this.icon,
  });

  final String keyName;
  final String label;
  final String title;
  final IconData icon;
}

const _workspaceSections = <_WorkspaceSection>[
  _WorkspaceSection(
    keyName: 'project',
    label: '项目',
    title: '项目资源',
    description: '管理当前项目、数据集和场景入口。',
    icon: Icons.folder_outlined,
  ),
  _WorkspaceSection(
    keyName: 'data',
    label: '数据',
    title: '数据图层',
    description: '查看数据源、属性和加载状态。',
    icon: Icons.dataset_outlined,
  ),
  _WorkspaceSection(
    keyName: 'scene',
    label: '场景',
    title: '场景配置',
    description: '管理显示参数、相机和空间范围。',
    icon: Icons.view_in_ar_outlined,
  ),
  _WorkspaceSection(
    keyName: 'result',
    label: '成果',
    title: '成果与导出',
    description: '整理分析结果、截图和导出记录。',
    icon: Icons.description_outlined,
  ),
];

const _rightTools = <_RightTool>[
  _RightTool(
    keyName: 'properties',
    label: '属性',
    title: '属性检查器',
    icon: Icons.tune_rounded,
  ),
  _RightTool(
    keyName: 'layers',
    label: '图层',
    title: '图层控制',
    icon: Icons.layers_outlined,
  ),
  _RightTool(
    keyName: 'display',
    label: '显示',
    title: '显示设置',
    icon: Icons.wb_sunny_outlined,
  ),
];
