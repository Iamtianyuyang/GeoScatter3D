import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'inspector_kit.dart' show PanelCloseIcon;
import 'workbench_surface.dart';

/// 检查区的标题固定，内容独立滚动。切换分区后从首行开始。
class InspectorPanel extends StatelessWidget {
  const InspectorPanel({
    super.key,
    required this.title,
    required this.child,
    required this.onClose,
    this.sheet = false,
    this.contentKey,
  });

  final String title;
  final Widget child;
  final String? contentKey;
  final VoidCallback onClose;
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final c = tokens.colors;
    final id = contentKey ?? title;
    final titleStyle = tokens.typography.panelTitle.copyWith(
      color: c.textPrimary,
    );
    final target = tokens.sizes.tapTarget;
    return WorkbenchSurface(
      key: const ValueKey('inspector_panel'),
      tier: SurfaceTier.inspector,
      borderRadius: tokens.radii.panelRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: sheet ? target + 4 : target),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: MediaQuery.highContrastOf(context)
                        ? c.border
                        : c.divider,
                    width: tokens.sizes.hairline,
                  ),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  left: tokens.sizes.panelPaddingX,
                  right: tokens.spacing.xs,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          key: const ValueKey('inspector_title'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('inspector_close'),
                      onPressed: onClose,
                      tooltip: '关闭检查器',
                      constraints: BoxConstraints.tightFor(
                        width: target,
                        height: target,
                      ),
                      icon: const PanelCloseIcon(),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: resolveMotion(context, tokens.motion.crossfade),
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [
                  for (final old in previous) IgnorePointer(child: old),
                  ?current,
                ],
              ),
              child: KeyedSubtree(
                key: ValueKey(id),
                child: SingleChildScrollView(
                  key: const ValueKey('inspector_scroll'),
                  primary: false,
                  padding: EdgeInsets.symmetric(
                    horizontal: tokens.sizes.panelPaddingX,
                    vertical: tokens.sizes.panelPaddingY,
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
