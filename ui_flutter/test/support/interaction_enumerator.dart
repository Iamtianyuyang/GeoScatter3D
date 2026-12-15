import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 运行时交互元素枚举器。
///
/// 存在意义：「每个按钮都点一遍」里的"每个"必须由 widget 树定义，
/// 不能由我手写的清单定义——手写清单本身就是这次要查的失效模式
/// （我以为自己覆盖全了，实际漏在接缝处）。
///
/// 匹配按**控件类型 + 回调非空**结构化判定，因此新增按钮无需改这里就会被抓到；
/// 只有"用了本枚举器还不认识的自定义可点击实现"才会漏，
/// 那部分由 `interaction_inventory_test.dart` 与静态回调站点做双向差集兜住。
class InteractiveHit {
  InteractiveHit({
    required this.type,
    required this.callbacks,
    required this.label,
    required this.ownerChain,
    required this.rect,
    required this.screenRect,
    this.selfKey,
    this.ancestorKey,
    this.element,
    this.enabled = true,
    this.iconCodePoint,
    this.textValue,
  });

  /// 命中的 widget 运行时类型，例如 `InkWell` / `PanelSlider`。
  final String type;

  /// 该元素上真正挂了的回调名（`tap`/`drag`/`typing`/`onPressed`/...）。
  ///
  /// 去重吞掉其他层时必须把那些层的回调**并进来**：
  /// `ToolButton` 的 `onTap` 挂在内层 `InkWell` 上、外层 `GestureDetector`
  /// 只有按下/抬起反馈，不并就会把按钮误判成"手势面"，
  /// 执行器于是对着按钮拖拽而不是点击，产出一堆假的 no-effect。
  List<String> callbacks;

  /// 语义标签：Tooltip > 内部 Text > key，用于人读与定位。
  final String label;

  /// 由近及远的 **App 自有**祖先 widget 类名（过滤掉 Flutter 内置类型）。
  final List<String> ownerChain;

  /// 自身尺寸与在屏幕坐标系中的矩形（用于中心点点击与可见性判定）。
  final Rect rect;
  final Rect screenRect;

  /// key：优先自身，其次近邻祖先（很多控件把 key 打在外层容器上）。
  final String? selfKey;
  final String? ancestorKey;

  /// 是否可点：祖先链上没有 ignoring 的 IgnorePointer / absorbing 的 AbsorbPointer。
  final bool enabled;

  final int? iconCodePoint;

  /// TextField 当前文本（用于"点之前先看清现场"）。
  final String? textValue;

  /// 面板归属：ownerChain 里第一个"布局容器"类名。
  String? get panel {
    for (final o in ownerChain) {
      if (_layoutOwnerPattern.hasMatch(o)) {
        return o;
      }
    }
    return null;
  }

  /// 是否为布局/可见性相关元素（决定它要不要跑满 6 组矩阵）。
  bool get layoutRelevant => panel != null;

  /// 元素类别：按钮 / 输入框 / 手势面 / 滚动监听。
  ///
  /// 分类依据是**该怎么驱动它**，而不是"我恰好看到了哪个回调名"：
  /// 外层容器只挂按下/抬起反馈、真正 `onTap` 在内层的情况很常见
  /// （`ToolButton` 就是），按回调名分类会把按钮误判成"手势面"，
  /// 执行器于是对着按钮拖拽，产出一堆假的"点击无反应"。
  String get kind {
    if (callbacks.contains('typing')) {
      return 'field';
    }
    if (type == 'Listener') {
      // 纯指针信号面（面板滚动容器）：不是按钮，用滚动驱动。
      return 'scroll-listener';
    }
    final onCanvas = ownerChain.any((o) => o == 'ViewportCanvas');
    if (onCanvas && !callbacks.contains('tap')) {
      // 视口本体：旋转/缩放靠拖拽，不能用 tap 驱动。
      return 'gesture-surface';
    }
    return 'button';
  }

  /// 运行时元素引用（仅同一次测试内使用，不序列化）。
  /// 执行器用它做「中心点命中测试确实打到这里」的真实点击，
  /// 而不是按 key 盲点——key 常常挂在外层容器上。
  Element? element;

  /// 被本元素吞掉的其他层类型（去重可逆，信息不丢）。
  List<String> wrapped = const <String>[];
  void markWrapped(List<String> w) => wrapped = w;

  /// 合并被吞层的回调名（保持顺序稳定，便于清单可重复）。
  void mergeCallbacks(List<String> extra) {
    final set = <String>{...callbacks, ...extra};
    callbacks = set.toList()..sort();
  }

  /// 中心点（屏幕坐标），执行器直接用它做真实 tap。
  Offset get center => screenRect.center;

  /// 当前矩阵单元格内是否真的在屏幕上可见。
  bool visibleOn(Size screen) =>
      !screenRect.isEmpty && screenRect.overlaps(Offset.zero & screen);

  /// 稳定 id：key 优先；无 key 时用「最近的 App 自有容器 + 类型 + 标签」兼底，
  /// 保证仍然可定位（但没有 key 的元素属于“测试不友好”，会被单独登记）。
  String idFor(String cell, int occurrence) {
    final k = selfKey ?? ancestorKey;
    if (k != null) {
      return '$cell::$k';
    }
    final anchor = ownerChain.firstWhere(
      (o) => o.isNotEmpty,
      orElse: () => panel ?? '-',
    );
    final base = '$anchor|$type|${label.isEmpty ? '-' : label}';
    return '$cell::$base#$occurrence';
  }

  Map<String, Object?> toMap(String id) => <String, Object?>{
    'id': id,
    'type': type,
    'kind': kind,
    'wrapped': wrapped,
    'callbacks': callbacks,
    'label': label,
    'panel': panel,
    'layout_relevant': layoutRelevant,
    'owner_chain': ownerChain,
    'self_key': selfKey,
    'ancestor_key': ancestorKey,
    'addressable': selfKey != null || ancestorKey != null,
    'enabled': enabled,
    'rect': <num>[
      screenRect.left,
      screenRect.top,
      screenRect.width,
      screenRect.height,
    ],
    'icon': iconCodePoint,
    'text_value': textValue,
  };
}

/// 布局/可见性相关的容器类名判定（与用户确认的矩阵口径一致：
/// 面板、分区展开、抽屉、NoticeBox、HUD）。
final RegExp _layoutOwnerPattern = RegExp(
  r'Panel|Section|Drawer|Notice|Hud|StatusBar|StatusStrip|TopBar|Rail|Fab|'
  r'Inspector|Sheet|Gizmo|Breadcrumb|ContextCard|Telemetry',
);

/// App 自有的 widget 类名集合，从源码现读（不写死名单，新增类自动生效）。
Set<String>? _appTypesCache;
Set<String> _appWidgetTypes() {
  if (_appTypesCache != null) {
    return _appTypesCache!;
  }
  final out = <String>{};
  final dirs = <String>['lib/src', 'lib'];
  for (final d in dirs) {
    final dir = Directory(d);
    if (!dir.existsSync()) {
      continue;
    }
    for (final e in dir.listSync(recursive: true).whereType<File>()) {
      if (!e.path.endsWith('.dart')) {
        continue;
      }
      final text = e.readAsStringSync();
      out.addAll(
        RegExp(r'^class ([A-Za-z0-9_]+)', multiLine: true)
            .allMatches(text)
            .map((m) => m.group(1)!),
      );
      out.addAll(
        RegExp(r'^abstract class ([A-Za-z0-9_]+)', multiLine: true)
            .allMatches(text)
            .map((m) => m.group(1)!),
      );
    }
  }
  return _appTypesCache = out;
}

/// 收集元素上真正挂着且非空的交互回调名。
List<String> _callbacksOf(Widget w) {
  final found = <String>[];
  void add(String name, bool present) {
    if (present) {
      found.add(name);
    }
  }

  if (w is GestureDetector) {
    add('tap', w.onTap != null);
    add('doubleTap', w.onDoubleTap != null);
    add('longPress', w.onLongPress != null);
    add(
      'drag',
      w.onPanStart != null ||
          w.onPanUpdate != null ||
          w.onHorizontalDragUpdate != null ||
          w.onVerticalDragUpdate != null ||
          w.onScaleUpdate != null,
    );
    add(
      'pointer',
      w.onTapDown != null || w.onTapUp != null || w.onTapCancel != null,
    );
  } else if (w is InkWell) {
    add('tap', w.onTap != null);
    add('doubleTap', w.onDoubleTap != null);
    add('longPress', w.onLongPress != null);
  } else if (w is InkResponse) {
    add('tap', w.onTap != null);
    add('longPress', w.onLongPress != null);
  } else if (w is Listener) {
    add(
      'pointer',
      w.onPointerDown != null ||
          w.onPointerSignal != null ||
          w.onPointerMove != null,
    );
  } else if (w is IconButton) {
    add('onPressed', w.onPressed != null);
    add('onLongPress', w.onLongPress != null);
  } else if (w is ButtonStyleButton) {
    // Elevated/Text/Outlined/Filled 全族的共同基类。
    add('onPressed', w.onPressed != null);
  } else if (w is Slider) {
    add('onChanged', w.onChanged != null);
    add('onChangeEnd', w.onChangeEnd != null);
  } else if (w is Switch) {
    add('onChanged', w.onChanged != null);
  } else if (w is Checkbox) {
    add('onChanged', w.onChanged != null);
  } else if (w is DropdownButton) {
    add('onChanged', w.onChanged != null);
  } else if (w is PopupMenuButton) {
    // 这个版本里 onSelected 不可为空：PopupMenuButton 本身就必然可点。
    add('onSelected', true);
  } else if (w is ListTile) {
    add('tap', w.onTap != null);
  } else if (w is Chip) {
    // 这个版本的点击回调在 mixin 上，基类只有 onDeleted。
    add(
      'tap',
      w is TappableChipAttributes ||
          w is SelectableChipAttributes ||
          w.onDeleted != null,
    );
  } else if (w is TextField) {
    add('typing', !w.readOnly);
    add('onChanged', w.onChanged != null);
    add('onSubmitted', w.onSubmitted != null);
  } else if (w is Semantics) {
    add(
      'semanticsTap',
      w.properties.button == true || w.properties.onTap != null,
    );
  } else if (w is ExpandIcon) {
    add('onPressed', w.onPressed != null);
  } else if (w is ReorderableListView) {
    add('drag', true);
  } else if (w is Scrollable) {
    add('scroll', true);
  }
  return found;
}

/// 只保留"用户能点"的类别：滚动条本体不算按钮，但 Scrollable 要单独记账，
/// 所以这里把 scroll 标记成非交互主体（执行器不点它，只统计）。
bool _isClickTarget(String callback) => callback != 'scroll';

/// 从元素向下找语义标签与文本值。
({String label, int? icon, String? text}) _describe(Element root) {
  String? text;
  int? icon;
  String? tooltip;
  String? hintText;
  root.visitChildren((el) {
    final w = el.widget;
    if (w is Text && (text == null) && (w.data?.isNotEmpty ?? false)) {
      text = w.data;
    } else if (w is Tooltip && tooltip == null) {
      tooltip = w.message;
    } else if (w is Icon && icon == null) {
      icon = w.icon?.codePoint;
    } else if (w is EditableText && hintText == null) {
      if (w.controller.text.isNotEmpty) {
        hintText = w.controller.text;
      }
    }
  });
  final label = tooltip ?? text ?? (icon != null ? '<icon $icon>' : '');
  return (label: label, icon: icon, text: hintText);
}

/// 祖先链里是否被"点不动"的容器包住。
bool _enabledAt(Element el) {
  bool enabled = true;
  el.visitAncestorElements((a) {
    final w = a.widget;
    if (w is IgnorePointer && w.ignoring) {
      enabled = false;
      return false;
    }
    if (w is AbsorbPointer && w.absorbing) {
      enabled = false;
      return false;
    }
    return true;
  });
  return enabled;
}

/// 控件类 key 的命名约定（lib 里实际就是这么取名的）。
final RegExp _controlKeyPattern = RegExp(
  r'^(open_document|btn|row|nav|rail|segment|slider|swatch|background|gizmo|clip|camera|'
  r'toggle|region|advanced|pick|notice|inspector|viewport|theme|dataset|frame)',
);

/// 向上找可定位的 key。
///
/// 之前只走 12 跳，而自己写的控件包裹很深
/// （`RailItemButton` 到内层 `GestureDetector` 超过 10 跳），
/// 导致“key 存在但找不到”——找不到就会被误判成不可寻址。
/// 现在：优先取控件类 key（最近的），其次取 8 跳内任意 key。
String? _nearestKey(Element el) {
  final self = el.widget.key;
  if (self is ValueKey<String> && self.value.isNotEmpty) {
    return self.value;
  }
  String? generic;
  var hops = 0;
  String? control;
  el.visitAncestorElements((a) {
    final k = a.widget.key;
    if (k is ValueKey<String> && k.value.isNotEmpty) {
      if (generic == null && hops <= 8) {
        generic = k.value;
      }
      if (_controlKeyPattern.hasMatch(k.value)) {
        control = k.value;
        return false;
      }
    }
    return ++hops < 40;
  });
  return control ?? generic;
}

/// 去重用的语义优先级：同一位置只算一个“按钮”，但必须留下真正挂业务回调的那一层，
/// 而不是 Flutter 内部控制链底层的管道（`InkWell` 往下会包出 `Listener`，
/// 按“取最深”会把一切控件都错报成 Listener）。
int _clickRank(InteractiveHit h) {
  final t = h.type;
  if (t == 'Listener' || t == 'Semantics' || t.endsWith('Scope')) {
    return 0;
  }
  // 框架自带的管道节点（MaterialApp/Overlay 内部的 Listener）不是 App 控件，
  // 它们除了根作用域外没有任何 App 自有祖先，计入分母会虚增“按钮数”。
  if (t == 'InkWell' || t == 'InkResponse') {
    return 2;
  }
  if (h.callbacks.contains('typing')) {
    return 4;
  }
  return 3; // GestureDetector / 各类按钮
}

/// 在同一控件内去掉包装层。相邻控件即使中心相同也要分别记录。
/// 位置相同（中心差 < 1.5px）时保留优先级最高、
/// 遍历时最早出现的那个；被吞掉的层记进 `wrapped`，信息不丢。
List<InteractiveHit> _dedupeWrappers(List<InteractiveHit> ordered) {
  final kept = <InteractiveHit>[];
  final absorbed = <InteractiveHit, List<String>>{};
  final merged = <InteractiveHit, List<String>>{};
  for (final h in ordered) {
    final clash = kept.indexWhere((k) {
      if ((k.center - h.center).distance >= 1.5) return false;
      // 例如检查器的滚动区和统计按钮正好同心，二者的手势和业务键不同。
      final a = k.selfKey ?? k.ancestorKey;
      final b = h.selfKey ?? h.ancestorKey;
      if (a == null || b == null || a == b) return true;
      // 视口外层 Listener 与手势面本身共用完整边界，仍属于同一区域。
      return (k.rect.width - h.rect.width).abs() < 1.5 &&
          (k.rect.height - h.rect.height).abs() < 1.5;
    });
    if (clash < 0) {
      kept.add(h);
      continue;
    }
    final incumbent = kept[clash];
    if (_clickRank(h) > _clickRank(incumbent)) {
      absorbed[h] = [incumbent.type, ...?absorbed[incumbent]];
      merged[h] = [...h.callbacks, ...incumbent.callbacks, ...?merged[incumbent]];
      kept[clash] = h;
    } else {
      absorbed[incumbent] = [h.type, ...?absorbed[incumbent]];
      merged[incumbent] = [
        ...incumbent.callbacks,
        ...h.callbacks,
        ...?merged[h],
      ];
    }
  }
  absorbed.forEach((h, w) => h.markWrapped(w));
  merged.forEach((h, c) => h.mergeCallbacks(c));
  return kept;
}

/// 框架管道节点计数（每次枚举重置，供报告留痕）。
int frameworkPlumbing = 0;

/// 同一快照里被 **多个元素共用** 的 key（重复地址）。
///
/// 一个 key 命中多个元素时，任何按 key 的定位都是歧义的：
/// 测试可能点到另一个控件却报告成功。清单阶段必须先清零它。
List<String> duplicateKeysOf(WidgetTester tester) {
  final counts = <String, int>{};
  for (final el in tester.allElements) {
    final k = el.widget.key;
    if (k is ValueKey<String> && k.value.isNotEmpty) {
      counts[k.value] = (counts[k.value] ?? 0) + 1;
    }
  }
  final dup = counts.entries.where((e) => e.value > 1).map((e) => '${e.key}×${e.value}').toList()..sort();
  return dup;
}

/// 枚举当前 widget 树里的全部可交互元素（按遍历顺序，保证 id 可重复）。
List<InteractiveHit> enumerateInteractive(WidgetTester tester) {
  final appTypes = _appWidgetTypes();
  final hits = <InteractiveHit>[];
  frameworkPlumbing = 0;
  for (final el in tester.allElements) {
    final w = el.widget;
    final cbs = _callbacksOf(w).where(_isClickTarget).toList();
    if (cbs.isEmpty) {
      continue;
    }
    final ro = el.renderObject;
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) {
      continue;
    }
    final chain = <String>[];
    el.visitAncestorElements((a) {
      final t = a.widget.runtimeType.toString();
      // State 类不会出现在 widget 上，这里拿到的就是 App 自有 widget 类名。
      if (appTypes.contains(t) && !chain.contains(t)) {
        chain.add(t);
      }
      return chain.length < 12;
    });
    final controlOwned = chain.any(
      (o) =>
          o != 'AppThemeScope' &&
          o != 'MainShell' &&
          RegExp(
            r'Panel|Section|Bar|Dock|Fab|Hud|Gizmo|Card|Pill|Button|Field|'
            r'Canvas|Row|Strip|Nav|Toggle|Slider|Swatch|Gate|Form|Chip|Cell',
          ).hasMatch(o),
    );
    if ((w is Listener || w is Semantics) && !controlOwned) {
      // 纯框架管道：跳过，但计数留痕，保证“跳过”本身可审计。
      frameworkPlumbing += 1;
      continue;
    }
    final desc = _describe(el);
    hits.add(
      InteractiveHit(
        type: w.runtimeType.toString(),
        callbacks: cbs,
        label: desc.label,
        ownerChain: chain,
        rect: Offset.zero & ro.size,
        screenRect: ro.localToGlobal(Offset.zero) & ro.size,
        selfKey:
            w.key is ValueKey<String> ? (w.key! as ValueKey<String>).value : null,
        ancestorKey: _nearestKey(el),
        element: el,
        enabled: _enabledAt(el),
        iconCodePoint: desc.icon,
        textValue: desc.text,
      ),
    );
  }
  return _dedupeWrappers(hits);
}

/// 给 hits 分配稳定 id（同单元格内重复签名按出现顺序编号）。
///
/// **同一地址被多条命中声称时必须合并**：`ToolButton` 的外层
/// `GestureDetector`（只有按下/抬起反馈）和内层 `InkWell`（真正挂 `onTap`）
/// 中心差超过去重阈值，却共享祖先 key；先到先得会让"只有 pointer、
/// 矩形还是外层容器"的那条胜出，执行器就照着容器中心去点一个按钮。
/// 合并规则：回调取并集，命中面取面积更小的（更精确）。
Map<String, InteractiveHit> assignIds(
  String cell,
  List<InteractiveHit> hits,
) {
  final counts = <String, int>{};
  final out = <String, InteractiveHit>{};
  for (final h in hits) {
    final base =
        '${h.panel ?? '-'}|${h.type}|${h.label.isEmpty ? '-' : h.label}';
    final n = (counts[base] ??= 0);
    counts[base] = n + 1;
    final id = h.idFor(cell, n);
    final prev = out[id];
    if (prev == null) {
      out[id] = h;
      continue;
    }
    final keep = h.rect.height * h.rect.width <= prev.rect.height * prev.rect.width
        ? h
        : prev;
    final drop = identical(keep, h) ? prev : h;
    keep.mergeCallbacks(drop.callbacks);
    keep.markWrapped([...keep.wrapped, drop.type, ...drop.wrapped]);
    out[id] = keep;
  }
  return out;
}

/// 把多个状态/单元格的枚举结果并成清单 JSON。
void writeInventory(Map<String, Object?> payload, {String? path}) {
  final target = path ?? Platform.environment['GS3D_INVENTORY_OUT'];
  if (target == null) {
    return;
  }
  final file = File(target);
  file.parent.createSync(recursive: true);
  const encoder = JsonEncoder.withIndent('  ');
  file.writeAsStringSync(encoder.convert(payload));
}
