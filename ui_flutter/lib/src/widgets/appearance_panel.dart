import 'package:flutter/material.dart';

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
  const AppearancePanel({super.key, required this.service});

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
    final min = _applied['value_clip_min'];
    final max = _applied['value_clip_max'];
    if (min is num) _clipMin.text = min.toStringAsFixed(2);
    if (max is num) _clipMax.text = max.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _clipMin.dispose();
    _clipMax.dispose();
    super.dispose();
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
        _applied = <String, Object?>{..._applied, ...outcome.state};
        // 草稿交还给权威值，避免"手指停在 3.0、引擎其实是 2.97"。
        _sizeDraft = null;
        _heightDraft = null;
        final min = outcome.state['value_clip_min'];
        final max = outcome.state['value_clip_max'];
        if (min is num) _clipMin.text = min.toStringAsFixed(2);
        if (max is num) _clipMax.text = max.toStringAsFixed(2);
        // 背景等动作没有 state 时不谎称"已应用"，只说"已提交"。
        if (outcome.state.isEmpty) {
          _notice = '$what已提交，但原生没有回读该状态，显示值不作保证';
        }
      } else {
        _error = '$what失败：${outcome.message ?? outcome.code ?? '未知原因'}';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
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

    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, child) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          PanelSection(
            title: 'POINT RENDERING',
            trailing: StatusTag(label: _busy ? '提交中' : '已接线'),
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
              const ControlHint(
                label: '点形状',
                trailing: StatusTag(label: 'native 4 种', tone: TagTone.muted),
              ),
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
            title: 'COLOR MAPPING',
            divideBefore: true,
            trailing: const StatusTag(label: 'native 9 种', tone: TagTone.muted),
            children: <Widget>[
              ColorSwatchBar(
                ramp: map.ramp,
                selectedName: '${map.name} 色表',
                selectedIndexText: AppColormaps.indexLabel(colormap),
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
                  _submit('render.set_colormap_index', {
                    'index': index,
                  }, what: '色表');
                },
              ),
              SizedBox(height: tokens.spacing.sm),
              Text(
                map.note == null
                    ? '色条采样自原生着色器同名函数；九种色表按索引映射。'
                    : '${map.note}。色条采样自原生着色器同名函数。',
                style: tokens.typography.meta.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
            ],
          ),
          PanelSection(
            title: 'GEOMETRY',
            divideBefore: true,
            trailing: const StatusTag(label: '已接线'),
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
            open: _advanced,
            onTap: () => setState(() => _advanced = !_advanced),
          ),
          if (_advanced) ...<Widget>[
            PanelSection(
              title: 'VALUE CLIPPING',
              trailing: StatusTag(
                label: clipEnabled ? '裁切中' : '未裁切',
                tone: clipEnabled ? TagTone.accent : TagTone.muted,
              ),
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '按数值区间丢弃点',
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
                              // D-108：倒置区间必须在前端拦住，标准与区域统计一致
                              // （见 analysis_panel 的同款注释：原生不校验方向，
                              // 会静默接受并给出统计结果，见 test/engine_test.dart
                              // 【已知原生缺陷 3】）。此前只有区域有这道守卫，
                              // 裁切没有 → 同一个 App 两套校验标准。
                              if (min >= max) {
                                setState(() => _error = '下界必须小于上界');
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
              title: 'BACKGROUND',
              divideBefore: true,
              trailing: StatusTag(
                label: _backgroundLabel() ?? '未回读',
                tone: TagTone.muted,
              ),
              children: <Widget>[
                Wrap(
                  spacing: tokens.spacing.sm,
                  runSpacing: tokens.spacing.sm,
                  children: <Widget>[
                    for (final preset in backgroundPresets)
                      _BackgroundChip(
                        preset: preset,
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
                  '当前背景（原生回读）：${_backgroundLabel() ?? '—'}',
                  key: const ValueKey('background_readback'),
                  style: tokens.typography.meta.copyWith(
                    color: tokens.colors.textMuted,
                  ),
                ),
              ],
            ),
          ],
          // 限制说明留在首屏（稿把它放在可见区，不让用户先展开才看到边界）。
          // “高级”只折叠两组真正的次要控件，不折叠诚实声明。
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: NoticeBox(
              lede: '按属性列着色暂未开放。',
              text: ' 引擎没有暴露属性名，显示「列 0/列 1」会让人误以为看懂了数据',
              emphasis: '（§8-2）',
            ),
          ),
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
      ),
    );
  }

  /// 背景回读：native 以 `state.background = [r,g,b,a]` 原样带回归一化分量。
  String? _backgroundLabel() {
    final value = _applied['background'];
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
    required this.enabled,
    required this.onTap,
  });

  final RenderBackgroundPreset preset;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final r = preset.r;
    final g = preset.g;
    final b = preset.b;

    return Semantics(
      button: true,
      label: '背景 ${preset.name}',
      child: InkWell(
        key: ValueKey('background_${preset.name}'),
        onTap: enabled ? onTap : null,
        borderRadius: tokens.radii.controlRadius,
        child: Container(
          width: 74,
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spacing.sm,
            vertical: tokens.spacing.sm,
          ),
          decoration: BoxDecoration(
            color: Color.from(alpha: 1, red: r, green: g, blue: b),
            borderRadius: tokens.radii.controlRadius,
            border: Border.all(color: tokens.colors.border, width: 1),
          ),
          child: Text(
            preset.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // 深底用亮字、浅底用暗字：这是可读性判断，不是装饰色。
            style: tokens.typography.meta.copyWith(
              color: (r + g + b) / 3 > 0.5
                  ? tokens.colors.viewport
                  : tokens.colors.textPrimary,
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
          decoration: InputDecoration(
            isDense: true,
            hintText: '—',
            hintStyle: tokens.typography.rowValue.copyWith(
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
