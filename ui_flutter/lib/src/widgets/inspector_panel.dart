import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

/// 检查器容器（稿 `.panel`）。
///
/// 只负责"玻璃 + 头部 + 可滚动内容"，不含任何动作名或业务判断；内容由各域
/// 面板（数据 / 显示 / 分析）提供，动作一律由它们经 `ViewportController.invoke`
/// 发出。宽屏是右侧悬浮检查器（唯一允许实时模糊的 L2 面），窄档变成底部浮层。
class InspectorPanel extends StatelessWidget {
  const InspectorPanel({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.child,
    required this.onClose,
    this.sheet = false,
    this.contentKey,
  });

  /// crossfade 的键：域 id。没给就退回标题。
  String? get keyName => contentKey ?? title;

  final String eyebrow;
  final String title;
  final String subtitle;
  final Widget child;

  /// 内容身份（域切换时用它做 crossfade 的 key；null 用标题）。
  final String? contentKey;
  final VoidCallback onClose;

  /// 紧凑档：顶部加抓取条、内距收窄（稿 `@media(max-width:899px)`）。
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return GlassSurface(
      key: const ValueKey('inspector_panel'),
      // L2：全应用唯一常驻实时模糊面（稿 blur(22px)）。
      tier: GlassTier.inspector,
      borderRadius: sheet ? tokens.radii.dockRadius : tokens.radii.panelRadius,
      padding: EdgeInsets.fromLTRB(
        tokens.sizes.panelPaddingX,
        sheet ? tokens.spacing.xs : tokens.sizes.panelPaddingY,
        tokens.sizes.panelPaddingX,
        tokens.sizes.panelPaddingY,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (sheet) const _SheetHandleRow(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      eyebrow.toUpperCase(),
                      key: const ValueKey('inspector_eyebrow'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.typography.micro.copyWith(
                        color: tokens.colors.textMuted,
                      ),
                    ),
                    SizedBox(height: tokens.spacing.sm),
                    Text(
                      title,
                      key: const ValueKey('inspector_title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (sheet
                                  ? tokens.typography.metricHero
                                  : tokens.typography.panelTitle)
                              .copyWith(color: tokens.colors.textPrimary),
                    ),
                    SizedBox(height: tokens.spacing.sm),
                    Text(
                      subtitle,
                      key: const ValueKey('inspector_subtitle'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.typography.body.copyWith(
                        color: tokens.colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('inspector_close'),
                tooltip: '关闭检查器',
                onPressed: onClose,
                iconSize: tokens.sizes.controlIconSize,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints.tightFor(
                  width: tokens.sizes.tapTarget,
                  height: tokens.sizes.tapTarget,
                ),
                style: IconButton.styleFrom(
                  // 图标只有 1px 笔画，次级色实测 2.9:1，达不到非文本 3:1
                  foregroundColor: tokens.colors.textPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: tokens.radii.controlRadius,
                  ),
                ),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          SizedBox(height: tokens.spacing.md),
          // 短内容就短面板；超过父级给的 max-height 才滚动。
          Flexible(
            child: SingleChildScrollView(
              key: const ValueKey('inspector_scroll'),
              // 域切换：容器不动，只有内容交叉淡入（稿 §4「保持容器几何，
              // 仅内容 crossfade 140-180ms」）。整个面板重建会让标题、位置
              // 与入场动画重来一次，读起来像界面在跳。
              child: AnimatedSwitcher(
                duration: resolveMotion(context, tokens.motion.crossfade),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topLeft,
                  children: <Widget>[...previous, ?current],
                ),
                transitionBuilder: (content, animation) =>
                    FadeTransition(opacity: animation, child: content),
                child: KeyedSubtree(key: ValueKey(keyName), child: child),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetHandleRow extends StatelessWidget {
  const _SheetHandleRow();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spacing.md),
      child: Center(
        child: Container(
          width: tokens.sizes.grabHandleWidth,
          height: tokens.sizes.grabHandleHeight,
          decoration: BoxDecoration(
            color: tokens.colors.border,
            borderRadius: tokens.radii.pillRadius,
          ),
        ),
      ),
    );
  }
}
