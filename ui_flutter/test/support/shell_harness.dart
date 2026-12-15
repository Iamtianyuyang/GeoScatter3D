import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

import 'fake_viewport.dart';

/// 三种断点 × 明暗两套主题的矩阵单元格。
class ShellCell {
  const ShellCell(this.name, this.size, this.brightness);

  final String name;
  final Size size;
  final Brightness brightness;

  /// 宽屏桌面：全量点击测试的基准单元格（契约要求每个元素在此必点一次）。
  static const String baselineCell = 'wide-dark';

  static const List<ShellCell> all = <ShellCell>[
    ShellCell('wide-dark', Size(1668, 944), Brightness.dark),
    ShellCell('wide-light', Size(1668, 944), Brightness.light),
    ShellCell('medium-dark', Size(860, 910), Brightness.dark),
    ShellCell('medium-light', Size(860, 910), Brightness.light),
    ShellCell('phone-dark', Size(390, 844), Brightness.dark),
    ShellCell('phone-light', Size(390, 844), Brightness.light),
  ];
}

/// 起一个和 `lib/main.dart` 同构的 App 外壳，返回用到的 service（便于断言动作）。
///
/// 复制 `main_shell_test.dart` 的 pump 方式：MaterialApp 必须跟着主题控制器重建，
/// 否则切主题的用例是假的。
Future<ViewportController> pumpShell(
  WidgetTester tester, {
  required ShellCell cell,
  FakeViewport? service,
}) async {
  tester.view.physicalSize = cell.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = AppThemeController(
    mode:
        cell.brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
  );
  addTearDown(controller.dispose);

  final engine = service ?? FakeViewport();
  await tester.pumpWidget(
    AppThemeScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder:
            (context, child) => MaterialApp(
              theme: buildAppTheme(AppTokens.light, Brightness.light),
              darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
              themeMode: controller.mode,
              home: MediaQuery(
                data: MediaQueryData(size: cell.size),
                // 不能塞 SizedBox.expand() 覆盖 viewport：那会让真 App 的
                // ViewportCanvas（缩放 FAB、诊断条、手势层、拾取标记）整块
                // 不进入测试树，\每个按钮都点\就无从谈起。
                child: MainShell(key:ObjectKey(engine),service: engine),
              ),
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return engine;
}

/// 按 key 前缀找出运行时存在的元素（避免把导航项名字写死）。
List<String> keysWithPrefix(WidgetTester tester, String prefix) {
  final out = <String>{};
  for (final el in tester.allElements) {
    final k = el.widget.key;
    if (k is ValueKey<String> && k.value.startsWith(prefix)) {
      out.add(k.value);
    }
  }
  final list = out.toList()..sort();
  return list;
}

/// 只点"展开/切换可见性"这一类控件，用来把被折叠隐藏的按钮暴露出来。
///
/// 纪律：清单阶段绝不触发有副作用的动作（清空数据集、导出、弹窗选文件），
/// 否则枚举本身就会污染现场，测出来的"覆盖全"是假的。
Future<List<String>> openEverything(
  WidgetTester tester, {
  void Function(String state)? onState,
  List<String>? misses,
  String? stopAfter,
}) async {
  final visited = <String>[];
  var stopRequested = false;
  Future<void> step(String name) async {
    visited.add(name);
    onState?.call(name);
    if (stopAfter != null && name == stopAfter) {
      stopRequested = true;
    }
  }

  Future<bool> tap(String key) async {
    final r = await tapKeySafe(tester, key);
    if (r == 'missed') {
      misses?.add(key);
    }
    return r == 'ok';
  }
  // 1) 检查器/抽屉：宽屏是常驻面板，窄屏是抽屉（`sheet: true` 形态）。
  //    判断必须用「屏幕上真的可见」而不是「在 widget 树里」——
  //    抽屉关着时 inspector_panel 也在树上，用树判断会整族漏掉 sheet 形态的控件
  //    （实测就是这么丢了 region_toggle 全族）。
  for (final k in <String>[
    'toggle_inspector',
    'workspace_dock',
    'viewport_fab',
    'inspector_open',
  ]) {
    if (panelVisible(tester)) {
      break;
    }
    if (await tap(k)) {
      await step(k);
    }
    if (stopRequested) return visited;
  }

  // 当前可见域里的折叠项必须当场展开：否则停在最后一个域时，
  // 其他域的折叠控件已经不在树上，「穷尽」会漏一半（实测就是这么丢的）。
  Future<void> expandCurrent(String where) async {
    for (final k in <String>[
      'advanced_toggle',
      'swatch_toggle',
      'region_toggle',
    ]) {
      if (await tap(k)) {
        await step('$k@$where');
        if (stopRequested) return;
      }
    }
    for (final row in keysWithPrefix(tester, 'row_')) {
      if (await tap(row)) {
        await step('$row@$where');
        if (stopRequested) return;
      }
    }
    // 弹层/面板里的 ListView 是惰性构建的：不在可视窗口的子项不在树上。
    await sweepScrolls(
      tester,
      onState: onState == null ? null : (sc) => onState('$where+$sc'),
    );
    if (tester.any(find.byKey(const ValueKey('swatch_option_0')))) {
      Navigator.of(
        tester.element(find.byKey(const ValueKey('swatch_option_0'))),
      ).pop();
      await tester.pumpAndSettle();
    }
  }

  for (final nav in keysWithPrefix(tester, 'nav_')) {
    if (stopRequested) return visited;
    if (await tap(nav)) {
      await step(nav);
      if (stopRequested) return visited;
      await expandCurrent(nav);
    }
  }
  // 宽屏下侧栏停靠项就是唯一的域导航，同样逐个切过去展开。
  for (final rail in keysWithPrefix(tester, 'rail_')) {
    if (stopRequested) return visited;
    if (await tap(rail)) {
      await step(rail);
      if (stopRequested) return visited;
      await expandCurrent(rail);
    }
  }
  // 全局可见性开关（诊断 HUD / 状态栏）。
  for (final k in <String>['toggle_diagnostics', 'toggle_status_strip']) {
    if (stopRequested) return visited;
    if (await tap(k)) {
      await step(k);
    }
  }
  return visited;
}

/// 对当前树上每个可滚动容器做有限次向下扫，把惰性构建的子项逼出来。
/// 每扫一步回调一次，调用方趁这个时机采样。
/// 对每个可滚动容器做到底扫描，直到不再出现新元素（定点迭代）。
///
/// `ListView` 惰性构建：不在可视窗口的子项不在树上，固定步数扫描
/// 会漏（实测 phone-dark 缺 `swatch_option_4`、medium-light 缺 `swatch_option_8`）。
Future<void> sweepScrolls(
  WidgetTester tester, {
  void Function(String state)? onState,
  int maxRounds = 24,
  double delta = 200,
}) async {
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  final count = find.byType(Scrollable).evaluate().length;
  for (var i = 0; i < count; i++) {
    final f = find.byType(Scrollable).at(i);
    try {
      final ro = tester.renderObject(f);
      if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty) {
        continue;
      }
      final center = ro.localToGlobal(Offset.zero) + ro.size.center(Offset.zero);
      if (!(Offset.zero & screen).contains(center)) {
        continue;
      }
      final position = tester.state<ScrollableState>(f).position;
      // jumpTo 而不是 drag：向下滑会把 showModalBottomSheet 直接 dismiss，
      // 实测就是这样丢了弹层里的选项（每个格丢的还不一样）。
      void snap() => onState?.call('scroll$i@${position.pixels.round()}');
      position.jumpTo(0);
      await tester.pump(const Duration(milliseconds: 120));
      snap();
      var guard = 0;
      while (position.pixels < position.maxScrollExtent - 0.5 &&
          guard++ < maxRounds) {
        position.jumpTo(position.pixels + delta);
        await tester.pump(const Duration(milliseconds: 120));
        snap();
      }
      // 最后再回一次顶：让下一步的展开动作从确定的滚动位置开始。
      position.jumpTo(0);
      await tester.pump(const Duration(milliseconds: 120));
    } catch (_) {
      continue;
    }
  }
}

/// 点一个 key。返回三种结果，**绝不把“没点到”当成成功**：
///  - `ok`      命中测试确认能打到该控件，且已真实 tap
///  - `missed`  中点落在别人身上（典型：滚动区外/被遮挡）——必须显式报出
///  - `absent`  当前状态下这个 key 不存在
Future<String> tapKeySafe(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey<String>(key));
  if (f.evaluate().isEmpty) {
    return 'absent';
  }
  // 先尽量滚到可见位置（列表/抽屉里的控件常见）。
  try {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  } catch (_) {
    // 不可滚动祖先等情况，继续用命中测试判定。
  }
  final ro = tester.renderObject(f);
  if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty || !ro.attached) {
    return 'missed';
  }
  final center = ro.localToGlobal(Offset.zero) + ro.size.center(Offset.zero);
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  if (!(Offset.zero & screen).contains(center)) {
    return 'missed';
  }
  if (!_hitTestReaches(tester, center, ro)) {
    return 'missed';
  }
  await tester.tap(f, warnIfMissed: false);
  await tester.pumpAndSettle();
  return 'ok';
}

/// 命中测试：中心点打到的渲染对象是不是它（或其子孙）。
bool _hitTestReaches(WidgetTester tester, Offset at, RenderBox box) {
  final result = tester.hitTestOnBinding(at);
  for (final entry in result.path) {
    final target = entry.target;
    RenderObject? node = target is RenderObject ? target : null;
    while (node != null) {
      if (node == box) {
        return true;
      }
      node = node.parent;
    }
  }
  return false;
}

/// 某个 key 是否**真的在屏幕上可见**（尺寸非空且落在视口内）。
bool panelVisible(WidgetTester tester, [String key = 'inspector_panel']) {
  final f = find.byKey(ValueKey<String>(key));
  if (f.evaluate().isEmpty) {
    return false;
  }
  final ro = tester.renderObject(f);
  if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty || !ro.attached) {
    return false;
  }
  final rect = ro.localToGlobal(Offset.zero) & ro.size;
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  return rect.overlaps(Offset.zero & screen) && rect.shortestSide > 1;
}
/// 往某个 key 的输入框里写值并提交（模拟真人敲回车）。
/// 返回 false 表示字段不存在或打不进去（调用方必须据此判定，不许默默跳过）。
Future<bool> typeByKey(WidgetTester tester, String key, String value) async {
  final f = find.byKey(ValueKey<String>(key));
  if (f.evaluate().isEmpty) {
    return false;
  }
  try {
    await Scrollable.ensureVisible(tester.element(f), duration: Duration.zero);
    await tester.pump(const Duration(milliseconds: 60));
  } catch (_) {
    // 不在滚动容器里
  }
  final edit = find
      .descendant(of: f, matching: find.byType(EditableText))
      .evaluate()
      .isNotEmpty
      ? find.descendant(of: f, matching: find.byType(EditableText)).first
      : f;
  await tester.enterText(edit, value);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 300));
  return true;
}
