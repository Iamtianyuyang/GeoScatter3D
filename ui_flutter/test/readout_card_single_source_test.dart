// 读数卡的「唯一实现」判据（task-7 质量项，手法沿用 colormap_table_test：
// 直接重解析源文件，而不是再写一份断言依赖的副本）。
//
// 为什么值得钉住：`MetricCard` 与 `ReadoutCard` 曾是两份几乎相同的实现，
// 于是 `hint ?? label`（给了来源提示就不再显示语义名）这个缺陷**同时存在两处** ——
// 我在逐 crop 验收里把它记为 D-056，修的时候也得修两遍，
// 而其中一份根本没有调用点（本次一并删除，-75 行）。
// 重复实现的成本不是行数，是"同一个 bug 会活多次"。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _repoFile(String relative) {
  var dir = Directory.current;
  for (var i = 0; i < 8; i++) {
    final candidate = '${dir.path}/$relative';
    // 不能只用 File.existsSync()：下面还要扫目录，用 typeSync 才能同时认文件与目录。
    if (FileSystemEntity.typeSync(candidate) != FileSystemEntityType.notFound) {
      return candidate;
    }
    if (dir.path == dir.parent.path) break;
    dir = dir.parent;
  }
  throw StateError('找不到 $relative（从 ${Directory.current.path} 向上找）');
}

/// 剥掉注释再匹配：上一版因为注释里解释了"为什么不用 hint ?? label"而把自己判红
/// （与 native/tests/LodBuilderTests.cpp 那条"剥注释"守卫是同一个坑）。
String _stripComments(String src) {
  final nl = String.fromCharCode(10);
  final out = StringBuffer();
  var i = 0;
  while (i < src.length) {
    if (i + 1 < src.length && src[i] == '/' && src[i + 1] == '/') {
      final end = src.indexOf(nl, i);
      if (end < 0) break;
      i = end + 1;
      out.write(nl);
    } else if (i + 1 < src.length && src[i] == '/' && src[i + 1] == '*') {
      final end = src.indexOf('*/', i + 2);
      if (end < 0) break;
      i = end + 2;
      out.write(' ');
    } else {
      out.writeCharCode(src.codeUnitAt(i));
      i++;
    }
  }
  return out.toString();
}

void main() {
  test('读数卡只有一份实现，且语义名与来源提示不许互斥', () {
    final kit = _stripComments(
      File(
        _repoFile('ui_flutter/lib/src/widgets/inspector_kit.dart'),
      ).readAsStringSync(),
    );

    // ① 死重复不得复活
    expect(
      RegExp(r'class\s+MetricCard\b').hasMatch(kit),
      isFalse,
      reason: 'MetricCard 是零调用点的重复实现（D-056 曾在两处同时存在），已删除',
    );
    expect(
      RegExp(r'class\s+ReadoutCard\b').allMatches(kit).length,
      1,
      reason: '读数卡必须只有一份实现，否则同类缺陷要修多次',
    );

    // ② 语义名与来源提示互斥的写法（缺陷本体）不得出现在任何呈现层文件里
    final libSrc = Directory(_repoFile('ui_flutter/lib/src'));
    final offenders = <String>[];
    for (final entity in libSrc.listSync(recursive: true).whereType<File>()) {
      if (!entity.path.endsWith('.dart')) continue;
      final text = _stripComments(entity.readAsStringSync());
      if (text.contains('hint ?? label') || text.contains('label ?? hint')) {
        offenders.add(entity.path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: '发现 `hint ?? label` 式互斥写法：$offenders —— 这会让来源提示顶掉语义名',
    );

    // ③ 两个信息必须同场：label 恒在、hint 作为后缀
    final body = kit.substring(kit.indexOf('class ReadoutCard'));
    expect(body.contains('text: label'), isTrue, reason: '语义名必须始终渲染（D-056）');
    expect(
      body.contains(r"'·$hint'"),
      isTrue,
      reason: '来源提示与语义名同一条基线（D-054/D-057：另起一行会把动作按钮顶出裁剪区）',
    );
  });

  test('读数卡键名契约仍由 ReadoutCard 提供（删除 MetricCard 不影响测试面）', () {
    final kit = _stripComments(
      File(
        _repoFile('ui_flutter/lib/src/widgets/inspector_kit.dart'),
      ).readAsStringSync(),
    );
    expect(
      kit.contains("ValueKey('metric_\$label')"),
      isTrue,
      reason: 'docs §6 的组件契约写的是 metric_* 键名，删除重复实现后仍必须存在',
    );
  });
}
