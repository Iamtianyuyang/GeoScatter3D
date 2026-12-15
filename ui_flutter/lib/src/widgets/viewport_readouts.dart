import 'package:flutter/material.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_colormaps.dart';
import '../theme/app_tokens.dart';
import 'workbench_surface.dart';

/// 色带跟随当前着色字段。筛选仅丢弃区间外的点，不改变全局色阶。
class ViewportLegend extends StatelessWidget {
  const ViewportLegend({
    super.key,
    required this.service,
    required this.compact,
  });

  final ViewportController service;
  final bool compact;

  // 底栏的开关和色标共用同一份有效性判断，空场景和失效色阶不可切换。
  static bool available(ViewportController service) => _scale(service) != null;

  static (num, num, int, String)? _scale(ViewportController service) {
    final snapshot = service.diagnostics;
    final render = snapshot['render'];
    if (snapshot['has_dataset'] != true || render is! Map) return null;
    final lo = render['color_min'];
    final hi = render['color_max'];
    final index = render['colormap_index'];
    if (lo is! num ||
        hi is! num ||
        !lo.isFinite ||
        !hi.isFinite ||
        hi < lo ||
        index is! int) {
      return null;
    }
    final field = render['color_source'] == 1 ? '属性值' : '高程 Z';
    final label = render['value_clip_enabled'] == true ? '$field · 已筛选' : field;
    return (lo, hi, index, label);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final scaleInfo = _scale(service);
          if (scaleInfo == null) return const SizedBox.shrink();
          final (lo, hi, index, label) = scaleInfo;
          final map = AppColormaps.byIndex(index);
          final style = tokens.typography.meta.copyWith(
            color: tokens.colors.textPrimary,
            fontWeight: FontWeight.w400,
          );
          final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
          final (first, last) = formatMapLimits(lo, hi);
          final middle = formatMapTick(lo / 2 + hi / 2);
          final showMiddle =
              !compact &&
              scale <= 1.4 &&
              middle != first &&
              middle != last &&
              [first, middle, last].every((v) => v.length * scale <= 9);
          final ticks = [first, if (showMiddle) middle, if (lo != hi) last];
          return Semantics(
            excludeSemantics: true,
            label: '$label，${map.name}，从 $lo 到 $hi',
            child: WorkbenchSurface(
              key: const ValueKey('viewport_legend'),
              borderRadius: tokens.radii.controlRadius,
              padding: EdgeInsets.symmetric(
                horizontal: tokens.spacing.md,
                vertical: tokens.spacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerLeft,
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            style: style.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      if (!compact && scale <= 1.4)
                        Text(
                          map.name,
                          style: style.copyWith(color: tokens.colors.textMuted),
                        ),
                    ],
                  ),
                  SizedBox(height: tokens.spacing.sm),
                  Container(
                    height: compact ? 6 : 8,
                    decoration: BoxDecoration(
                      color: lo == hi ? map.colors.first : null,
                      gradient: lo == hi ? null : map.ramp,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  if (showMiddle)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < 5; i++)
                          Container(
                            width: 1,
                            height: i.isEven ? 5 : 3,
                            color: i.isEven
                                ? tokens.colors.textMuted
                                : tokens.colors.border,
                          ),
                      ],
                    )
                  else
                    SizedBox(height: tokens.spacing.xs),
                  Row(
                    children: [
                      for (var i = 0; i < ticks.length; i++)
                        Expanded(
                          child: FittedBox(
                            alignment: i == 0
                                ? Alignment.centerLeft
                                : i == ticks.length - 1
                                ? Alignment.centerRight
                                : Alignment.center,
                            fit: BoxFit.scaleDown,
                            child: Text(ticks[i], maxLines: 1, style: style),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 选中后就地显示读数，无需先打开工具面板。完整精度在分析面板中查看。
class SelectionReadout extends StatelessWidget {
  const SelectionReadout({
    super.key,
    required this.service,
    required this.onOpen,
  });

  final ViewportController service;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final point = service.pickedPoint;
        if (point == null || service.pickMarker == null || !point.hit) {
          return const SizedBox.shrink();
        }
        final z = point.z;
        final value = point.value;
        if (z == null || value == null) return const SizedBox.shrink();
        return WorkbenchSurface(
          key: const ValueKey('selection_readout'),
          borderRadius: tokens.radii.controlRadius,
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  key: const ValueKey('pick_details'),
                  onTap: onOpen,
                  child: Semantics(
                    liveRegion: true,
                    excludeSemantics: true,
                    label: '高程 $z，属性值 $value，查看完整坐标',
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        tokens.spacing.md,
                        tokens.spacing.sm,
                        0,
                        tokens.spacing.sm,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final (text, style) in [
                            (
                              '高程  ${formatMapTick(z)}',
                              tokens.typography.value.copyWith(
                                color: tokens.colors.textPrimary,
                              ),
                            ),
                            (
                              '属性值  ${formatMapTick(value)}',
                              tokens.typography.body.copyWith(
                                color: tokens.colors.textSecondary,
                              ),
                            ),
                          ])
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(text, maxLines: 1, style: style),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('pick_clear'),
                tooltip: '清除选点',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: service.clearPick,
              ),
            ],
          ),
        );
      },
    );
  }
}
