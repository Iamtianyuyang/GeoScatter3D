import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_tokens.dart';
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
            title: 'POINT INSPECTOR',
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
              NoticeBox(
                lede: '点选视口后',
                text:
                    '，调用 pick.point(x, y)；命中才展示坐标与数值。'
                    '拖拽是旋转，不会被当成点选。',
              ),
              SizedBox(height: tokens.spacing.sm),
              _PickReadout(pick: service.pickedPoint),
            ],
          ),
          _RegionGate(sheet: sheet, service: service),
        ],
      ),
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
          const ReadoutRow(label: 'Value', value: null),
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
          '未命中：容差半径内没有点。这不是错误，可以换个位置再点。',
          style: tokens.typography.body.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
      );
    }

    return Column(
      key: const ValueKey('pick_hit'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ReadoutRow(
          label: 'X / Y / Z',
          value: '${_num(value.x)} / ${_num(value.y)} / ${_num(value.z)}',
          accent: true,
        ),
        ReadoutRow(label: 'Value', value: _num(value.value)),
        if (value.screenX != null && value.screenY != null)
          ReadoutRow(
            label: '屏幕位置（引擎像素）',
            value:
                '${value.screenX!.toStringAsFixed(0)}, '
                '${value.screenY!.toStringAsFixed(0)}',
          ),
      ],
    );
  }

  static String _num(double? value) => formatNumber(value, digits: 3);
}

class _RegionForm extends StatefulWidget {
  const _RegionForm({required this.service, this.sheet = false});

  /// 窄档浮层：四界输入排成一行（见 build 内注释）。
  final bool sheet;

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

  void _submit(ViewportController service) {
    final values = <double?>[
      _parse(_minX),
      _parse(_maxX),
      _parse(_minY),
      _parse(_maxY),
    ];
    if (values.any((value) => value == null)) {
      setState(() => _error = '四个边界都必须是有限数字（世界坐标，不是屏幕像素）');
      return;
    }
    final minX = values[0]!,
        maxX = values[1]!,
        minY = values[2]!,
        maxY = values[3]!;
    if (minX >= maxX || minY >= maxY) {
      setState(() => _error = '下界必须小于上界');
      return;
    }
    setState(() => _error = null);
    // 倒置区间在前端就拦住：原生目前**不校验方向**（会静默接受并给出统计结果），
    // 见 test/engine_test.dart 的【已知原生缺陷 3】。
    service.measureRegion(minX: minX, maxX: maxX, minY: minY, maxY: maxY);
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
          '矩形统计作用于数据平面的世界 XY 范围（透视屏幕上框选的矩形不等于它，'
          '所以这里给数值输入而不是拖框）。',
          style: tokens.typography.meta.copyWith(
            color: tokens.colors.textMuted,
          ),
        ),
        SizedBox(height: tokens.spacing.md),
        // 窄档浮层只有 345 高：四界输入排成一行（两行会被顶到折叠线以下，
        // 新增的可见性判据拓到了）；宽屏仍用 2×2。
        if (widget.sheet)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: _BoundField(controller: _minX, label: 'min X'),
              ),
              SizedBox(width: tokens.spacing.xs),
              Expanded(
                child: _BoundField(controller: _maxX, label: 'max X'),
              ),
              SizedBox(width: tokens.spacing.xs),
              Expanded(
                child: _BoundField(controller: _minY, label: 'min Y'),
              ),
              SizedBox(width: tokens.spacing.xs),
              Expanded(
                child: _BoundField(controller: _maxY, label: 'max Y'),
              ),
            ],
          )
        else ...<Widget>[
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
                  hint: 'count / 原生回读',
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
              '该区域没有点：均值/极值无定义，这是空结果而不是错误。',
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
          label.toUpperCase(),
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
          decoration: InputDecoration(
            isDense: true,
            hintText: '—',
            hintStyle: tokens.typography.meta.copyWith(
              color: tokens.colors.textMuted,
            ),
            contentPadding: EdgeInsets.symmetric(
              horizontal: tokens.spacing.md,
              vertical: tokens.spacing.sm,
            ),
            filled: true,
            fillColor: tokens.colors.field,
            enabledBorder: OutlineInputBorder(
              borderRadius: tokens.radii.controlRadius,
              borderSide: BorderSide(color: tokens.colors.divider, width: 1),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: tokens.radii.controlRadius,
              borderSide: BorderSide(color: tokens.colors.accent, width: 1),
            ),
          ),
        ),
      ],
    );
  }
}

/// 区域统计的入口：宽屏直接展开，窄档用「高级」折叠。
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
          title: 'REGION STATISTICS',
          divideBefore: true,
          trailing: StatusTag(
            label: widget.service.regionStats == null ? '待统计' : '已回读',
            tone: TagTone.muted,
          ),
          children: <Widget>[
            if (widget.sheet)
              AdvancedToggle(
                key: const ValueKey('region_toggle'),
                open: _open,
                onTap: () => setState(() => _open = !_open),
              ),
            if (!widget.sheet || _open)
              _RegionForm(service: widget.service, sheet: widget.sheet),
            if (widget.sheet && !_open)
              Text(
                '展开后可输入世界 XY 四界并统计；折叠不影响视口尺寸。',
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
