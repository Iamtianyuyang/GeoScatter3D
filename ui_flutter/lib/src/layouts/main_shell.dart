import 'dart:math' as math;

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
import '../widgets/viewport_readouts.dart';
import '../widgets/workbench_notice.dart';

typedef _ChromeState = ({
  bool ready,
  String label,
  String? task,
  int count,
  bool empty,
  bool hasLegend,
  bool selected,
});

/// 共享 Windows 与 Android 的工作台。固定图框让出绘图区，检查器不改变纹理大小。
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

enum WorkDomain {
  data('data', '数据', '数据与导出', Icons.layers_outlined),
  appearance('appearance', '显示', '显示设置', Icons.tune_outlined),
  analysis('analysis', '分析', '拾取与分析', Icons.query_stats_outlined);

  const WorkDomain(this.keyName, this.label, this.title, this.icon);

  final String keyName;
  final String label;
  final String title;
  final IconData icon;

  static const List<WorkDomain> ordered = <WorkDomain>[
    WorkDomain.data,
    WorkDomain.appearance,
    WorkDomain.analysis,
  ];
}

class _MainShellState extends State<MainShell> {
  final _workspaceFocus = FocusNode(debugLabel: '工作台快捷键', skipTraversal: true);
  WorkDomain? _domain;
  final _notices = ValueNotifier<WorkbenchNotice?>(null);
  bool _diagnosticsOpen = false;
  bool? _statusExpanded;
  int? _lastAxis;
  late final bool _ownsService;
  late final ViewportController _service;
  // 渲染统计逐帧变化时不重建外壳。只有数据、文件任务或选点状态影响图框布局。
  late final ValueNotifier<_ChromeState> _chrome;
  _ChromeState get _chromeState => (
    ready: _service.ready,
    label: _service.datasetLabel,
    task: _service.activeOperation,
    count: _service.sourcePointCount,
    empty: _isEmpty,
    hasLegend: ViewportLegend.available(_service),
    selected: _service.pickMarker != null && _service.pickedPoint?.hit == true,
  );
  bool get _isEmpty =>
      _service.ready && _service.diagnostics['has_dataset'] == false;
  void _syncChrome() => _chrome.value = _chromeState;

  @override
  void initState() {
    super.initState();
    _ownsService = widget.service == null;
    _service =
        widget.service ??
        (widget.createController ?? createViewportController)();
    _chrome = ValueNotifier(_chromeState);
    _service.addListener(_syncChrome);
  }

  @override
  void dispose() {
    _service.removeListener(_syncChrome);
    _chrome.dispose();
    _notices.dispose();
    _workspaceFocus.dispose();
    if (_ownsService) _service.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (!_service.ready) return;
    _workspaceFocus.requestFocus();
    final result = await _service.openDocument();
    if (!mounted || result == null) return;
    if (!result.ok) {
      _report(result, '打开点云');
      return;
    }
    setState(() {
      _domain = null;
      _diagnosticsOpen = false;
      _lastAxis = null;
    });
    // 顶部文件名和点数已更新，不用弹条遮住下一步操作。
    _notices.value = null;
  }

  void _dismiss() {
    if (_diagnosticsOpen) {
      setState(() => _diagnosticsOpen = false);
    } else if (_domain != null) {
      _toggleDomain(null);
    }
  }

  void _toggleDomain(WorkDomain? domain) {
    // 收起输入法并保留快捷键焦点，使连续 Ctrl+数字和 Esc 仍由工作台处理。
    _workspaceFocus.requestFocus();
    setState(() {
      _domain = _domain == domain ? null : domain;
      _diagnosticsOpen = false;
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
    _notices.value = WorkbenchNotice(
      '$what失败：${outcome.message ?? outcome.code ?? '未知原因'}',
      error: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final brightness = Theme.of(context).brightness;

    return PopScope(
      canPop: _domain == null && !_diagnosticsOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _dismiss();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyO, control: true): _open,
          const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
          const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
              _toggleDomain(WorkDomain.data),
          const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
              _toggleDomain(WorkDomain.appearance),
          const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
              _toggleDomain(WorkDomain.analysis),
        },
        child: Focus(
          focusNode: _workspaceFocus,
          autofocus: true,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: appOverlayStyle(tokens, brightness),
            child: Scaffold(
              backgroundColor: tokens.colors.bar,
              resizeToAvoidBottomInset: false,
              body: SafeArea(
                child: LayoutBuilder(
                  builder: (context, window) {
                    final geometry = _FrameGeometry.of(
                      context,
                      window.biggest,
                      _statusExpanded,
                    );
                    return NotificationListener<WorkbenchNotice>(
                      onNotification: (notice) {
                        _notices.value = notice;
                        return true;
                      },
                      child: Stack(
                        children: [
                          // 图框不参与投影。打开检查器只变换可见画面，原生纹理尺寸和拾取坐标保持稳定。
                          Positioned(
                            left: geometry.rail,
                            top: geometry.top,
                            right: 0,
                            bottom: geometry.bottom,
                            child: ClipRect(
                              child: _ViewportFrame(
                                geometry: geometry,
                                open: _domain != null,
                                service: _service,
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
                            ),
                          ),
                          Positioned.fill(
                            child: ListenableBuilder(
                              listenable: _chrome,
                              builder: (context, _) =>
                                  _buildChrome(context, tokens, geometry),
                            ),
                          ),
                          Positioned(
                            left: geometry.rail + tokens.spacing.md,
                            right: tokens.spacing.md,
                            top: geometry.top + tokens.spacing.sm,
                            child: NoticeOverlay(notices: _notices),
                          ),
                          Positioned.fill(
                            child: ListenableBuilder(
                              listenable: _chrome,
                              builder: (context, _) {
                                final operation = _service.activeOperation;
                                if (operation == null) {
                                  return const SizedBox.shrink();
                                }
                                return Stack(
                                  children: [
                                    ModalBarrier(
                                      dismissible: false,
                                      color: tokens.colors.viewport.withValues(
                                        alpha: 0.56,
                                      ),
                                    ),
                                    Center(
                                      child: Semantics(
                                        liveRegion: true,
                                        child: Material(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.surface,
                                          borderRadius:
                                              tokens.radii.controlRadius,
                                          child: Padding(
                                            padding: EdgeInsets.all(
                                              tokens.spacing.lg,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const SizedBox.square(
                                                  dimension: 20,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                ),
                                                SizedBox(
                                                  width: tokens.spacing.md,
                                                ),
                                                Flexible(
                                                  child: Text(operation),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _inspector(
    WorkDomain domain,
    bool sheet, {
    required bool showLimits,
  }) => InspectorPanel(
    key: const ValueKey('inspector_open'),
    contentKey: domain.keyName,
    title: domain.title,
    sheet: sheet,
    onClose: () => _toggleDomain(_domain),
    child: switch (domain) {
      WorkDomain.data => DataPanel(service: _service),
      WorkDomain.appearance => AppearancePanel(
        service: _service,
        showLimits: showLimits,
      ),
      WorkDomain.analysis => AnalysisPanel(service: _service, sheet: sheet),
    },
  );

  void _toggleDiagnostics() {
    _workspaceFocus.requestFocus();
    setState(() {
      _diagnosticsOpen = !_diagnosticsOpen;
      if (_diagnosticsOpen) _domain = null;
    });
  }

  Widget _buildChrome(BuildContext context, AppTokens t, _FrameGeometry g) {
    final domain = _domain;
    final open = domain != null;
    final reserveRight = open && !g.compact ? g.panelWidth : 0.0;
    final reserveBottom = open && g.compact ? g.sheetHeight : 0.0;
    final drawingWidth = g.size.width - g.rail - reserveRight;
    final drawingHeight = g.size.height - g.top - g.bottom - reserveBottom;
    final edge = g.compact ? t.spacing.sm : t.spacing.lg;
    final toolBottom = g.bottom + reserveBottom + edge;
    final sheetFocus = open && (g.keyboard > 0 || g.size.height < 320);
    final gizmo = Theme.of(context).platform == TargetPlatform.android
        ? t.sizes.gizmoSizePhone
        : t.sizes.gizmoSize;
    final obscured =
        open && (g.compact || drawingWidth < 600 || drawingHeight < 400);
    final reading = _chrome.value.selected && !open;
    final canShowAxis =
        !_isEmpty &&
        (!reading || drawingWidth >= gizmo + 290) &&
        !_diagnosticsOpen &&
        !sheetFocus &&
        !obscured &&
        drawingHeight >= gizmo + 108 &&
        drawingWidth > gizmo + 112;
    final legendSpace = drawingWidth - 2 * edge;
    final mobileLegend = g.compact || legendSpace < 320;
    final legendFits =
        _chrome.value.hasLegend &&
        !sheetFocus &&
        !_diagnosticsOpen &&
        !obscured &&
        legendSpace >= 145 &&
        drawingHeight >= (reading ? 256 : 190);
    final canShowLegend = legendFits && (!g.compact || !g.collapsed);
    final camera = CameraTools(
      key: const ValueKey('viewport_fab'),
      enabled: _service.ready,
      onReset: _resetCamera,
      onStandardView: _cycleStandardView,
      diagnosticsOpen: _diagnosticsOpen,
      onDiagnostics: g.compact ? _toggleDiagnostics : null,
    );
    final navigation = DomainNavigation(
      key: ValueKey(g.compact ? 'domain_nav' : 'workspace_dock'),
      items: [
        for (final item in WorkDomain.ordered)
          RailItem(keyName: item.keyName, label: item.label, icon: item.icon),
      ],
      selectedIndex: domain == null ? null : WorkDomain.ordered.indexOf(domain),
      onSelected: (index) => _toggleDomain(WorkDomain.ordered[index]),
      horizontal: g.compact,
      camera: g.compact ? null : camera,
    );

    return Stack(
      children: [
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          height: g.top,
          child: ShellTopBar(
            key: const ValueKey('top_bar'),
            onOpen: _service.ready ? _open : null,
            sourceLabel: _service.datasetLabel,
            onSource: () => _toggleDomain(WorkDomain.data),
            sourcePointCount: _service.sourcePointCount,
            compact: g.compact,
            inspectorOpen: open,
            diagnosticsOpen: _diagnosticsOpen,
            onToggleTheme: () => AppThemeScope.maybeOf(
              context,
            )?.toggle(MediaQuery.platformBrightnessOf(context)),
            onToggleDiagnostics: _toggleDiagnostics,
            onToggleInspector: () =>
                _toggleDomain(domain ?? WorkDomain.appearance),
          ),
        ),
        if (!g.compact)
          Positioned(
            left: 0,
            top: g.top,
            bottom: g.bottom,
            width: g.rail,
            child: navigation,
          ),
        if (g.compact)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: g.nav,
            child: navigation,
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: g.nav,
          height: g.status,
          child: ShellStatusStrip(
            service: _service,
            showGpu: !g.compact,
            compact: g.collapsed,
            camera: g.compact ? camera : null,
            onToggle: g.compact && !legendFits
                ? null
                : () => setState(() => _statusExpanded = g.collapsed),
          ),
        ),
        if (_isEmpty && !open && !_diagnosticsOpen)
          Positioned(
            left: g.rail,
            top: g.top,
            right: 0,
            bottom: g.bottom,
            child: _EmptyStage(onOpen: _open),
          ),
        if (canShowAxis)
          Positioned(
            right: reserveRight + edge,
            top: g.top + edge,
            child: AxisGizmo(
              key: const ValueKey('axis_gizmo'),
              size: gizmo,
              enabled: _service.ready,
              activeAxis: _lastAxis,
              onAxis: _applyAxis,
            ),
          ),
        if (canShowLegend)
          Positioned(
            left: g.rail + edge,
            bottom: toolBottom,
            width: math.min(legendSpace, mobileLegend ? 202.0 : 248.0),
            child: ViewportLegend(service: _service, compact: mobileLegend),
          ),
        if (reading &&
            !_diagnosticsOpen &&
            drawingHeight >= 180 &&
            drawingWidth >= 278)
          Positioned(
            left: g.rail + edge,
            top: g.top + edge,
            width: math.min(
              252.0,
              drawingWidth - (canShowAxis ? gizmo : 0) - edge * 3,
            ),
            child: SelectionReadout(
              service: _service,
              onOpen: () => _toggleDomain(WorkDomain.analysis),
            ),
          ),
        if (_diagnosticsOpen)
          Positioned(
            right: edge,
            top: g.top + edge,
            width: math.min(t.sizes.hudMaxWidth, drawingWidth - edge * 2),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(1, drawingHeight - edge * 2),
              ),
              child: SingleChildScrollView(
                primary: false,
                child: TelemetryHud(service: _service, lastAxis: _lastAxis),
              ),
            ),
          ),
        Positioned(
          key: const ValueKey('positioned_inspector'),
          right: 0,
          top: sheetFocus
              ? 0
              : g.compact
              ? null
              : g.top,
          bottom: sheetFocus
              ? math.min(g.keyboard, g.size.height - 64)
              : g.bottom,
          width: g.compact ? g.size.width : g.panelWidth,
          height: !sheetFocus && g.compact ? g.sheetHeight : null,
          child: AnimatedSwitcher(
            /*
             * 「减少动效」不是「关掉动效」：位移/缩放要去掉，但交叉淡入必须
             * 保留——它是理解「这里的内容换了」的唯一线索（WWDC：gentler,
             * not zero）。所以时长走 crossfade，位移走条件分支。
             */
            duration: prefersReducedMotion(context)
                ? t.motion.crossfade
                : t.motion.base,
            switchInCurve: t.motion.enter,
            switchOutCurve: t.motion.exit,
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [
                for (final item in previous) IgnorePointer(child: item),
                ?current,
              ],
            ),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: prefersReducedMotion(context)
                  ? child
                  : SlideTransition(
                      // 位移量要「看得见才叫位移」：窄面板上 3.5% 只有约
                      // 11 px，和纯淡入没有区别，面板因此显得没有来处。
                      position: Tween<Offset>(
                        begin: g.compact
                            ? const Offset(0, 0.05)
                            : const Offset(0.05, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
            ),
            child: domain == null
                ? const SizedBox.shrink(key: ValueKey('inspector_closed'))
                : _inspector(domain, g.compact, showLimits: !canShowLegend),
          ),
        ),
      ],
    );
  }
}

/// 没有数据时操作仍保持原始尺寸，避免跟着制图视口的缩放一起变小。
class _EmptyStage extends StatelessWidget {
  const _EmptyStage({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Center(
      key: const ValueKey('empty_viewport'),
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.all(t.spacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandMark(size: 40),
            SizedBox(height: t.spacing.md),
            Text(
              '打开本地点云',
              textAlign: TextAlign.center,
              style: t.typography.panelTitle.copyWith(
                color: t.colors.textPrimary,
              ),
            ),
            SizedBox(height: t.spacing.xs),
            Text(
              '支持 CSV、DAT 和 GS3D 文件',
              textAlign: TextAlign.center,
              style: t.typography.body.copyWith(color: t.colors.textSecondary),
            ),
            SizedBox(height: t.spacing.lg),
            FilledButton.icon(
              key: const ValueKey('empty_open'),
              onPressed: onOpen,
              icon: const Icon(Icons.folder_open_outlined, size: 20),
              style: FilledButton.styleFrom(
                minimumSize: Size(136, t.sizes.tapTarget),
                foregroundColor: t.colors.onAccent,
                backgroundColor: t.colors.accent,
              ),
              label: const Text('选择文件'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 同一张原生纹理在大小屏上共用，缩放与平移一起参与命中测试。
class _ViewportFrame extends StatelessWidget {
  const _ViewportFrame({
    required this.geometry,
    required this.open,
    required this.service,
    required this.child,
  });
  final _FrameGeometry geometry;
  final bool open;
  final ViewportController service;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final duration = resolveMotion(context, t.motion.base);
    return Stack(
      fit: StackFit.expand,
      children: [
        ListenableBuilder(
          listenable: service,
          builder: (context, _) {
            final render = service.diagnostics['render'];
            final rgb = render is Map ? render['background'] : null;
            final fill =
                rgb is List &&
                    rgb.length >= 3 &&
                    rgb.take(3).every((v) => v is num && v.isFinite)
                ? Color.from(
                    alpha: 1,
                    red: rgb[0].toDouble(),
                    green: rgb[1].toDouble(),
                    blue: rgb[2].toDouble(),
                  )
                : t.colors.viewport;
            return ColoredBox(color: fill);
          },
        ),
        AnimatedSlide(
          offset: open ? geometry.viewportShift : Offset.zero,
          duration: duration,
          curve: t.motion.standard,
          child: AnimatedScale(
            scale: open ? geometry.viewportScale : 1,
            duration: duration,
            curve: t.motion.standard,
            child: child,
          ),
        ),
      ],
    );
  }
}

/// 只在安全区内计算一次各条边，工具、渲染区域与检查器共用这组边界。
@immutable
class _FrameGeometry {
  const _FrameGeometry({
    required this.size,
    required this.compact,
    required this.collapsed,
    required this.top,
    required this.rail,
    required this.nav,
    required this.status,
    required this.panelWidth,
    required this.sheetHeight,
    required this.keyboard,
  });
  final Size size;
  final bool compact;
  final bool collapsed;
  final double top;
  final double rail;
  final double nav;
  final double status;
  final double panelWidth;
  final double sheetHeight;
  final double keyboard;
  double get bottom => nav + status;
  Offset get viewportShift => compact
      ? Offset(0, -sheetHeight / (2 * math.max(1, size.height - top - bottom)))
      : Offset(-panelWidth / (2 * math.max(1, size.width - rail)), 0);

  // 侧栏、底栏只在会挡住中央取景区域时等比收小画面。
  double get viewportScale {
    final width = math.max(1.0, size.width - rail);
    final height = math.max(1.0, size.height - top - bottom);
    final fit = compact
        ? (height - sheetHeight) / math.min(height, width * 0.96)
        : (width - panelWidth) / math.min(width, height * 1.22);
    return fit.clamp(0.38, 1.0);
  }

  factory _FrameGeometry.of(BuildContext context, Size size, bool? expanded) {
    final s = context.tokens.sizes;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    // 紧凑横屏保留左侧绘图区，避免底部检查器盖住整幅图。
    final horizontal = size.width >= 560 && size.height < 540;
    final compact = size.width < s.compactBreakpoint && !horizontal;
    final touch = Theme.of(context).platform == TargetPlatform.android;
    final collapsed = !(expanded ?? (size.height >= s.shortBreakpoint));
    final top = math.max(
      compact ? s.topBarHeightPhone : s.topBarHeight,
      24 * scale + 12,
    );
    final rail = compact ? 0.0 : math.max(s.dockThickness, 26 * scale + 12);
    final nav = compact ? s.mobileNavHeight : 0.0;
    final status = math.max(
      touch || compact ? s.tapTarget : 0.0,
      math.max(
        18 * scale + 8,
        collapsed ? s.statusStripCollapsedHeight : s.statusStripHeight,
      ),
    );
    final height = math.max(0.0, size.height - top - nav - status);
    final width = size.width < s.narrowBreakpoint
        ? s.panelWidthNarrow
        : s.panelWidth;
    return _FrameGeometry(
      size: size,
      compact: compact,
      collapsed: collapsed,
      top: top,
      rail: rail,
      nav: nav,
      status: status,
      panelWidth: math.min(
        width + math.max(0, scale - 1) * 84,
        size.width * 0.47,
      ),
      sheetHeight: math.min(
        math.max(
          math.min(248.0, height * 0.59),
          height * s.panelMaxHeightFactor,
        ),
        math.min(496.0, height),
      ),
      keyboard: MediaQuery.viewInsetsOf(context).bottom,
    );
  }
}
