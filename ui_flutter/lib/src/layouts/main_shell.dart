import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../presentation/viewport_controller.dart';
import '../presentation/viewport_controller_factory.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import '../widgets/appearance_panel.dart';
import '../widgets/analysis_panel.dart';
import '../widgets/data_panel.dart';
import '../widgets/axis_gizmo.dart';
import '../widgets/inspector_panel.dart';
import '../widgets/shell_chrome.dart';
import '../widgets/telemetry_hud.dart';
import '../widgets/viewport_canvas.dart';

/// 悬浮仪器岛主壳：视口是唯一的底层画布，其余全部浮在它之上。
///
/// 结构与数值来自 `examples/GeoScatter3D_LiquidGlass`（设计稿 §2.2 + 原型 CSS）：
/// - 宽屏（≥1100）：通栏顶栏胶囊 + 左侧三域 rail + 左上当前数据集概览卡 +
///   右上六向导航球 + 右侧悬浮检查器 + 右下视口浮层 + 底部状态条；
/// - 中档（900-1100）：收起概览卡，检查器 324 宽；
/// - 窄档（<900）：rail 变成底部三域胶囊，检查器变成底部浮层（覆盖而非挤压），
///   导航球与视口浮层贴右上/右侧安全区；
/// - 手机（<620）：顶栏再缩一号、隐藏面包屑，状态条默认折叠。
///
/// 不变量（有测试守着）：检查器的开合**不改变视口尺寸**——所有 chrome 都是
/// `Stack` 里的浮层，`ViewportCanvas` 始终 `Positioned.fill`。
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

/// 三个工作域。顺序即 rail 自上而下的顺序，也是窄档胶囊的顺序。
enum WorkDomain {
  data(
    'data',
    '数据',
    'DATASET',
    '当前数据',
    '查看单数据集、LOD 与绘制预算',
    Icons.dataset_outlined,
  ),
  appearance(
    'appearance',
    '显示',
    'APPEARANCE',
    '显示与外观',
    '控制点的颜色和渲染属性',
    Icons.tune_rounded,
  ),
  analysis(
    'analysis',
    '分析',
    'ANALYSIS',
    '拾取与区域统计',
    '精确探索空间数据，不遮挡视口',
    Icons.insights_rounded,
  );

  const WorkDomain(
    this.keyName,
    this.label,
    this.eyebrow,
    this.title,
    this.subtitle,
    this.icon,
  );

  final String keyName;
  final String label;
  final String eyebrow;
  final String title;
  final String subtitle;
  final IconData icon;

  static const List<WorkDomain> ordered = <WorkDomain>[
    WorkDomain.data,
    WorkDomain.appearance,
    WorkDomain.analysis,
  ];
}

class _MainShellState extends State<MainShell> {
  WorkDomain? _domain;
  bool _diagnosticsOpen = false;
  bool? _statusExpanded;
  int? _lastAxis;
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

  void _toggleDomain(WorkDomain? domain) {
    setState(() {
      _domain = _domain == domain ? null : domain;
    });
  }

  /// 导航球：一次点击 = 一个原生轴号，成功回读后才更新中心字母。
  void _applyAxis(int axis) {
    final outcome = _service.invoke('camera.gizmo_axis', {'axis': axis});
    if (!outcome.ok) {
      _report(outcome, '切换视角');
      return;
    }
    setState(() => _lastAxis = axis);
  }

  /// 「标准视角」按钮：沿导航球的六个预置方向循环（同一个动作，没有第二套语义）。
  void _cycleStandardView() {
    final next = ((_lastAxis ?? -1) + 1) % AxisGizmo.poles.length;
    _applyAxis(next);
  }

  void _resetCamera() {
    final outcome = _service.invoke('camera.reset');
    if (!outcome.ok) {
      _report(outcome, '复位相机');
      return;
    }
    // D-105：复位后必须取消"当前轴"标记。中心字母看不出来
    // （letterFor(4) 与 letterFor(null) 都是 'Z'，所以这条修复零像素），
    // 但语义层如果继续声称停在某一根轴，就是在向用户和自动化谎报状态。
    setState(() => _lastAxis = null);
  }

  void _report(ActionOutcome outcome, String what) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$what失败：${outcome.message ?? outcome.code ?? '未知原因'}'),
      ),
    );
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
            final geometry = _ChromeGeometry.of(
              tokens,
              window.maxWidth,
              window.maxHeight,
            ).withUserOverride(_statusExpanded);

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
                        ),
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: geometry.inset,
                      right: geometry.inset,
                      top: geometry.topInset,
                      bottom: geometry.bottomInset,
                    ),
                    child: _buildChrome(context, tokens, geometry),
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
    AppTokens tokens,
    _ChromeGeometry geometry,
  ) {
    final inspectorOpen = _domain != null;
    final domain = _domain ?? WorkDomain.appearance;
    // 稿：导航球 right 397 = 24 + 340 + 33；浮层 right 391 = 24 + 340 + 27。
    // 侧向留白只加一次 gap（上一版加了两次，两者一起偏左 33px）。
    final panelReserve = inspectorOpen && !geometry.compact
        ? geometry.panelWidth
        : 0.0;
    // 稿的 sheet bottom 两档都是 128，但状态条/胶囊高度不同，于是胶囊上方
    // 的余量不同：窄档 16（@899），手机档 24（@620 用 floatingGap）。
    final navToSheet = geometry.phone
        ? tokens.sizes.floatingGap
        : tokens.spacing.lg;
    final sheetBottom =
        geometry.statusStripHeight +
        tokens.sizes.mobileNavGap +
        tokens.sizes.mobileNavHeight +
        navToSheet;

    return LayoutBuilder(
      builder: (context, constraints) {
        // 窄档检查器是底部浮层：浮层必须停在它**上面**，不许叠上去
        // （稿的原型里 fab 与 sheet 顶部有 ~8px 重叠，那是 CSS z-index 冲突）。
        final fabBottom = geometry.compact
            ? inspectorOpen
                  ? sheetBottom + geometry.sheetHeight + tokens.spacing.sm
                  : geometry.statusStripHeight +
                        tokens.sizes.mobileNavGap +
                        tokens.sizes.mobileNavHeight +
                        tokens.spacing.md
            : geometry.statusStripHeight + tokens.sizes.fabBottomGap;

        return Stack(
          children: <Widget>[
            // ---- 顶栏：通栏一条胶囊（品牌 + 面包屑 + 三枚图标）----
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: geometry.topBarHeight,
              child: _ChromeEntrance(
                child: ShellTopBar(
                  key: const ValueKey('top_bar'),
                  domainLabel: inspectorOpen ? domain.title : null,
                  sourceLabel: _service.datasetLabel,
                  showBreadcrumb: !geometry.compact,
                  compactBrand: geometry.phone,
                  brandSize: geometry.brandSize,
                  inspectorOpen: inspectorOpen,
                  diagnosticsOpen: _diagnosticsOpen,
                  onToggleTheme: () => AppThemeScope.maybeOf(
                    context,
                  )?.toggle(MediaQuery.platformBrightnessOf(context)),
                  onToggleDiagnostics: () =>
                      setState(() => _diagnosticsOpen = !_diagnosticsOpen),
                  onToggleInspector: () =>
                      _toggleDomain(_domain ?? WorkDomain.appearance),
                ),
              ),
            ),

            // ---- 三域 rail（宽档）----
            if (!geometry.compact)
              Positioned(
                left: 0,
                top: geometry.topBarHeight + tokens.sizes.railTopGap,
                child: _ChromeEntrance(
                  child: RailDock(
                    key: const ValueKey('workspace_dock'),
                    items: <RailItem>[
                      for (final item in WorkDomain.ordered)
                        RailItem(
                          keyName: item.keyName,
                          label: item.label,
                          icon: item.icon,
                        ),
                    ],
                    selectedIndex: inspectorOpen
                        ? WorkDomain.ordered.indexOf(domain)
                        : null,
                    onSelected: (index) =>
                        _toggleDomain(WorkDomain.ordered[index]),
                  ),
                ),
              ),

            // ---- 当前数据集概览卡（宽档且够宽时才出现，稿 1100 断点）----
            if (geometry.showContextCard)
              Positioned(
                left: tokens.sizes.dockThickness + tokens.sizes.cardGap,
                top: geometry.topBarHeight + tokens.sizes.cardTopGap,
                child: DatasetContextCard(
                  service: _service,
                  sourceLabel: _service.datasetLabel,
                ),
              ),

            // ---- 性能诊断（按需展开的浮层，不常驻）----
            if (_diagnosticsOpen)
              Positioned(
                left: geometry.compact
                    ? 0
                    : tokens.sizes.dockThickness + tokens.sizes.cardGap,
                // 窄档检查器在下方，诊断改挂顶部；宽档挂状态条之上。
                top: geometry.compact && inspectorOpen
                    ? geometry.topBarHeight + tokens.sizes.floatingGap
                    : null,
                bottom: geometry.compact && inspectorOpen
                    ? null
                    : fabBottom +
                          tokens.sizes.controlButtonSize +
                          tokens.sizes.floatingGap * 2,
                child: TelemetryHud(service: _service, lastAxis: _lastAxis),
              ),

            // ---- 检查器：宽档右侧悬浮（L2 真模糊），窄档底部浮层 ----
            Positioned(
              left: geometry.compact ? 0 : null,
              right: geometry.compact ? 0 : 0,
              top: geometry.compact
                  ? null
                  : geometry.topBarHeight + tokens.sizes.floatingGap,
              bottom: geometry.compact
                  ? sheetBottom
                  : geometry.statusStripHeight + tokens.sizes.panelBottomGap,
              width: geometry.compact ? null : geometry.panelWidth,
              height: geometry.compact ? geometry.sheetHeight : null,
              // 抽屉开合：220-280ms，允许中途反向。离场与入场共存而不是
              // 直接从树上掉下去，快速连点不会闪一下或卡在半开。
              child: AnimatedSwitcher(
                duration: resolveMotion(context, tokens.motion.base),
                switchInCurve: tokens.motion.damped,
                switchOutCurve: tokens.motion.standard,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: <Widget>[...previous, ?current],
                ),
                transitionBuilder: (content, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset(0, tokens.motion.panelSlide.dy / 400),
                      end: Offset.zero,
                    ).animate(animation),
                    child: content,
                  ),
                ),
                child: inspectorOpen
                    ? InspectorPanel(
                        key: const ValueKey('inspector_open'),
                        contentKey: domain.keyName,
                        eyebrow: domain.eyebrow,
                        title: domain.title,
                        subtitle: domain.subtitle,
                        sheet: geometry.compact,
                        onClose: () => _toggleDomain(_domain),
                        child: switch (domain) {
                          WorkDomain.data => DataPanel(service: _service),
                          WorkDomain.appearance => AppearancePanel(
                            service: _service,
                          ),
                          WorkDomain.analysis => AnalysisPanel(
                            service: _service,
                            sheet: geometry.compact,
                          ),
                        },
                      )
                    : const SizedBox.shrink(key: ValueKey('inspector_closed')),
              ),
            ),

            // ---- 六向导航球（右上，让开检查器）----
            Positioned(
              // 稿 @899 导航球 right:25、@620 right:18，比通用内缩多让几 px
              right: geometry.compact
                  ? geometry.gizmoInsetExtra
                  : panelReserve + tokens.sizes.sideGapWide,
              top:
                  geometry.topBarHeight +
                  (geometry.compact
                      ? geometry.gizmoTopGap
                      : tokens.sizes.gizmoTopGap),
              child: ListenableBuilder(
                listenable: _service,
                builder: (context, child) => AxisGizmo(
                  key: const ValueKey('axis_gizmo'),
                  size: geometry.gizmoSize,
                  enabled: _service.ready,
                  activeAxis: _lastAxis,
                  onAxis: _applyAxis,
                ),
              ),
            ),

            // ---- 视口浮层：复位 / 标准视角 / 诊断 ----
            Positioned(
              // 稿 @899 浮层 right:24、@620 right:18
              right: geometry.compact
                  ? geometry.fabInsetExtra
                  : panelReserve + tokens.sizes.sideGapNarrow,
              bottom: fabBottom,
              child: ListenableBuilder(
                listenable: _service,
                builder: (context, child) => ViewportFab(
                  enabled: _service.ready,
                  iconSize: geometry.compact
                      ? tokens.sizes.iconButtonPhone
                      : null,
                  diagnosticsOpen: _diagnosticsOpen,
                  onReset: _resetCamera,
                  onStandardView: _cycleStandardView,
                  onDiagnostics: () =>
                      setState(() => _diagnosticsOpen = !_diagnosticsOpen),
                ),
              ),
            ),

            // ---- 窄档三域胶囊 ----
            if (geometry.compact)
              Positioned(
                left: 0,
                right: 0,
                bottom: geometry.statusStripHeight + tokens.sizes.mobileNavGap,
                child: Center(
                  child: DomainNavPill(
                    items: <RailItem>[
                      for (final item in WorkDomain.ordered)
                        RailItem(
                          keyName: item.keyName,
                          label: item.label,
                          icon: item.icon,
                        ),
                    ],
                    selectedIndex: inspectorOpen
                        ? WorkDomain.ordered.indexOf(domain)
                        : null,
                    onSelected: (index) =>
                        _toggleDomain(WorkDomain.ordered[index]),
                  ),
                ),
              ),

            // ---- 状态条 ----
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: geometry.statusStripHeight,
              child: ShellStatusStrip(
                service: _service,
                showGpu: !geometry.compact,
                compact: geometry.statusStripCollapsed,
                onToggle: () => setState(
                  () => _statusExpanded =
                      !(_statusExpanded ??
                          !geometry.statusStripDefaultCollapsed),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 三档 chrome 的实测几何（全部来自令牌，不在 widget 里写数字）。
@immutable
class _ChromeGeometry {
  const _ChromeGeometry({
    required this.compact,
    required this.phone,
    required this.inset,
    required this.topInset,
    required this.bottomInset,
    required this.topBarHeight,
    required this.brandSize,
    required this.panelWidth,
    required this.sheetHeight,
    required this.gizmoSize,
    required this.statusStripHeight,
    required this.statusStripCollapsed,
    required this.statusStripDefaultCollapsed,
    required this.showContextCard,
    required this.gizmoInsetExtra,
    required this.fabInsetExtra,
    required this.gizmoTopGap,
    required this.baseStatusHeight,
    required this.collapsedStatusHeight,
  });

  factory _ChromeGeometry.of(AppTokens tokens, double width, double height) {
    final sizes = tokens.sizes;
    final compact = width < sizes.compactBreakpoint;
    final phone = width < sizes.phoneBreakpoint;
    final short = height < sizes.shortBreakpoint;

    return _ChromeGeometry(
      compact: compact,
      phone: phone,
      inset: compact ? sizes.edgeInsetCompact : sizes.edgeInset,
      bottomInset: phone
          ? sizes.bottomInsetPhone
          : compact
          ? sizes.bottomInsetCompact
          : sizes.bottomInset,
      topInset: compact ? sizes.topInsetCompact : sizes.topInset,
      topBarHeight: phone
          ? sizes.topBarHeightPhone
          : compact
          ? sizes.topBarHeightCompact
          : sizes.topBarHeight,
      brandSize: phone ? sizes.brandMarkSizePhone : sizes.brandMarkSize,
      panelWidth: width < sizes.narrowBreakpoint
          ? sizes.panelWidthNarrow
          : sizes.panelWidth,
      sheetHeight: phone ? sizes.panelHeightPhone : sizes.panelHeightCompact,
      gizmoSize: phone
          ? sizes.gizmoSizePhone
          : compact
          ? sizes.gizmoSizeCompact
          : sizes.gizmoSize,
      baseStatusHeight: phone
          ? sizes.statusStripHeightPhone
          : compact
          ? sizes.statusStripHeightCompact
          : sizes.statusStripHeight,
      collapsedStatusHeight: sizes.statusStripCollapsedHeight,
      statusStripHeight: short
          ? sizes.statusStripCollapsedHeight
          : phone
          ? sizes.statusStripHeightPhone
          : compact
          ? sizes.statusStripHeightCompact
          : sizes.statusStripHeight,
      statusStripCollapsed: short,
      statusStripDefaultCollapsed: short,
      showContextCard: !compact && width >= sizes.narrowBreakpoint,
      gizmoInsetExtra: phone
          ? sizes.gizmoInsetExtraPhone
          : sizes.gizmoInsetExtraCompact,
      fabInsetExtra: phone
          ? sizes.fabInsetExtraPhone
          : sizes.fabInsetExtraCompact,
      gizmoTopGap: phone ? sizes.gizmoTopGapPhone : sizes.floatingGap,
    );
  }

  final bool compact;
  final bool phone;
  final double inset;
  final double topInset;
  final double bottomInset;
  final double topBarHeight;
  final double brandSize;
  final double panelWidth;
  final double sheetHeight;
  final double gizmoSize;
  final double statusStripHeight;

  /// 用户点过折叠按钮时以用户意愿为准（默认值来自高度断点）。
  _ChromeGeometry withUserOverride(bool? expanded) {
    if (expanded == null) return this;
    return _ChromeGeometry(
      compact: compact,
      phone: phone,
      inset: inset,
      topInset: topInset,
      bottomInset: bottomInset,
      topBarHeight: topBarHeight,
      brandSize: brandSize,
      panelWidth: panelWidth,
      sheetHeight: sheetHeight,
      gizmoSize: gizmoSize,
      statusStripHeight: expanded ? baseStatusHeight : collapsedStatusHeight,
      statusStripCollapsed: !expanded,
      statusStripDefaultCollapsed: statusStripDefaultCollapsed,
      showContextCard: showContextCard,
      gizmoInsetExtra: gizmoInsetExtra,
      fabInsetExtra: fabInsetExtra,
      gizmoTopGap: gizmoTopGap,
      baseStatusHeight: baseStatusHeight,
      collapsedStatusHeight: collapsedStatusHeight,
    );
  }

  final double baseStatusHeight;
  final double collapsedStatusHeight;
  final bool statusStripCollapsed;
  final bool statusStripDefaultCollapsed;
  final bool showContextCard;

  /// 窄档导航球/浮层相对通用内缩的额外让位（稿 @899 / @620 各自不同）。
  final double gizmoInsetExtra;
  final double fabInsetExtra;
  final double gizmoTopGap;
}

/// 顶栏 / rail / 状态条的入场：淡入 + 轻微位移，减少动效时立即到位。
class _ChromeEntrance extends StatelessWidget {
  const _ChromeEntrance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final offset = -tokens.motion.railRise;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: resolveMotion(context, tokens.motion.fast),
      curve: tokens.motion.standard,
      builder: (context, value, surface) => Opacity(
        opacity: value.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1 - value) * offset),
          child: surface,
        ),
      ),
      child: child,
    );
  }
}
