// 临时探针（收口时删除）：确认 widget test 环境里产品的 fontFamily
// 解析到的是真比例字体还是 Ahem 方块——决定"宽度截断"判据能不能信。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('font metrics probe', (tester) async {
    double w(String s, String? family) {
      final tp = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(fontFamily: family, fontSize: 20),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp.width;
    }

    for (final family in <String?>[
      'GeoSans',
      'NotoSansCJKsc',
      'Roboto',
      null,
    ]) {
      final narrow = w('iiiiiiiiii', family);
      final wide = w('MMMMMMMMMM', family);
      final cjk = w('拾取与区域统计', family);
      final latin = w('terrain.gs3d', family);
      debugPrint(
        'PROBE fam=$family i=$narrow M=$wide ratio=${(wide / narrow).toStringAsFixed(2)} '
        'cjk7=$cjk per=${(cjk / 7).toStringAsFixed(1)} latin12=$latin per=${(latin / 12).toStringAsFixed(1)}',
      );
    }
    expect(true, isTrue);
  });
}
