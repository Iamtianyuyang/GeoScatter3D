import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// 浮在数据上的标尺、检查器和诊断浮层都使用实色，点云亮度不会影响读数。
enum SurfaceTier { chrome, lens, inspector }

class WorkbenchSurface extends StatelessWidget {
  const WorkbenchSurface({
    super.key,
    required this.child,
    this.tier = SurfaceTier.chrome,
    this.borderRadius,
    this.padding,
  });

  final Widget child;
  final SurfaceTier tier;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final colors = tokens.colors;
    final fixed = tier == SurfaceTier.inspector;
    final lens = tier == SurfaceTier.lens;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fixed ? colors.plate : colors.field,
        borderRadius: borderRadius ?? tokens.radii.cardRadius,
        border: Border.all(
          color: fixed ? colors.divider : colors.border.withValues(alpha: 0.68),
        ),
        boxShadow: !fixed
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: lens ? 0.14 : 0.075),
                  blurRadius: lens ? 16 : 10,
                  offset: Offset(0, lens ? 4 : 2),
                ),
              ]
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
  }
}
