import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// 面板内的消息交给工作台显示，避免浮动提示拦截导航或取点。
class WorkbenchNotice extends Notification {
  WorkbenchNotice(this.text, {this.error = false});
  final String text;
  final bool error;
}

class NoticeOverlay extends StatefulWidget {
  const NoticeOverlay({super.key, required this.notices});
  final ValueNotifier<WorkbenchNotice?> notices;

  @override
  State<NoticeOverlay> createState() => _NoticeOverlayState();
}

class _NoticeOverlayState extends State<NoticeOverlay> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    widget.notices.addListener(_restart);
  }

  void _restart() {
    _timer?.cancel();
    final notice = widget.notices.value;
    if (notice != null) {
      _timer = Timer(Duration(seconds: notice.error ? 5 : 2), () {
        if (mounted) widget.notices.value = null;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.notices.removeListener(_restart);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: widget.notices,
        builder: (context, notice, _) {
          if (notice == null) return const SizedBox.shrink();
          return Center(
            heightFactor: 1,
            child: Semantics(
              liveRegion: true,
              child: Material(
                color: t.colors.field,
                elevation: 4,
                shadowColor: Colors.black.withValues(alpha: 0.28),
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: t.colors.divider),
                  borderRadius: t.radii.cardRadius,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: t.spacing.md,
                      vertical: t.spacing.sm,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          notice.error
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          color: notice.error
                              ? t.colors.error
                              : t.colors.statusReady,
                          size: 18,
                        ),
                        SizedBox(width: t.spacing.sm),
                        Flexible(
                          child: Text(
                            notice.text,
                            style: t.typography.body.copyWith(
                              color: t.colors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
