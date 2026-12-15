import 'dart:convert';
import 'dart:io';

/// 各测试可并行独立运行。清单与 Widget 树的对应关系由运行时枚举测试校验。
Map<String, Object?> loadControls() =>
    jsonDecode(File('test/fixtures/controls.json').readAsStringSync())
        as Map<String, Object?>;
