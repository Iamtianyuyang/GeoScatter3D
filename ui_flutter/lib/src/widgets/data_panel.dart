import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, TextInputFormatter;

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_tokens.dart';
import 'workbench_notice.dart';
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
  final TextEditingController _budget = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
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
  void _refresh({bool feedback = false}) {
    final outcome = widget.service.invoke('diagnostics.get');
    if (feedback) {
      final message = outcome.ok
          ? '数据概览已刷新'
          : '刷新失败，${outcome.message ?? '请检查当前数据'}';
      WorkbenchNotice(message, error: !outcome.ok).dispatch(context);
    }
    if (!outcome.ok) return;
    setState(() {
      if (feedback) {
        _error = null;
        _notice = null;
      }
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

  Future<void> _document({String? format, bool folder = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = _error = null;
    });
    final result = format == null
        ? await widget.service.openDocument(folder: folder)
        : await widget.service.exportDocument(format);
    if (!mounted) return;
    if (result != null && result.ok) _refresh();
    setState(() {
      _busy = false;
      if (result == null) return;
      if (!result.ok) {
        _error = result.message ?? '文件处理失败，请检查文件和可用空间';
      } else if (format == null) {
        _notice = '已装载：${widget.service.datasetLabel}';
      } else {
        _notice = '已导出：${result.state["path"] ?? format.toUpperCase()}';
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.service,
    builder: (context, _) => _buildData(context),
  );

  Widget _buildData(BuildContext context) {
    final tokens = context.tokens;
    final lod = _section('lod');
    final hasDataset = _hasDataset();
    final sourcePoints = _int(lod, 'source_points');
    final drawnPoints = _int(lod, 'drawn_points');
    final levelIndex = _int(lod, 'level_index');
    final levelCount = _int(lod, 'level_count');
    final budget = _int(lod, 'budget');
    final enabled = widget.service.ready && !_busy;

    final active = enabled && hasDataset == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FilledButton.icon(
          key: const ValueKey('btn_打开数据'),
          onPressed: enabled ? () => _document() : null,
          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          icon: const Icon(Icons.folder_open_rounded),
          label: const Text('打开数据'),
        ),
        SizedBox(height: tokens.spacing.sm),
        Text(
          '支持 CSV、DAT、GS3D。分级或分块数据请打开整个数据包。',
          style: tokens.typography.body.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
        SizedBox(height: tokens.spacing.md),
        Wrap(
          spacing: tokens.spacing.sm,
          runSpacing: tokens.spacing.sm,
          children: [
            PanelOutlineButton(
              label: '打开数据包',
              icon: Icons.folder_copy_outlined,
              onPressed: enabled ? () => _document(folder: true) : null,
            ),
            PanelOutlineButton(
              label: '载入示例',
              icon: Icons.terrain_outlined,
              onPressed: enabled
                  ? () => _run(
                      'dataset.load_sample',
                      const {},
                      what: '载入示例',
                      successNote: (_) => '已加载内置示例',
                    )
                  : null,
            ),
          ],
        ),
        if (_error != null) ...[
          SizedBox(height: tokens.spacing.md),
          InlineError(message: _error!),
        ],
        if (_notice != null) ...[
          SizedBox(height: tokens.spacing.md),
          Semantics(
            liveRegion: true,
            child: Text(
              _notice!,
              key: const ValueKey('panel_success'),
              style: tokens.typography.body.copyWith(
                color: tokens.colors.accent,
              ),
            ),
          ),
        ],
        PanelSection(
          title: '数据概览',
          divideBefore: true,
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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: ReadoutCard(
                    label: '源点数',
                    value: sourcePoints == null
                        ? null
                        : formatThousands(sourcePoints),
                    // 卡宽只有 ~150px：拼成「源点数 / 运行时读取」会被 ellipsize
                    // （标准 A 逐张复核抓到，label 本身已经在说是什么）。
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
                  ),
                ),
              ],
            ),
            SizedBox(height: tokens.spacing.sm),
            ReadoutRow(label: '名称', value: widget.service.datasetLabel),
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
          title: '导出点云',
          divideBefore: true,
          children: [
            Text(
              '保留全部源点和原始坐标，忽略显示筛选。',
              style: tokens.typography.label.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
            SizedBox(height: tokens.spacing.md),
            Wrap(
              spacing: tokens.spacing.sm,
              runSpacing: tokens.spacing.sm,
              children: [
                for (final format in ['csv', 'ply'])
                  PanelOutlineButton(
                    label: '导出 ${format.toUpperCase()}',
                    icon: Icons.download_rounded,
                    onPressed: active ? () => _document(format: format) : null,
                  ),
              ],
            ),
          ],
        ),
        PanelSection(
          title: '绘制点预算',
          divideBefore: true,
          trailing: StatusTag(
            label: budget == null ? '未回读' : (budget == 0 ? '自动' : '$budget'),
            tone: TagTone.muted,
          ),
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _BudgetField(
                    controller: _budget,
                    enabled: enabled,
                    hint: '0 = 自动',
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
              '填 0 自动分配。降低点数可减少绘制开销。',
              style: tokens.typography.meta.copyWith(
                color: tokens.colors.textMuted,
              ),
            ),
          ],
        ),
        SizedBox(height: tokens.spacing.lg),
        Wrap(
          spacing: tokens.spacing.sm,
          runSpacing: tokens.spacing.sm,
          children: [
            PanelOutlineButton(
              label: '重新读回',
              icon: Icons.refresh_rounded,
              onPressed: enabled ? () => _refresh(feedback: true) : null,
            ),
            PanelOutlineButton(
              label: '卸载',
              icon: Icons.eject_rounded,
              onPressed: active
                  ? () => _run(
                      'dataset.unload',
                      const {},
                      what: '卸载',
                      successNote: (_) => '已卸载',
                    )
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

/// 预算输入框（稿 `.notice` 的 field 风格，不借用主题默认输入框样式）。
class _BudgetField extends StatelessWidget {
  const _BudgetField({
    required this.controller,
    required this.enabled,
    required this.hint,
  });

  final TextEditingController controller;
  final bool enabled;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return TextField(
      key: const ValueKey('budget_field'),
      controller: controller,
      enabled: enabled,
      maxLines: 1,
      keyboardType: TextInputType.number,
      inputFormatters: <TextInputFormatter>[
        FilteringTextInputFormatter.digitsOnly,
      ],
      style: tokens.typography.rowValue.copyWith(
        color: tokens.colors.textPrimary,
      ),
      textAlignVertical: TextAlignVertical.center,
      decoration: panelNumberDecoration(context, hint: hint, roomy: true),
    );
  }
}
