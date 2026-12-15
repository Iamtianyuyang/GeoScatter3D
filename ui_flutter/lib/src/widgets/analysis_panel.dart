import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_tokens.dart';
import 'workbench_notice.dart';
import 'inspector_kit.dart';

/// 拾取与区域统计检查器（稿 03 / 04 的 ANALYSIS 面板）。
///
/// 状态全部来自 [ViewportController]（业务状态住在 `GeoScatter3dService`，
/// 本组件只投影 + 发事件，遵守 R1）。三种读数必须分得开：
/// - 没点过 → 空态提示；
/// - 点了没命中 → 「未命中」并清空坐标（这是正常结果，不是错误）；
/// - 查询失败 → 显示原生原因（`pick`/`measure` 的 invalid_params / rejected）。
class AnalysisPanel extends StatelessWidget {
  const AnalysisPanel({super.key, required this.service, this.sheet = false});

  final ViewportController service;

  /// 窄档/手机档底部浮层：区域统计默认折叠。
  /// 标准 B 与标准 C 都测到四界输入落在折叠线以外（稿 03/04 只画到"矩形统计"标题，
  /// 但输入框必须真的能被滚到，不能靠用户猜到有滚动）。
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ListenableBuilder(
      listenable: service,
      builder: (context, child) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          PanelSection(
            title: '单点读数',
            trailing: StatusTag(
              label: switch ((service.pickedPoint,)) {
                (null,) => '点视口选取',
                (final PointPick p,) when p.failed => '查询失败',
                (final PointPick p,) when p.hit => '已命中',
                (_) => '未命中',
              },
              tone: service.pickedPoint?.hit == true
                  ? TagTone.accent
                  : TagTone.muted,
            ),
            children: <Widget>[
              if (service.pickedPoint == null)
                Text(
                  '点按点云读取原始坐标，拖动可旋转视角。',
                  style: tokens.typography.label.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
              SizedBox(height: tokens.spacing.sm),
              _PickReadout(pick: service.pickedPoint),
            ],
          ),
          _RegionGate(sheet: sheet, service: service),
          if (service.pickedPoint?.hit == true ||
              service.regionStats?.failed == false)
            _ExportReadings(service: service),
        ],
      ),
    );
  }
}

class _ExportReadings extends StatelessWidget {
  const _ExportReadings({required this.service});

  final ViewportController service;

  Future<void> _save(BuildContext context) async {
    final result = await service.exportAnalysis();
    if (!context.mounted || result == null) return;
    final message = result.ok
        ? '分析 CSV 已保存'
        : '保存失败，${result.message ?? '请重新选择文件'}';
    WorkbenchNotice(message, error: !result.ok).dispatch(context);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final detail = [
      if (service.pickedPoint?.hit == true) '选中点的坐标和属性值',
      if (service.regionStats?.failed == false) '最近一次统计的区域范围和结果',
    ].join('、');
    return PanelSection(
      title: '保存读数',
      divideBefore: true,
      children: [
        Text(
          detail,
          style: tokens.typography.body.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
        SizedBox(height: tokens.spacing.md),
        PanelOutlineButton(
          label: '导出分析 CSV',
          icon: Icons.download_rounded,
          onPressed: service.ready ? () => _save(context) : null,
        ),
      ],
    );
  }
}

class _PickReadout extends StatelessWidget {
  const _PickReadout({required this.pick});

  final PointPick? pick;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final value = pick;

    if (value == null) {
      return Column(
        children: <Widget>[
          const ReadoutRow(label: 'X / Y / Z', value: null),
          const ReadoutRow(label: '属性值', value: null),
        ],
      );
    }
    if (value.failed) {
      return InlineError(message: '拾取查询失败：${value.failedMessage}');
    }
    if (!value.hit) {
      return Container(
        key: const ValueKey('pick_miss'),
        width: double.infinity,
        padding: EdgeInsets.all(tokens.sizes.noticePadding),
        decoration: BoxDecoration(
          color: tokens.colors.field,
          borderRadius: tokens.radii.cardRadius,
          border: Border.all(color: tokens.colors.divider, width: 1),
        ),
        child: Text(
          '未命中，请放大点云或靠近散点再试。',
          style: tokens.typography.body.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
      );
    }

    return SelectionArea(
      child: Column(
        key: const ValueKey('pick_hit'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final (label, number) in [
            ('X', value.x),
            ('Y', value.y),
            ('Z', value.z),
            ('属性值', value.value),
          ])
            ReadoutRow(
              label: label,
              value: number == null ? null : preciseNumber(number, digits: 3),
            ),
          if (value.screenX != null && value.screenY != null)
            ReadoutRow(
              label: '屏幕位置',
              value:
                  '${value.screenX!.toStringAsFixed(0)}, '
                  '${value.screenY!.toStringAsFixed(0)} px',
            ),
        ],
      ),
    );
  }
}

class _RegionForm extends StatefulWidget {
  const _RegionForm({super.key, required this.service});

  /// 状态中枢：本表单只发事件与投影结果，自己不保存分析状态。
  final ViewportController service;

  @override
  State<_RegionForm> createState() => _RegionFormState();
}

class _RegionFormState extends State<_RegionForm> {
  final TextEditingController _minX = TextEditingController();
  final TextEditingController _maxX = TextEditingController();
  final TextEditingController _minY = TextEditingController();
  final TextEditingController _maxY = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    final previous = widget.service.regionStats?.bounds;
    if (previous != null) {
      _minX.text = previous.$1.toString();
      _maxX.text = previous.$2.toString();
      _minY.text = previous.$3.toString();
      _maxY.text = previous.$4.toString();
      return;
    }
    final bounds = widget.service.diagnostics['bounds'];
    if (bounds is Map) {
      _minX.text = '${bounds['min_x'] ?? ''}';
      _maxX.text = '${bounds['max_x'] ?? ''}';
      _minY.text = '${bounds['min_y'] ?? ''}';
      _maxY.text = '${bounds['max_y'] ?? ''}';
    }
  }

  @override
  void dispose() {
    _minX.dispose();
    _maxX.dispose();
    _minY.dispose();
    _maxY.dispose();
    super.dispose();
  }

  double? _parse(TextEditingController controller) {
    final value = double.tryParse(controller.text.trim());
    return value == null || !value.isFinite ? null : value;
  }

  Future<void> _submit(ViewportController service) async {
    final values = <double?>[
      _parse(_minX),
      _parse(_maxX),
      _parse(_minY),
      _parse(_maxY),
    ];
    if (values.any((value) => value == null)) {
      setState(() => _error = '四个边界都必须是有限数字');
      return;
    }
    final minX = values[0]!,
        maxX = values[1]!,
        minY = values[2]!,
        maxY = values[3]!;
    if (minX > maxX || minY > maxY) {
      setState(() => _error = '下界不能大于上界');
      return;
    }
    setState(() => _error = null);
    await service.measureRegion(minX: minX, maxX: maxX, minY: minY, maxY: maxY);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final service = widget.service;
    final stats = service.regionStats;
    final enabled = service.ready;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '按原始 X、Y 坐标统计范围内全部点的属性值。',
          style: tokens.typography.meta.copyWith(
            color: tokens.colors.textMuted,
          ),
        ),
        SizedBox(height: tokens.spacing.md),
        // 两列给大地坐标预留足够宽度，手机上也能核对完整的小数。
        ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _BoundField(controller: _minX, label: 'min X'),
              ),
              SizedBox(width: tokens.spacing.sm),
              Expanded(
                child: _BoundField(controller: _maxX, label: 'max X'),
              ),
            ],
          ),
          SizedBox(height: tokens.spacing.sm),
          Row(
            children: <Widget>[
              Expanded(
                child: _BoundField(controller: _minY, label: 'min Y'),
              ),
              SizedBox(width: tokens.spacing.sm),
              Expanded(
                child: _BoundField(controller: _maxY, label: 'max Y'),
              ),
            ],
          ),
        ],
        SizedBox(height: tokens.spacing.md),
        Row(
          children: <Widget>[
            Expanded(
              child: PanelOutlineButton(
                label: '统计该区域',
                icon: Icons.insights_rounded,
                onPressed: enabled ? () => _submit(service) : null,
              ),
            ),
          ],
        ),
        if (_error != null) ...<Widget>[
          SizedBox(height: tokens.spacing.md),
          InlineError(message: _error!),
        ],
        if (stats != null && stats.failed) ...<Widget>[
          SizedBox(height: tokens.spacing.md),
          InlineError(message: '区域统计失败：${stats.failedMessage}'),
        ] else if (stats != null) ...<Widget>[
          SizedBox(height: tokens.spacing.md),
          Row(
            children: <Widget>[
              Expanded(
                child: ReadoutCard(
                  label: '区域内点数',
                  value: formatThousands(stats.count),
                  hint: '点',
                ),
              ),
              SizedBox(width: tokens.spacing.md),
              Expanded(
                child: ReadoutCard(
                  label: '均值',
                  value: formatNumber(stats.mean),
                  hint: 'mean',
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.spacing.sm),
          ReadoutRow(
            label: '最小 / 最大',
            value: '${_n(stats.min)} / ${_n(stats.max)}',
          ),
          ReadoutRow(label: '标准差', value: _n(stats.stdDev)),
          if (stats.bounds != null)
            ReadoutRow(
              label: '统计范围',
              value:
                  'X ${_n(stats.bounds!.$1)}~${_n(stats.bounds!.$2)} · '
                  'Y ${_n(stats.bounds!.$3)}~${_n(stats.bounds!.$4)}',
            ),
          if (stats.histogram.isNotEmpty) ...<Widget>[
            SizedBox(height: tokens.spacing.md),
            Text(
              '直方图（${stats.histogram.length} 档）',
              style: tokens.typography.meta.copyWith(
                color: tokens.colors.textMuted,
              ),
            ),
            SizedBox(height: tokens.spacing.sm),
            PanelHistogram(bins: stats.histogram, labels: const <String>[]),
          ],
          if (stats.empty && stats.failedMessage == null)
            Text(
              '范围内没有点，请扩大坐标范围再试。',
              key: const ValueKey('region_empty'),
              style: tokens.typography.meta.copyWith(
                color: tokens.colors.textMuted,
              ),
            ),
        ],
      ],
    );
  }

  static String _n(double? value) => formatNumber(value);
}

class _BoundField extends StatelessWidget {
  const _BoundField({required this.controller, required this.label});

  final TextEditingController controller;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          switch (label) {
            'min X' => 'X 下界',
            'max X' => 'X 上界',
            'min Y' => 'Y 下界',
            _ => 'Y 上界',
          },
          style: tokens.typography.meta.copyWith(
            color: tokens.colors.textMuted,
          ),
        ),
        SizedBox(height: tokens.spacing.xs),
        TextField(
          key: ValueKey('region_$label'),
          controller: controller,
          maxLines: 1,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.allow(RegExp(r'[0-9eE+\-.]')),
          ],
          style: tokens.typography.rowValue.copyWith(
            color: tokens.colors.textPrimary,
          ),
          textAlignVertical: TextAlignVertical.center,
          decoration: panelNumberDecoration(context),
        ),
      ],
    );
  }
}

/// 区域统计的入口：宽屏直接展开，窄屏按需展开范围。
class _RegionGate extends StatefulWidget {
  const _RegionGate({required this.sheet, required this.service});

  final bool sheet;
  final ViewportController service;

  @override
  State<_RegionGate> createState() => _RegionGateState();
}

class _RegionGateState extends State<_RegionGate> {
  late bool _open = !widget.sheet;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        PanelSection(
          title: '区域统计',
          divideBefore: true,
          trailing: StatusTag(
            label: widget.service.regionStats == null ? '待统计' : '已统计',
            tone: TagTone.muted,
          ),
          children: <Widget>[
            if (widget.sheet)
              AdvancedToggle(
                key: const ValueKey('region_toggle'),
                label: _open ? '收起统计范围' : '设置统计范围',
                open: _open,
                onTap: () => setState(() => _open = !_open),
              ),
            if (!widget.sheet || _open)
              _RegionForm(
                key: ValueKey(widget.service.sceneVersion),
                service: widget.service,
              ),
            if (widget.sheet && !_open)
              Text(
                '输入 X、Y 范围可查看点数、均值和分布。',
                key: const ValueKey('region_hint'),
                style: tokens.typography.meta.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
