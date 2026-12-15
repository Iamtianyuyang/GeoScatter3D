import 'package:flutter/material.dart';

import '../presentation/readouts.dart';
import '../presentation/viewport_controller.dart';
import '../theme/app_colormaps.dart';
import '../theme/app_render_presets.dart';
import '../theme/app_tokens.dart';
import 'inspector_kit.dart';

/// 显示与外观检查器：每一项都真的打到 native 动作，并以回读为准。
///
/// 三条硬规矩（设计稿 §5「失败反馈规范」）：
/// 1. **不乐观**：控件显示的最终值只来自 native 回读（`outcome.state`，
///    以及 `diagnostics.render` 快照），提交前显示的是"草稿"并标出来；
/// 2. **不静默夹取**：滑标/输入越界照样下发，由原生拒绝并把 `invalid_params`
///    的原因原样显示；前端不做"最接近的合法值"；
/// 3. **不重复提交**：一次动作在飞时禁用同类提交（原生是同步等待渲染线程，
///    连点会把渲染线程排队打满）。
class AppearancePanel extends StatefulWidget {
  const AppearancePanel({
    super.key,
    required this.service,
    this.showLimits = false,
  });

  /// 小屏收起画布图例时，在色带旁保留数据范围。
  final bool showLimits;

  final ViewportController service;

  @override
  State<AppearancePanel> createState() => _AppearancePanelState();
}

class _AppearancePanelState extends State<AppearancePanel> {
  /// native 回读到的权威值（键与 `diagnostics.render` 同名）。
  Map<String, Object?> _applied = const <String, Object?>{};

  /// 拖动中的草稿：只显示，不发动作；松手才提交。
  double? _sizeDraft;
  double? _heightDraft;
  bool _busy = false;
  bool _advanced = false;
  String? _error;
  String? _notice;
  final TextEditingController _clipMin = TextEditingController();
  final TextEditingController _clipMax = TextEditingController();

  @override
  void initState() {
    super.initState();
    _applied = _renderSnapshot();
    // 初值只在初始化时回填一次：在 build() 里改控制器会边建边脏。
    _fillRange(_applied);
  }

  @override
  void dispose() {
    _clipMin.dispose();
    _clipMax.dispose();
    super.dispose();
  }

  void _fillRange(Map<String, Object?> values) {
    final min = values['value_clip_min'];
    final max = values['value_clip_max'];
    if (min is num) _clipMin.text = preciseNumber(min);
    if (max is num) _clipMax.text = preciseNumber(max);
  }

  Map<String, Object?> _renderSnapshot() {
    final render = widget.service.diagnostics['render'];
    return render is Map
        ? Map<String, Object?>.from(render)
        : const <String, Object?>{};
  }

  /// 权威值优先取本次动作的回读，其次取诊断快照；都没有就是 null（显示 `—`）。
  Object? _value(String key) {
    if (_applied.containsKey(key)) return _applied[key];
    final snapshot = _renderSnapshot();
    return snapshot[key];
  }

  double? _double(String key) {
    final value = _value(key);
    return value is num ? value.toDouble() : null;
  }

  int? _int(String key) {
    final value = _value(key);
    return value is num ? value.toInt() : null;
  }

  bool? _bool(String key) {
    final value = _value(key);
    return value is bool ? value : null;
  }

  /// 唯一出口：所有写操作都走 `ViewportController.invoke`。
  void _submit(
    String action,
    Map<String, Object?> params, {
    required String what,
  }) {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final outcome = widget.service.invoke(action, params);
    setState(() {
      _busy = false;
      if (outcome.ok) {
        _applied = <String, Object?>{
          ..._applied,
          if (action == 'render.set_color_source') ..._renderSnapshot(),
          ...outcome.state,
        };
        // 草稿交还给权威值，避免"手指停在 3.0、引擎其实是 2.97"。
        _sizeDraft = null;
        _heightDraft = null;
        if (action == 'render.set_color_source' ||
            action == 'render.set_value_clip') {
          _fillRange(_applied);
        }
        if (outcome.state.isEmpty) {
          _notice = '已提交$what，正在等待更新';
        }
      } else {
        _error = '$what失败：${outcome.message ?? outcome.code ?? '未知原因'}';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, _) => _contents(context),
    );
  }

  Widget _contents(BuildContext context) {
    final tokens = context.tokens;
    final sizes = tokens.sizes;
    final enabled = widget.service.ready && !_busy;

    final pointSize = _sizeDraft ?? _double('point_size');
    final heightMult = _heightDraft ?? _double('height_mult');
    final shape = _int('point_shape');
    final colormap = _int('colormap_index') ?? 0;
    final clipEnabled = _bool('value_clip_enabled') ?? false;
    final clipMin = _double('value_clip_min');
    final clipMax = _double('value_clip_max');
    final map = AppColormaps.byIndex(colormap);

    final lo = _double('color_min');
    final hi = _double('color_max');
    final showRange =
        widget.showLimits &&
        widget.service.diagnostics['has_dataset'] == true &&
        lo != null &&
        hi != null &&
        lo.isFinite &&
        hi.isFinite &&
        lo <= hi;
    final short = showRange && MediaQuery.sizeOf(context).height < 360;
    final mapping = <Widget>[
      PanelSegments(
        options: const ['高程 Z', '属性值'],
        selectedIndex: _int('color_source') ?? 0,
        onSelected: (index) {
          if (enabled) {
            _submit('render.set_color_source', {'index': index}, what: '着色依据');
          }
        },
      ),
      SizedBox(height: tokens.spacing.md),
      ColorSwatchBar(
        ramp: map.ramp,
        selectedName: '${map.name} 色表',
        selectedIndex: colormap,
        options: <SwatchOption>[
          for (final option in AppColormaps.all)
            SwatchOption(
              index: option.index,
              name: option.name,
              ramp: option.ramp,
            ),
        ],
        onSelected: (index) {
          if (!enabled) return;
          _submit('render.set_colormap_index', {'index': index}, what: '色表');
        },
      ),
      SizedBox(height: tokens.spacing.sm),
      if (showRange)
        _ScaleLimits(low: lo, high: hi)
      else
        Text(
          map.note ?? '轻点色带可更换色表。',
          style: tokens.typography.meta.copyWith(
            color: tokens.colors.textMuted,
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (short)
          ...mapping
        else
          PanelSection(
            title: '颜色映射',
            trailing: StatusTag(
              label: '${AppColormaps.all.length} 种色表',
              tone: TagTone.muted,
            ),
            children: mapping,
          ),
        PanelSection(
          title: '点的外观',
          divideBefore: true,
          trailing: _busy ? const StatusTag(label: '更新中') : null,
          children: <Widget>[
            PanelSlider(
              label: '点大小',
              value: pointSize ?? sizes.pointSizeMin,
              min: sizes.pointSizeMin,
              max: sizes.pointSizeMax,
              valueText: _sizeDraft != null
                  ? '${_sizeDraft!.toStringAsFixed(1)} px（草稿）'
                  : pointSize == null
                  ? '—'
                  : '${pointSize.toStringAsFixed(1)} px',
              minText: '${_px(sizes.pointSizeMin)} px',
              maxText: '${_px(sizes.pointSizeMax)} px',
              enabled: enabled,
              onChanged: (next) {
                if (!next.$2) {
                  setState(() => _sizeDraft = next.$1);
                  return;
                }
                _submit('render.set_point_size', {
                  'size': next.$1,
                }, what: '点大小');
              },
            ),
            const ControlHint(label: '点形状'),
            PanelSegments(
              options: const <String>['方形', '圆形', '菱形', '三角'],
              selectedIndex: shape,
              onSelected: (index) {
                if (!enabled) return;
                _submit('render.set_point_shape', {
                  'shape': index,
                }, what: '点形状');
              },
            ),
          ],
        ),
        PanelSection(
          title: '地形高度',
          divideBefore: true,
          children: <Widget>[
            PanelSlider(
              label: '高程夸张',
              value: heightMult ?? 1,
              min: sizes.heightMultMin,
              max: sizes.heightMultMax,
              trailing: heightMult == null && _heightDraft == null
                  ? const StatusTag(label: '未回读', tone: TagTone.muted)
                  : null,
              valueText: _heightDraft != null
                  ? '${_heightDraft!.toStringAsFixed(2)} ×（草稿）'
                  : heightMult == null
                  // 引擎诊断没有 height_mult（见文档 §9）：滑杆停在默认位置，
                  // 但值文本必须说"未回读"，不能画一个位置假装读到了 1.0×。
                  // 角标已经写了「未回读」，值位只给占位符，别把同一句说两遍
                  ? '—'
                  : '${heightMult.toStringAsFixed(2)} ×',
              minText: '${_px(sizes.heightMultMin)} ×',
              maxText: '${_px(sizes.heightMultMax)} ×',
              enabled: enabled,
              onChanged: (next) {
                if (!next.$2) {
                  setState(() => _heightDraft = next.$1);
                  return;
                }
                _submit('render.set_height_exaggeration', {
                  'mult': next.$1,
                }, what: '高程夸张');
              },
            ),
          ],
        ),
        AdvancedToggle(
          key: const ValueKey('advanced_toggle'),
          label: '数值筛选与背景色',
          open: _advanced,
          onTap: () => setState(() => _advanced = !_advanced),
        ),
        if (_advanced) ...<Widget>[
          PanelSection(
            title: '数值筛选',
            trailing: StatusTag(
              label: clipEnabled ? '裁切中' : '未裁切',
              tone: clipEnabled ? TagTone.accent : TagTone.muted,
            ),
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '只显示范围内的点',
                      style: tokens.typography.value.copyWith(
                        color: tokens.colors.textPrimary,
                      ),
                    ),
                  ),
                  Switch(
                    key: const ValueKey('clip_enabled_switch'),
                    value: clipEnabled,
                    // 开关本身也是"下发后等回读"，不做乐观翻转。
                    onChanged: enabled
                        ? (next) => _submit('render.set_value_clip', {
                            'enabled': next,
                            'min': clipMin ?? _parse(_clipMin.text) ?? 0.0,
                            'max': clipMax ?? _parse(_clipMax.text) ?? 1.0,
                          }, what: '数值裁切')
                        : null,
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _NumberField(
                      controller: _clipMin,
                      label: '下界',
                      initial: clipMin,
                      enabled: enabled,
                    ),
                  ),
                  SizedBox(width: tokens.spacing.md),
                  Expanded(
                    child: _NumberField(
                      controller: _clipMax,
                      label: '上界',
                      initial: clipMax,
                      enabled: enabled,
                    ),
                  ),
                  SizedBox(width: tokens.spacing.md),
                  PanelOutlineButton(
                    label: '应用',
                    dense: true,
                    onPressed: enabled
                        ? () {
                            final min = _parse(_clipMin.text);
                            final max = _parse(_clipMax.text);
                            if (min == null || max == null) {
                              setState(() => _error = '数值裁切失败：上下界必须是有限数字');
                              return;
                            }
                            if (min > max) {
                              setState(() => _error = '下界不能大于上界');
                              return;
                            }
                            _submit('render.set_value_clip', {
                              'enabled': true,
                              'min': min,
                              'max': max,
                            }, what: '数值裁切');
                          }
                        : null,
                  ),
                ],
              ),
            ],
          ),
          PanelSection(
            title: '画布背景',
            divideBefore: true,
            children: <Widget>[
              Wrap(
                spacing: tokens.spacing.sm,
                runSpacing: tokens.spacing.sm,
                children: <Widget>[
                  for (final preset in backgroundPresets)
                    _BackgroundChip(
                      preset: preset,
                      selected: _matchesBackground(preset),
                      enabled: enabled,
                      onTap: () => _submit('render.set_background', {
                        'r': preset.r,
                        'g': preset.g,
                        'b': preset.b,
                        'a': 1.0,
                      }, what: '背景色'),
                    ),
                ],
              ),
              SizedBox(height: tokens.spacing.sm),
              Text(
                '背景 RGB  ${_backgroundLabel() ?? '—'}',
                key: const ValueKey('background_readback'),
                style: tokens.typography.meta.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
            ],
          ),
        ],
        if (_error != null) ...<Widget>[
          SizedBox(height: tokens.spacing.md),
          InlineError(message: _error!),
        ],
        if (_notice != null) ...<Widget>[
          SizedBox(height: tokens.spacing.sm),
          Text(
            _notice!,
            key: const ValueKey('panel_notice'),
            style: tokens.typography.meta.copyWith(
              color: tokens.colors.textMuted,
            ),
          ),
        ],
      ],
    );
  }

  bool _matchesBackground(RenderBackgroundPreset preset) {
    final value = _value('background');
    if (value is! List || value.length < 3) return false;
    final channels = [preset.r, preset.g, preset.b];
    return channels.asMap().entries.every((part) {
      final component = value[part.key];
      return component is num && (part.value - component).abs() < 0.0001;
    });
  }

  /// 背景回读：native 以 `state.background = [r,g,b,a]` 原样带回归一化分量。
  String? _backgroundLabel() {
    final value = _value('background');
    if (value is! List || value.length < 3) return null;
    final parts = <String>[
      for (final channel in value.take(3))
        (channel as num).toDouble().toStringAsFixed(2),
    ];
    return parts.join(' / ');
  }

  /// 整数量去掉无意义的 `.0`（稿写「8 px」，不是「8.0 px」）。
  static String _px(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  static double? _parse(String text) {
    final value = double.tryParse(text.trim());
    return value == null || !value.isFinite ? null : value;
  }
}

class _BackgroundChip extends StatelessWidget {
  const _BackgroundChip({
    required this.preset,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final RenderBackgroundPreset preset;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fill = Color.from(
      alpha: 1,
      red: preset.r,
      green: preset.g,
      blue: preset.b,
    );
    final foreground = fill.computeLuminance() > 0.18
        ? AppTokens.light.colors.textPrimary
        : AppTokens.dark.colors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      label: '背景 ${preset.name}',
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: tokens.radii.controlRadius,
          side: BorderSide(
            color: selected ? tokens.colors.accent : tokens.colors.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          key: ValueKey('background_${preset.name}'),
          onTap: enabled ? onTap : null,
          borderRadius: tokens.radii.controlRadius,
          child: Container(
            constraints: BoxConstraints(
              minWidth: 78,
              minHeight: Theme.of(context).platform == TargetPlatform.android
                  ? tokens.sizes.tapTarget
                  : tokens.sizes.buttonHeight,
            ),
            padding: EdgeInsets.symmetric(horizontal: tokens.spacing.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  selected ? Icons.check_rounded : Icons.circle_outlined,
                  size: 14,
                  color: foreground,
                ),
                SizedBox(width: tokens.spacing.xs),
                Text(
                  preset.name,
                  style: tokens.typography.label.copyWith(color: foreground),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 数字输入（裁切上下界）。空/非法不静默变成 0。
class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.initial,
    required this.enabled,
  });

  final TextEditingController controller;
  final String label;
  final double? initial;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: tokens.typography.meta.copyWith(
            color: tokens.colors.textMuted,
          ),
        ),
        SizedBox(height: tokens.spacing.xs),
        TextField(
          key: ValueKey('clip_field_$label'),
          controller: controller,
          enabled: enabled,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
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

/// 切换着色字段时使用引擎回读的全局范围，筛选只改变可见点。
class _ScaleLimits extends StatelessWidget {
  const _ScaleLimits({required this.low, required this.high});
  final num low;
  final num high;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (first, last) = formatMapLimits(low, high);
    Widget value(String label, String number) => Text.rich(
      TextSpan(
        text: '$label  ',
        children: [
          TextSpan(
            text: number,
            style: t.typography.meta.copyWith(color: t.colors.textPrimary),
          ),
        ],
      ),
      style: t.typography.meta.copyWith(color: t.colors.textMuted),
    );
    return SizedBox(
      key: const ValueKey('panel_color_limits'),
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: t.spacing.sm,
        runSpacing: t.spacing.xs,
        children: [
          if (low == high)
            value('单一值', first)
          else ...[
            value('最小', first),
            value('最大', last),
          ],
        ],
      ),
    );
  }
}
