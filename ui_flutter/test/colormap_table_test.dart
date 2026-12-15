@Tags(['native-contract'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/theme/app_colormaps.dart';

/// 色表对账测试：`AppColormaps` 的每一个锚点都必须等于 Vulkan 着色器里的值。
///
/// 为什么要解析着色器而不是打快照：色表名与色条是 UI 侧自造的（native 只认
/// 索引，见 `docs/frontend-design-system.md` §8-3），一旦着色器改了 LUT 而
/// 前端没跟，界面就会"看着是 Turbo、渲染出来是别的东西"。这条测试把那层
/// 自造映射钉回唯一的真相源。
void main() {
  final shader = File(_shaderPath());
  late String source;

  setUpAll(() {
    expect(shader.existsSync(), isTrue, reason: '找不到 ${shader.path}');
    source = shader.readAsStringSync();
  });

  test('十张色表齐全且索引连续', () {
    expect(AppColormaps.all.map((map) => map.index), <int>[
      0,
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
    ]);
    expect(AppColormaps.maxIndex, 9);
    for (final map in AppColormaps.all) {
      expect(map.anchors.length, greaterThanOrEqualTo(2), reason: map.name);
      expect(map.name, isNotEmpty);
    }
  });

  test('程序化色表的锚点逐个等于着色器', () {
    // 索引 -> 着色器函数名。dispatch 的 default 分支是 geo（索引 0）。
    const functions = <int, String>{
      0: 'geo',
      1: 'viridis',
      2: 'jet',
      3: 'gray',
      4: 'thermal',
      5: 'coolwarm',
      6: 'turbo',
      7: 'plasma',
      9: 'terrain',
    };
    for (final entry in functions.entries) {
      final expected = _anchorsOf(source, entry.value);
      final actual = AppColormaps.byIndex(entry.key).anchors;
      expect(actual.length, expected.length, reason: '${entry.value} 锚点数量不一致');
      for (var index = 0; index < expected.length; index++) {
        // 逐通道比较：打包成单个整数后，红色通道的 1 阶差异会变成 65536，
        // 用整体容差等于只守住了蓝通道。
        for (final channel in const ['R', 'G', 'B']) {
          final shift = channel == 'R'
              ? 16
              : channel == 'G'
              ? 8
              : 0;
          expect(
            (actual[index] >> shift) & 0xFF,
            closeTo((expected[index] >> shift) & 0xFF, 1.0),
            reason:
                '${entry.value}[#$index] $channel 与着色器不一致：'
                '前端 0x${actual[index].toRadixString(16).padLeft(6, '0')} vs '
                '着色器 0x${expected[index].toRadixString(16).padLeft(6, '0')}',
          );
        }
      }
    }
  });

  test('连续色表在上界到达最后一个锚点', () {
    // 上限处 s 为整数，使用它的小数部分会回到倒数第二个锚点。
    expect(source, isNot(contains('fract(s)')));
    expect(source, contains('case 9u:  return colormap_terrain(t);'));
    final anchors=AppColormaps.byIndex(9).colors;
    for(var i=1;i<anchors.length;i++){
      expect(anchors[i].computeLuminance(),greaterThan(anchors[i-1].computeLuminance()),reason:'地形色带第 $i 段亮度反转');
    }
  });

  test('Rainbow256 的色条是同一份 LUT 的等距采样', () {
    final lut = _rainbow256(source);
    expect(lut, hasLength(256));
    final last = lut.length - 1;
    final samples = <int>[
      for (var k = 0; k < 8; k++) lut[(k * last / 7).round()],
    ];
    expect(AppColormaps.byIndex(8).anchors, samples);
  });

  test('着色器 dispatch 覆盖的索引与前端表一致', () {
    final dispatched =
        RegExp(
            r'case (\d)u:\s*return colormap_(\w+)\(t\)',
          ).allMatches(source).map((m) => int.parse(m.group(1)!)).toSet()
          ..add(0); // default 分支 = geo
    expect(
      AppColormaps.all.map((map) => map.index).toSet(),
      equals(dispatched),
      reason: '原生多/少一张色表时，前端表必须跟着改，不能显示不存在的名字',
    );
  });
}

/// `assets/shaders/point.frag`：从包目录往上找仓库根。
String _shaderPath() {
  var dir = Directory.current;
  for (var step = 0; step < 5; step++) {
    final candidate = File('${dir.path}/assets/shaders/point.frag');
    if (candidate.existsSync()) return candidate.path;
    dir = dir.parent;
  }
  return 'assets/shaders/point.frag';
}

/// 取 `colormap_<name>()` 里的 `vec3(r, g, b)` 锚点，量化成 0xRRGGBB。
List<int> _anchorsOf(String source, String name) {
  final start = source.indexOf('vec3 colormap_$name(float t)');
  expect(start, greaterThan(-1), reason: '着色器里没有 colormap_$name');
  final end = source.indexOf('\n}', start);
  final body = source.substring(start, end);
  final anchors = RegExp(
    r'vec3\(\s*([\d.]+),\s*([\d.]+),\s*([\d.]+)\s*\)',
  ).allMatches(body);
  // gray 是 return vec3(t)，没有常量锚点。
  if (anchors.isEmpty) return <int>[0x000000, 0xFFFFFF];
  return <int>[
    for (final match in anchors)
      (roundChannel(match.group(1)!) << 16) |
          (roundChannel(match.group(2)!) << 8) |
          roundChannel(match.group(3)!),
  ];
}

int roundChannel(String value) => (double.parse(value) * 255).round();

List<int> _rainbow256(String source) {
  final start = source.indexOf('kRainbow256');
  final end = source.indexOf(');', start);
  return <int>[
    for (final match in RegExp(
      r'vec3\(\s*([\d.]+),\s*([\d.]+),\s*([\d.]+)\s*\)',
    ).allMatches(source.substring(start, end)))
      (roundChannel(match.group(1)!) << 16) |
          (roundChannel(match.group(2)!) << 8) |
          roundChannel(match.group(3)!),
  ];
}
