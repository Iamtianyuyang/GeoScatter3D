import 'dart:io';

import 'package:flutter/services.dart'
    show FontLoader, rootBundle, ByteData, Uint8List;

/// 把产品真实字体注册进测试字体管理器。
///
/// `flutter test` 默认把**所有**字形渲染成 1em 方块（Ahem）：
/// 实测 `'i'×10` 与 `'M'×10` 同为 20.0px（ratio 1.00），连 `'Roboto'` 也一样。
/// 于是任何"文字宽度 / 是否截断"的判断在没注册字体的测试里都是不可信的——
/// 拉丁文被系统性放大 ~2 倍，必然假阳。
///
/// 字体注册只能在 setUp/setUpAll 阶段做，测试体里 await load() 已经晚了。
Future<void> loadAppFonts() async {
  const fonts = <String, String>{
    'NotoSansCJKsc': 'assets/fonts/NotoSansCJKsc-Regular.otf',
    'GeoSans': 'assets/fonts/Roboto-Regular.ttf',
    'MaterialIcons':
        'C:/src/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  };
  for (final entry in fonts.entries) {
    final Future<ByteData> source = entry.value.startsWith('C:/')
        ? File(entry.value).readAsBytes().then(
            (bytes) => ByteData.sublistView(Uint8List.fromList(bytes)),
          )
        : rootBundle.load(entry.value);
    final loader = FontLoader(entry.key)..addFont(source);
    await loader.load();
  }
}
