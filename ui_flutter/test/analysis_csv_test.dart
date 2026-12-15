import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/presentation/analysis_csv.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';

void main() {
  const point = PointPick(
    hit: true,
    x: 9876543.125,
    y: -1234.0625,
    z: 1.00000001,
    value: 18,
    screenX: 111,
    screenY: 22,
  );
  const empty = RegionStats(
    count: 0,
    min: null,
    max: null,
    mean: null,
    stdDev: null,
    bounds: (1, 2, 3, 4),
    histogram: [0, 0, 0, 0, 0],
  );

  test('没有读数或失败时不生成虚假记录', () {
    expect(analysisCsv(null, null), isNull);
    expect(
      analysisCsv(const PointPick.empty(), const RegionStats.failed('未完成')),
      isNull,
    );
    expect(
      () => analysisCsv(const PointPick(hit: true), null),
      throwsFormatException,
    );
  });

  test('拾取导出保留原始精度和负号，不包含屏幕坐标', () {
    final csv = analysisCsv(point, const RegionStats.failed('未完成'))!;
    expect(csv, contains('point,9876543.125,-1234.0625,1.00000001,18.0,'));
    expect(csv, isNot(contains('111')));
    expect(csv, isNot(contains('未完成')));
    expect(csv.trim().split('\r\n'), hasLength(2));
  });

  test('空区域保留边界和点数，均值等未定义字段留空', () {
    final lines = analysisCsv(null, empty)!.trim().split('\r\n');
    final row = Map.fromIterables(lines[0].split(','), lines[1].split(','));
    expect(row['record'], 'region');
    expect(row['min_y'], '3.0');
    expect(row['count'], '0');
    expect(row['mean'], '');
    expect(row['std_dev'], '');
    expect(row['bin_5'], '0');
  });
}
