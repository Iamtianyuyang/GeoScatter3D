import 'package:flutter/material.dart';

import '../presentation/viewport_controller.dart';
import '../theme/app_tokens.dart';
import 'inspector_kit.dart';

/// 三个工作域的右侧检查器（设计稿 §2.1）。
///
/// 域划分就是"引擎里真的有对应能力"的划分：
/// - 数据 / DATA：当前数据集读数、点预算、加载-卸载-导出；
/// - 显示 / APPEARANCE：点大小、形状、色表、高程夸张、背景、数值裁切；
/// - 分析 / ANALYSIS：点拾取、区域统计。
///
/// 刻意**不做**的：多图层、工程/资源库、空间裁切、属性列名称下拉——引擎没有
/// 对应动作或元数据接口，画出来只能是假功能（稿 §2.1、§6B）。
///
/// 本文件只做排版与"取什么值"，所有写操作都通过
/// [ViewportController.invoke] 走唯一动作入口，并以 native 回读为准。
class DataPanel extends StatelessWidget {
  const DataPanel({super.key, required this.service});

  final ViewportController service;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ListenableBuilder(
      listenable: service,
      builder: (context, child) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          PanelSection(
            title: 'ACTIVE DATASET',
            trailing: const StatusTag(label: '只读已可用'),
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: ReadoutCard(
                      label: '源点数',
                      value: service.ready
                          ? service.sourcePointCount.toString()
                          : null,
                      hint: '源点数 / 运行时读取',
                    ),
                  ),
                  SizedBox(width: tokens.spacing.md),
                  Expanded(
                    child: ReadoutCard(
                      label: '当前绘制点数',
                      value: service.ready
                          ? service.pointCount.toString()
                          : null,
                      hint: '当前绘制点数 / 诊断读取',
                    ),
                  ),
                ],
              ),
              SizedBox(height: tokens.spacing.md),
              const ReadoutRow(label: '名称', value: '待接线（task-5）'),
              const ReadoutRow(label: '格式', value: '.gs3d / .bundle'),
              ReadoutRow(label: 'LOD 摘要', value: service.lodSummary),
            ],
          ),
          PanelSection(
            title: 'DATA OPERATIONS',
            divideBefore: true,
            trailing: const StatusTag(label: '待接线', tone: TagTone.muted),
            children: const <Widget>[
              NoticeBox(
                lede: '不设计多图层。',
                text:
                    ' 当前引擎仅一个活动数据集；打开文件的 UI 需要平台文件选择器，'
                    '再转发路径至数据动作。',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 显示与外观（内容由 task-4 接通）。
class AppearancePanel extends StatelessWidget {
  const AppearancePanel({super.key, required this.service});

  final ViewportController service;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, child) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const <Widget>[
          PanelSection(
            title: 'POINT RENDERING',
            trailing: StatusTag(label: '待接线'),
            children: <Widget>[
              NoticeBox(
                lede: '说明',
                text:
                    '：以上参数 Native 已支持，Flutter 界面尚需通过 '
                    'executeAction 连接，色表名称采用前端固定映射。',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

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
