import 'package:flutter/material.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../presentation/viewport_debug_config.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

/// 性能/相机诊断浮层（设计稿 §5「性能详情：独立可展开 HUD，低频更新」）。
///
/// 数据来源只有两处，且都是 native 的权威值：
/// - [ViewportController] 的实时遥测（fps / 帧耗时 / 引擎耗时 / 点数 / LOD）；
/// - [ViewportController.diagnostics] 的缓存快照（camera / viewport / lod）。
///
/// 它是 L3 瞬态浮层：允许一次实时模糊，但必须由用户主动展开，不常驻；
/// 与检查器（L2）同时打开时全应用动态层数为 2，符合帧预算不变量。
class TelemetryHud extends StatelessWidget {
  const TelemetryHud({super.key, required this.service, this.lastAxis});

  final ViewportController service;

  /// 最近一次生效的导航球轴号（只用于"当前视角"读数显示）。
  final int? lastAxis;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final colors = tokens.colors;
    final typography = tokens.typography;

    return ListenableBuilder(
      listenable: service,
      builder: (context, child) {
        final diagnostics = service.diagnostics;
        final camera = _asMap(diagnostics['camera']);
        final viewport = _asMap(diagnostics['viewport']);
        final lod = _asMap(diagnostics['lod']);

        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: tokens.sizes.hudMaxWidth),
          child: GlassSurface(
            key: const ValueKey('telemetry_hud'),
            tier: GlassTier.lens,
            borderRadius: tokens.radii.cardRadius,
            padding: EdgeInsets.all(tokens.spacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'DIAGNOSTICS',
                            style: typography.micro.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                          SizedBox(height: tokens.spacing.sm),
                          Text(
                            service.renderPath,
                            key: const ValueKey('viewport_render_path'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typography.meta.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: tokens.spacing.md),
                    StatusPill(
                      // key 必须在调用点按实例给：写在 StatusPill 内部会让
                      // 两处读数共用一个地址（实测 viewport_status 命中 2 个元素）。
                      key: const ValueKey('hud_status'),
                      label: service.status,
                      isReady: _isReady(service),
                    ),
                  ],
                ),
                SizedBox(height: tokens.spacing.lg),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            service.fps.toStringAsFixed(1),
                            key: const ValueKey('viewport_metrics'),
                            style: typography.metricHero.copyWith(
                              color: colors.accent,
                            ),
                          ),
                          SizedBox(height: tokens.spacing.xs),
                          Text(
                            'FPS',
                            style: typography.meta.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: tokens.spacing.lg),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '${formatMs(service.frameTimeMs)} ms',
                            style: typography.metric.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                          SizedBox(height: tokens.spacing.xs),
                          Text(
                            '帧耗时',
                            style: typography.meta.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: tokens.spacing.md),
                _Divider(),
                SizedBox(height: tokens.spacing.md),
                _HudRow(
                  label: '引擎耗时',
                  value: '${formatMs(service.renderTimeMs)} ms',
                  accent: colors.accentWarm,
                ),
                _HudRow(
                  label: '可见 / 源点',
                  value:
                      '${formatThousands(service.pointCount)} / '
                      '${formatThousands(service.sourcePointCount)}',
                ),
                _HudRow(
                  label: 'GPU 等待',
                  value: '${formatMs(_asDouble(viewport['gpu_wait_ms']))} ms',
                ),
                _HudRow(label: '回读', value: _bytes(viewport['readback_bytes'])),
                _HudRow(
                  label: '送 UI',
                  value: '${formatMs(_asDouble(viewport['to_ui_ms']))} ms',
                ),
                _Divider(),
                SizedBox(height: tokens.spacing.md),
                _HudRow(label: '方位角', value: _angle(camera['azimuth_deg'])),
                _HudRow(label: '仰角', value: _angle(camera['elevation_deg'])),
                _HudRow(label: '距离', value: _fixed(camera['distance'], 1)),
                _HudRow(label: '视场', value: _angle(camera['fov_y_degrees'])),
                if (lastAxis != null)
                  _HudRow(label: '当前视角', value: '轴 $lastAxis'),
                if (lod.isNotEmpty)
                  _HudRow(
                    label: 'LOD',
                    value:
                        '${_intValue(lod['level_index']) + 1}/'
                        '${_intValue(lod['level_count'])}',
                  ),
                SizedBox(height: tokens.spacing.md),
                Text(
                  service.gpuName ?? 'GPU 名未回读',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typography.meta.copyWith(color: colors.textMuted),
                ),
                if (kDebugControls &&
                    service.debugStats.isNotEmpty) ...<Widget>[
                  SizedBox(height: tokens.spacing.sm),
                  Text(
                    service.debugStats,
                    key: const ValueKey('viewport_debug_stats'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: typography.meta.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  static bool _isReady(ViewportController service) =>
      service.ready && service.error == null;

  static Map<String, Object?> _asMap(Object? value) => value is Map
      ? Map<String, Object?>.from(value)
      : const <String, Object?>{};

  static double? _asDouble(Object? value) =>
      value is num ? value.toDouble() : null;

  static int _intValue(Object? value) => value is num ? value.toInt() : 0;

  static String _fixed(Object? value, int digits) =>
      value is num ? value.toStringAsFixed(digits) : '—';

  static String _angle(Object? value) =>
      value is num ? '${value.toStringAsFixed(1)}°' : '—';

  static String _bytes(Object? value) {
    if (value is! num) return '—';
    final mb = value.toDouble() / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class _Divider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      height: tokens.sizes.hairline,
      color: tokens.colors.divider,
    );
  }
}

class _HudRow extends StatelessWidget {
  const _HudRow({required this.label, required this.value, this.accent});

  final String label;
  final String value;
  final Color? accent;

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
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.typography.meta.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ),
          SizedBox(width: tokens.spacing.sm),
          // 大字号时右侧数字先压缩再截断：浮层宽度是限死的，不许横向溢出。
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                value,
                style: tokens.typography.rowValue.copyWith(
                  color: accent ?? tokens.colors.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 底部状态条使用的横向遥测投影（稿 `.status`：值 13px + 标签 10px，竖线分组）。
///
/// 「左身份 / 右仪表」：身份（状态 + 通路 + GPU）靠左，数字成组靠右，中间留给
/// LOD；折叠档只留身份与一个数字。
class TelemetryStatusBar extends StatelessWidget {
  const TelemetryStatusBar({
    super.key,
    required this.fps,
    required this.frameTimeMs,
    this.renderTimeMs = 0,
    required this.visiblePoints,
    this.lodSummary = '',
    this.gpuName,
    this.status = '就绪',
    this.renderPath = '',
    this.compact = false,
    this.showStatusPill = true,
    this.showGpu = true,
  });

  final double fps;
  final double frameTimeMs;
  final double renderTimeMs;
  final int visiblePoints;
  final String lodSummary;

  /// null = 尚未从原生回读到设备名（D-058）。
  final String? gpuName;
  final String status;
  final String renderPath;
  final bool compact;
  final bool showStatusPill;

  /// 窄窗口里 GPU 名会被截成"NVI…"，宁可不显示也不给半截信息。
  final bool showGpu;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final colors = tokens.colors;
    final typography = tokens.typography;
    final textScale = MediaQuery.textScalerOf(context).scale(1);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 窄到一定程度或字号放大时，数字退化成一行文本（不截断、不溢出）。
        final dense =
            compact ||
            textScale > tokens.sizes.metricStackScaleThreshold ||
            constraints.maxWidth < 720;

        // 稿 `.status`：身份与数字组**从左往右连排**，右侧只留 badge。
        // 上一版把数字推到最右（重心是空的），改靠左时又因为 Flexible + Spacer
        // 抢宽度溢出 182px。这里的排布是确定性的：数字组用 Expanded 吃剩余宽度，
        // 且外面套 FittedBox —— 宁可等比缩放也绝不溢出；右侧的通路/LOD
        // 只在宽度够时出现（阈值来自实测：1100 溢出 35px、1600 才放得下）。
        final digits = dense
            ? <Widget>[
                // dense（折叠/手机）下必须**按优先级丢字段**，不能整行等比缩放：
                // 实测 360 宽把 13px 数字压成一团糊，比少显示两个字段更糟（D-045）。
                _Stat(
                  label: 'FPS',
                  value: fps.toStringAsFixed(1),
                  accent: colors.accent,
                ),
                _Bar(),
                _Stat(
                  label: '引擎',
                  value: '${formatMs(renderTimeMs)} ms',
                  accent: colors.accentWarm,
                ),
              ]
            : <Widget>[
                _Stat(
                  label: 'FPS',
                  value: fps.toStringAsFixed(1),
                  accent: colors.accent,
                ),
                _Bar(),
                _Stat(label: '帧耗时', value: '${formatMs(frameTimeMs)} ms'),
                _Bar(),
                _Stat(label: '可见点', value: formatPointCount(visiblePoints)),
                _Bar(),
                _Stat(
                  label: '引擎',
                  value: '${formatMs(renderTimeMs)} ms',
                  accent: colors.accentWarm,
                ),
              ];
        final showMeta = constraints.maxWidth >= 1200;
        final showLod = constraints.maxWidth >= 1400;
        return Row(
          children: <Widget>[
            StatusPill(
              key: const ValueKey('status_bar_pill'),
              label: status,
              isReady: !status.contains('失败') && status.contains('就绪'),
            ),
            SizedBox(width: tokens.sizes.statusGap),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(mainAxisSize: MainAxisSize.min, children: digits),
                ),
              ),
            ),
            if (showLod && lodSummary.isNotEmpty) ...<Widget>[
              SizedBox(width: tokens.sizes.statusGapCompact),
              Flexible(
                child: Text(
                  lodSummary,
                  key: const ValueKey('status_lod'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: typography.meta.copyWith(color: colors.textMuted),
                ),
              ),
            ],
            if (showMeta) ...<Widget>[
              SizedBox(width: tokens.sizes.statusGap),
              Flexible(
                child: Text(
                  showLod && lodSummary.isNotEmpty
                      ? renderPath
                      : (compact || !showGpu
                            ? renderPath
                            : '$renderPath · ${gpuName ?? 'GPU 未回读'}'),
                  key: const ValueKey('status_render_path'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: typography.meta.copyWith(color: colors.textSecondary),
                ),
              ),
            ] else ...<Widget>[
              SizedBox(width: tokens.sizes.statusGapCompact),
              Flexible(
                child: Text(
                  renderPath,
                  key: const ValueKey('status_render_path'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: typography.meta.copyWith(color: colors.textSecondary),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 稿 `.stat`：数字 + 小标签同一基线，组间一条 1×19 竖线（`.bar`）。
class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.accent});

  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Padding(
      padding: EdgeInsets.only(left: tokens.sizes.statusGapCompact),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: <Widget>[
          Text(
            value,
            key: ValueKey('stat_$label'),
            style: tokens.typography.status.copyWith(
              color: accent ?? tokens.colors.textPrimary,
            ),
          ),
          SizedBox(width: tokens.spacing.sm),
          Text(
            label,
            style: tokens.typography.meta.copyWith(
              color: tokens
                  .colors
                  .textSecondary, // 状态条小字：muted 实测 3.5-3.7:1 不达 4.5
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Padding(
      padding: EdgeInsets.only(left: tokens.sizes.statusGapCompact),
      child: Container(
        width: tokens.sizes.hairline,
        height: tokens.sizes.statusDividerHeight,
        color: tokens.colors.border,
      ),
    );
  }
}

/// 就绪/未就绪状态胶囊（稿的 `.badge` 语义：圆点 + 文本 + 极细描边）。
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.isReady});

  final String label;
  final bool isReady;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final colors = tokens.colors;
    final surface = isReady ? colors.statusReadySurface : colors.pillSurface;
    final border = isReady ? colors.statusReadyBorder : colors.pillBorder;
    final foreground = isReady
        ? colors.statusReadyText
        : (label.contains('失败') ? colors.error : colors.textPrimary);
    final dot = isReady
        ? colors.statusReady
        : (label.contains('失败') ? colors.error : colors.textMuted);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: tokens.spacing.md,
        vertical: tokens.spacing.sm,
      ),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: tokens.radii.pillRadius,
        border: Border.all(color: border, width: tokens.sizes.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: tokens.sizes.statusDot,
            height: tokens.sizes.statusDot,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          SizedBox(width: tokens.spacing.sm),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.typography.status.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }
}
