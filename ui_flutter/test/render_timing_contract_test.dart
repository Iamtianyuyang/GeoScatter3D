import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 默认模式下的**静态守卫**（task-6）。
///
/// `frame_freshness_test.dart` 需要 `GS3D_ENGINE_E2E=1` 才真跑；没有原生库的机器上
/// 它是 skip 的。那样的环境下，这份"渲染时序契约"仍有责任被守住：
/// **不许把它删掉、改成永真、或只留一半**。所以这里用源码形状断言钉住契约结构。
///
/// 来历：静止跳帧(B2) 引擎侧单测全绿、ctest 35/35，部署版 App 却把画面冻住。
/// 结论是文档规则挡不住这类问题，必须可执行——见 docs/frontend-click-audit.md §3
/// 与 docs/performance-criteria.md §3.2。
void main() {
  final file = File('test/frame_freshness_test.dart');
  final src = file.existsSync() ? file.readAsStringSync() : '';

  test('渲染时序契约文件必须存在（不许删除来让门禁变绿）', () {
    expect(file.existsSync(), isTrue, reason: 'test/frame_freshness_test.dart 不存在');
    expect(src.length, greaterThan(2000), reason: '契约文件被清空/截断');
  });

  test('契约必须双向：既断言"该变的必须变"，也断言"不该变的必须逐字节不变"', () {
    // 只留 mustChange 的话，"每一帧都重画"就能冒充正确 —— 判据会退化成永真。
    expect(src, contains('mustChange('), reason: '缺少「该变的必须变」这一半');
    expect(src, contains('mustNotChange('), reason: '缺少「不该变的必须不变」这一半');
    expect(src, contains('isFalse'), reason: '画面相同的断言被删了');
    expect(src, contains('isTrue'), reason: '画面必须相同的断言被删了');
  });

  test('契约必须覆盖到每一类变更，而不是只测一个', () {
    for (final family in <String>[
      'dataset.load_synthetic',
      'dataset.load_sample',
      'camera.input',
      'camera.reset',
      'camera.gizmo_axis',
      'render.set_point_size',
      'render.set_point_shape',
      'render.set_colormap_index',
      'render.set_background',
      'render.set_height_exaggeration',
      'render.set_value_clip',
      'viewport.resize',
    ]) {
      expect(src, contains(family), reason: '契约不再覆盖 $family —— 覆盖面被缩小了');
    }
    // 只读动作要点名，且用**计数**而不是跨行字面量：
    // dart format 会把 `mustNotChange('x', ...)` 拆成多行，字面量匹配会假红
    // （本轮实测踩过一次），而只查动作名又会被 _settle 的 diagnostics.get 轮询误满足。
    for (final readOnly in <String>['measure.region_stats', 'pick.point']) {
      expect(src, contains(readOnly), reason: '只读动作 $readOnly 的「不得改画面」断言消失了');
    }
    final notChangeSites = 'mustNotChange('.allMatches(src).length - 1; // 减去定义
    expect(notChangeSites, greaterThanOrEqualTo(3),
        reason: '「不得改画面」的调用点只剩 $notChangeSites 条（应 ≥3）：'
            '删掉这一半，判据就会因为"什么都重画"而退化成永真');
    final changeSites = RegExp(r'await mustChange\(').allMatches(src).length;
    expect(changeSites, greaterThanOrEqualTo(12),
        reason: 'mustChange 调用点只剩 $changeSites 条（原 12），覆盖面被缩小');
  });

  test('出帧泵与跳过原因都必须留在文件里', () {
    expect(src, contains('frameSequence'), reason: 'requestFrame→frameSequence 推进的守卫被删了');
    expect(src, contains('requestFrame()'), reason: '出帧泵断言被删了');
    // 契约要求：跳过时必须能看见为什么跳过（AGENTS：skip 要写真实原因）
    expect(src, contains('GS3D_ENGINE_E2E'), reason: '跳过条件/原因被删，会变成无声跳过');
    expect(src, contains('skip: !enabled'), reason: '跳过条件写法变了，请同步更新本守卫');
  });

  test('X-101 的钉桩必须还在（修好时要逼人回来改名单，而不是静默放行）', () {
    expect(
      src,
      contains('已知原生缺陷 4（X-101）'),
      reason: '卸载数据集后无法出帧这一缺陷的钉桩被删除：若已修复，'
          '请把 dataset.unload 加回 mustChange 名单并更新 docs/frontend-click-audit.md',
    );
    expect(src, contains('render prerequisites missing'));
  });
}
