import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../presentation/viewport_debug_config.dart';
import '../theme/app_tokens.dart';
import 'workbench_surface.dart';

/// 按需显示原生渲染和相机诊断。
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
          child: WorkbenchSurface(
            key: const ValueKey('telemetry_hud'),
            tier: SurfaceTier.lens,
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

/// 状态条只显示放得下的完整指标，详细数据保留在诊断区。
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
    final t = context.tokens;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    String ms(double time) => time > 0 ? '${formatMs(time)} ms' : '—';
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth / scale;
        if (width < 110) {
          return Align(
            alignment: Alignment.centerLeft,
            child: Text(
              status,
              style: t.typography.status.copyWith(color: t.colors.textPrimary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );
        }
        final expanded = !compact && width >= 640;
        final showDevice = showGpu && width >= 820 && !compact;
        final path = renderPath;
        final device = gpuName == null || gpuName!.trim().isEmpty
            ? 'GPU 未回读'
            : gpuName!;
        final gap = width < 480 ? t.spacing.md : t.sizes.statusGap;
        return Row(
          children: [
            if (showStatusPill && width > 155) ...[
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.min(150 * scale, box.maxWidth * 0.32),
                ),
                child: StatusPill(
                  key: const ValueKey('status_bar_pill'),
                  label: status,
                  isReady: !status.contains('失败') && status.contains('就绪'),
                ),
              ),
              SizedBox(width: gap),
            ],
            Expanded(
              child: Row(
                children: [
                  _Stat(
                    label: 'FPS',
                    value: fps > 0 ? fps.toStringAsFixed(1) : '—',
                  ),
                  if (expanded) ...[
                    _Bar(gap),
                    _Stat(label: '帧耗时', value: ms(frameTimeMs)),
                    _Bar(gap),
                    _Stat(label: '可见点', value: formatPointCount(visiblePoints)),
                  ],
                  if (width >= 310) ...[
                    _Bar(gap),
                    _Stat(label: '引擎', value: ms(renderTimeMs)),
                  ],
                  if (width >= 1280 && lodSummary.isNotEmpty && expanded) ...[
                    _Bar(gap),
                    Flexible(
                      child: Text(
                        lodSummary,
                        key: const ValueKey('status_lod'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.typography.status.copyWith(
                          color: t.colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                  if (width >= 385) ...[
                    SizedBox(width: gap),
                    Expanded(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          showDevice ? '$path     ·     $device' : path,
                          key: const ValueKey('status_render_path'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.typography.status.copyWith(
                            color: t.colors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      key: ValueKey('stat_$label'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: t.typography.status.copyWith(color: t.colors.textMuted),
        ),
        SizedBox(width: t.spacing.sm),
        Text(
          value,
          style: t.typography.status.copyWith(
            color: t.colors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.gap);
  final double gap;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: context.tokens.sizes.statusDividerHeight,
    child: VerticalDivider(
      width: gap * 1.5,
      thickness: 1,
      color: context.tokens.colors.border,
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.isReady});
  final String label;
  final bool isReady;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = t.colors;
    final failed = label.contains('失败');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: isReady
                ? c.statusReady
                : failed
                ? c.error
                : c.textMuted,
            shape: BoxShape.circle,
          ),
          child: SizedBox.square(dimension: t.sizes.statusDot),
        ),
        SizedBox(width: t.spacing.sm),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.typography.status.copyWith(
              color: failed ? c.error : c.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
