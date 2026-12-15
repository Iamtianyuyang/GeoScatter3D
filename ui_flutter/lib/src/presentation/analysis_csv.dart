import 'viewport_controller.dart';

/// 只写用户已经看到的原生读数，不从缩短显示的小数字符串反推。
String? analysisCsv(PointPick? point, RegionStats? region) {
  final records = <Map<String, Object>>[];
  if (point != null && point.hit && !point.failed) {
    if ([
      point.x,
      point.y,
      point.z,
      point.value,
    ].any((value) => value == null || !value.isFinite)) {
      throw const FormatException('拾取读数不完整，请重新选择一点');
    }
    records.add({
      'record': 'point',
      'x': point.x!,
      'y': point.y!,
      'z': point.z!,
      'value': point.value!,
    });
  }
  if (region != null && !region.failed) {
    final bounds = region.bounds;
    if (bounds == null ||
        [bounds.$1, bounds.$2, bounds.$3, bounds.$4].any((v) => !v.isFinite) ||
        (!region.empty &&
            [
              region.min,
              region.max,
              region.mean,
              region.stdDev,
            ].any((v) => v == null || !v.isFinite))) {
      throw const FormatException('区域读数不完整，请重新统计');
    }
    records.add({
      'record': 'region',
      'min_x': bounds.$1,
      'max_x': bounds.$2,
      'min_y': bounds.$3,
      'max_y': bounds.$4,
      'count': region.count,
      if (!region.empty) ...{
        'min': region.min!,
        'max': region.max!,
        'mean': region.mean!,
        'std_dev': region.stdDev!,
      },
      for (final (index, count) in region.histogram.indexed)
        'bin_${index + 1}': count,
    });
  }
  if (records.isEmpty) return null;
  final columns = [
    'record',
    'x',
    'y',
    'z',
    'value',
    'min_x',
    'max_x',
    'min_y',
    'max_y',
    'count',
    'min',
    'max',
    'mean',
    'std_dev',
    if (region != null && !region.failed)
      for (var i = 1; i <= region.histogram.length; i++) 'bin_$i',
  ];
  // 列只包含固定标记与数字，不写入任意文本、源路径或屏幕坐标。
  return [
    columns.join(','),
    for (final record in records)
      columns.map((name) => record[name] ?? '').join(','),
    '',
  ].join('\r\n');
}
