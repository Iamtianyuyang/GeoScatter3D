import 'package:flutter/material.dart';

import '../presentation/viewport_controller.dart';
import 'inspector_kit.dart';

/// 拾取与区域统计（内容由 task-6 接通）。
class AnalysisPanel extends StatelessWidget {
  const AnalysisPanel({super.key, required this.service});

  final ViewportController service;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, child) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const <Widget>[
          PanelSection(
            title: 'POINT INSPECTOR',
            trailing: StatusTag(label: '待接线'),
            children: <Widget>[
              NoticeBox(
                lede: '点选视口后',
                text: '，调用 pick.point(x, y)，命中才展示坐标与数值。',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
