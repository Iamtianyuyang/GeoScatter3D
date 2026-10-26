import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, TextInputFormatter;

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_tokens.dart';
import 'inspector_kit.dart';

/// 当前数据检查器（稿 02 的 DATASET 面板）。
///
/// 读数一律来自 `diagnostics.get`（只读观测动作，也走同一个动作入口），
/// 拿不到就显示 `—`；写操作只有 `dataset.load` / `dataset.unload` /
/// `dataset.export` / `dataset.set_point_budget` 四个，全部以回读收尾。
///
/// 刻意不做：多图层、工程/资源库（引擎只有一个活动数据集，画出来就是假功能）。
class DataPanel extends StatefulWidget {
  const DataPanel({super.key, required this.service});

  final ViewportController service;

  @override
  State<DataPanel> createState() => _DataPanelState();
}

class _DataPanelState extends State<DataPanel> {
  /// `diagnostics.get` 最近一次回读的 state。
  Map<String, Object?> _state = const <String, Object?>{};
  bool _busy = false;
  String? _error;
  String? _notice;
  final TextEditingController _path = TextEditingController();
  final TextEditingController _budget = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _path.dispose();
    _budget.dispose();
    super.dispose();
  }

  /// 取某个子快照：**动作回读优先，缺失的字段回落到服务的 1Hz 缓存快照**。
  /// 两者都是同一份 native 状态，只是新鲜度不同；键完全缺失时保持 null，
  /// 让界面显示"未回读"而不是把"没读到"说成"没有数据"。
  Map<String, Object?> _section(String key) {
    final cached = widget.service.diagnostics[key];
    final merged = <String, Object?>{
      if (cached is Map) ...Map<String, Object?>.from(cached),
    };
    final fresh = _state[key];
    if (fresh is Map) merged.addAll(Map<String, Object?>.from(fresh));
    return merged;
  }

  /// 三态：true / false / null（没读到）。
  bool? _hasDataset() {
    final fresh = _state['has_dataset'];
    if (fresh is bool) return fresh;
    final cached = widget.service.diagnostics['has_dataset'];
    return cached is bool ? cached : null;
  }

  int? _int(Map<String, Object?> map, String key) {
    final value = map[key];
    return value is num ? value.toInt() : null;
  }

  /// 只读观测也走唯一动作入口：读引擎的权威快照，不读 UI 里的猜测。
  void _refresh() {
    final outcome = widget.service.invoke('diagnostics.get');
    if (!outcome.ok) return;
    setState(() {
      _state = outcome.state;
      final budget = _int(_section('lod'), 'budget');
      if (budget != null && _budget.text.isEmpty) {
        _budget.text = '$budget';
      }
    });
  }

  void _run(
    String action,
    Map<String, Object?> params, {
    required String what,
    String? Function(Map<String, Object?> state)? successNote,
  }) {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final outcome = widget.service.invoke(action, params);
    if (outcome.ok) {
      // 提交完必须读回诊断：显示状态以引擎为准。
      final readback = widget.service.invoke('diagnostics.get');
      setState(() {
        _busy = false;
        _state = readback.ok ? readback.state : _state;
        _notice = successNote?.call(outcome.state);
      });
      if (_notice == null && outcome.state.isEmpty) {
        setState(() => _notice = '$what已提交，原生未回读状态');
      }
    } else {
      setState(() {
        _busy = false;
        _error = '$what失败：${outcome.message ?? outcome.code ?? '未知原因'}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final lod = _section('lod');
    final hasDataset = _hasDataset();
    final sourcePoints = _int(lod, 'source_points');
    final drawnPoints = _int(lod, 'drawn_points');
    final levelIndex = _int(lod, 'level_index');
    final levelCount = _int(lod, 'level_count');
    final budget = _int(lod, 'budget');
    final enabled = widget.service.ready && !_busy;

    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, child) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          PanelSection(
            title: 'ACTIVE DATASET',
            trailing: StatusTag(
              label: switch ((_busy, hasDataset)) {
                (true, _) => '处理中',
                (false, true) => '已装载',
                (false, false) => '未装载',
                (false, null) => '未回读',
              },
              tone: hasDataset == true ? TagTone.accent : TagTone.muted,
            ),
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: ReadoutCard(
                      label: '源点数',
                      value: sourcePoints == null
                          ? null
                          : formatThousands(sourcePoints),
                      // 卡宽只有 ~150px：拼成「源点数 / 运行时读取」会被 ellipsize
                      // （标准 A 逐张复核抓到，label 本身已经在说是什么）。
                      hint: '运行时读取',
                    ),
                    // 两个卡片之间留 gap
                  ),
                  SizedBox(width: tokens.spacing.md),
                  Expanded(
                    child: ReadoutCard(
                      label: '当前绘制点数',
                      value: drawnPoints == null
                          ? null
                          : formatThousands(drawnPoints),
                      hint: '诊断读取',
                    ),
                  ),
                ],
              ),
              SizedBox(height: tokens.spacing.sm),
              ReadoutRow(label: '名称', value: widget.service.datasetLabel),
              const ReadoutRow(label: '格式', value: '.gs3d / .bundle'),
              ReadoutRow(
                label: 'LOD 摘要',
                value: levelIndex == null || levelCount == null
                    ? null
                    : drawnPoints == null
                    // 引擎没给 drawn_points 就只报层级，不许写「0 点」
                    ? 'LOD ${levelIndex + 1}/$levelCount'
                    : 'LOD ${levelIndex + 1}/$levelCount · '
                          '${formatPointCount(drawnPoints)}',
              ),
            ],
          ),
          PanelSection(
            title: 'DATA OPERATIONS',
            divideBefore: true,
            trailing: const StatusTag(label: '路径参数'),
            children: <Widget>[
              _PathField(
                controller: _path,
                enabled: enabled,
                hint: r'C:\data\tunnel_seg03.gs3d',
              ),
              SizedBox(height: tokens.spacing.md),
              Wrap(
                spacing: tokens.spacing.sm,
                runSpacing: tokens.spacing.sm,
                children: <Widget>[
                  PanelOutlineButton(
                    label: '打开数据',
                    dense: true,
                    icon: Icons.folder_open_rounded,
                    onPressed: enabled
                        ? () {
                            final value = _path.text.trim();
                            if (value.isEmpty) {
                              setState(() => _error = '打开数据失败：路径不能为空');
                              return;
                            }
                            _run(
                              'dataset.load',
                              {'path': value},
                              what: '打开数据',
                              successNote: (state) =>
                                  '已装载：${state['path'] ?? value}',
                            );
                          }
                        : null,
                  ),
                  PanelOutlineButton(
                    label: '重新读回',
                    dense: true,
                    icon: Icons.refresh_rounded,
                    onPressed: _busy ? null : _refresh,
                  ),
                  PanelOutlineButton(
                    label: '卸载',
                    dense: true,
                    icon: Icons.eject_rounded,
                    onPressed: enabled
                        ? () => _run(
                            'dataset.unload',
                            const <String, Object?>{},
                            what: '卸载',
                            successNote: (_) => '已卸载，GPU 资源释放',
                          )
                        : null,
                  ),
                  PanelOutlineButton(
                    label: '导出 CSV',
                    dense: true,
                    icon: Icons.download_rounded,
                    onPressed: enabled ? () => _export('csv') : null,
                  ),
                  PanelOutlineButton(
                    label: '导出 PLY',
                    dense: true,
                    icon: Icons.download_rounded,
                    onPressed: enabled ? () => _export('ply') : null,
                  ),
                ],
              ),
            ],
          ),
          PanelSection(
            title: 'POINT BUDGET',
            divideBefore: true,
            trailing: StatusTag(
              label: budget == null ? '未回读' : (budget == 0 ? '自动' : '$budget'),
              tone: TagTone.muted,
            ),
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _PathField(
                      controller: _budget,
                      enabled: enabled,
                      hint: '0 = 自动',
                      numeric: true,
                    ),
                  ),
                  SizedBox(width: tokens.spacing.md),
                  PanelOutlineButton(
                    label: '应用预算',
                    dense: true,
                    onPressed: enabled
                        ? () {
                            final value = int.tryParse(_budget.text.trim());
                            if (value == null || value < 0) {
                              setState(() => _error = '点预算失败：必须是不小于 0 的整数');
                              return;
                            }
                            _run(
                              'dataset.set_point_budget',
                              {'max_points': value},
                              what: '点预算',
                              successNote: (state) =>
                                  state['automatic_budget'] == true
                                  ? '已切换为自动预算'
                                  : '已设为 ${state['budget'] ?? value} 点',
                            );
                          }
                        : null,
                  ),
                ],
              ),
              SizedBox(height: tokens.spacing.sm),
              Text(
                '0 表示交给引擎自动决定；预算直接影响显存与可见点数，改完会重建 GPU 上传。',
                style: tokens.typography.meta.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
            ],
          ),
          if (_error != null) ...<Widget>[
            SizedBox(height: tokens.spacing.md),
            InlineError(message: _error!),
          ],
          if (_notice != null) ...<Widget>[
            SizedBox(height: tokens.spacing.sm),
            Text(
              _notice!,
              key: const ValueKey('panel_success'),
              style: tokens.typography.meta.copyWith(
                color: tokens.colors.accent,
              ),
            ),
          ],
          SizedBox(height: tokens.spacing.md),
          const NoticeBox(
            lede: '不设计多图层。',
            text:
                ' 引擎当前只有一个活动数据集；打开与导出的路径由上面的输入框录入，'
                '再转发给数据动作（本轮不引入平台文件选择器）。',
          ),
        ],
      ),
    );
  }

  void _export(String format) {
    final value = _path.text.trim();
    if (value.isEmpty) {
      setState(() => _error = '导出失败：请先在路径框填写导出目标');
      return;
    }
    _run(
      'dataset.export',
      {'path': value, 'format': format},
      what: '导出 $format',
      successNote: (state) => '已导出：$value（${state['format'] ?? format}）',
    );
  }
}

/// 路径/数字输入框（稿 `.notice` 的 field 风格，不借用主题默认输入框样式）。
class _PathField extends StatelessWidget {
  const _PathField({
    required this.controller,
    required this.enabled,
    required this.hint,
    this.numeric = false,
  });

  final TextEditingController controller;
  final bool enabled;
  final String hint;
  final bool numeric;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return TextField(
      key: ValueKey(numeric ? 'budget_field' : 'path_field'),
      controller: controller,
      enabled: enabled,
      maxLines: 1,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: false)
          : TextInputType.text,
      inputFormatters: numeric
          ? <TextInputFormatter>[
              FilteringTextInputFormatter.allow(RegExp(r'[0-9]')),
            ]
          : null,
      style: tokens.typography.rowValue.copyWith(
        color: tokens.colors.textPrimary,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: tokens.typography.meta.copyWith(
          color: tokens.colors.textMuted,
        ),
        contentPadding: EdgeInsets.symmetric(
          horizontal: tokens.spacing.md,
          vertical: tokens.spacing.md,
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
    );
  }
}
