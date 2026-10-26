/// 只读读数格式化（呈现层，不含任何原生依赖）。
///
/// 为什么放在 `presentation/`：状态条、概览卡、检查器都要格式化同一批数字，
/// 但 `widgets/`、`layouts/` 禁止 import `ffi/`（R2 护栏）。之前中文规模缩写
/// 只在 `GeoScatter3dService` 里有一份、千分位只在 HUD 里有一份，同一个界面
/// 出现两种"点数写法"。这里合并成一份真相，服务层转发调用它。
library;

/// 点的规模：`1234` → `1234`，`12345` → `1.2 万`，`123456789` → `1.2 亿`。
String formatPointCount(int value) {
  final digits = value.abs().toString();
  if (digits.length <= 4) return value < 0 ? '-$digits' : digits;
  final double scaled;
  final String unit;
  if (digits.length <= 8) {
    scaled = value / 10000;
    unit = '万';
  } else {
    scaled = value / 100000000;
    unit = '亿';
  }
  final text = scaled.abs() >= 100
      ? scaled.abs().toStringAsFixed(0)
      : scaled.abs().toStringAsFixed(1);
  return '$text $unit'.padLeft(0);
}

/// 千分位分组（诊断 HUD 用，保留逐位可读的精确值）。
String formatThousands(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return value < 0 ? '-$buffer' : buffer.toString();
}

/// 毫秒：没有读数时显示 `--`，绝不显示 `0.00` 冒充"零耗时"。
String formatMs(double? value, {int digits = 2}) {
  if (value == null || value <= 0) return '--';
  return value.toStringAsFixed(digits);
}

/// 数值：未就绪显示 `—`（em dash），不显示 0。
String formatNumber(double? value, {int digits = 2, String placeholder = '—'}) {
  if (value == null || !value.isFinite) return placeholder;
  return value.toStringAsFixed(digits);
}
