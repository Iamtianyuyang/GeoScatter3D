import 'dart:convert';

import 'package:flutter/services.dart';

/// 直接注册本次构建打包的完整字族，避免 Flutter 测试默认方块字体造成宽度误报。
Future<void> loadAppFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in manifest.cast<Map>()) {
    final id = family['family'] as String;
    if (!{'MaterialIcons', 'GeoSans', 'NotoSansCJKsc'}.contains(id)) continue;
    final loader = FontLoader(id);
    for (final font in family['fonts'] as List) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}
