import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';

/// 清单第 4 项的常驻判据：数据集文件名提取。
///
/// 复现过程记在 `audit_repro_surface_label_test.dart`（那条走的是
/// `datasetLabel` 的完整链路）；这里只测纯函数本体，把**边界**逐条钉死，
/// 因为出过的错正是"看起来能编译、能跑，实则每个输入都返回整条路径"。
void main() {
  group('GeoScatter3dService.baseName', () {
    const cases = <(String, String)>[
      // 两种分隔符各自独立成立
      (r'C:\data\demo.gs3d', 'demo.gs3d'),
      ('/var/data/demo.gs3d', 'demo.gs3d'),
      // Windows 允许混用分隔符，不能只认一种
      (r'C:\data/mixed\demo.gs3d', 'demo.gs3d'),
      // 非 ASCII 与空格
      (r'D:\混合\中文 目录\样本.gs3d', '样本.gs3d'),
      ('/home/用户/我的 数据.gs3d', '我的 数据.gs3d'),
      // UNC：共享名不是文件名
      (r'\\file-server\share\out\demo.gs3d', 'demo.gs3d'),
      // 多个点号与后缀
      ('/a/b/report.final.v2.gs3d', 'report.final.v2.gs3d'),
      // 没有分隔符：本身就是名字
      ('demo.gs3d', 'demo.gs3d'),
      ('', ''),
    ];

    for (final (path, want) in cases) {
      test('[$path] -> [$want]', () {
        expect(GeoScatter3dService.baseName(path), want);
      });
    }

    test('结果里不得残留任何分隔符或盘符冒号（标签宽度是可预期的前提）', () {
      for (final (path, _) in cases.where((c) => c.$1.isNotEmpty)) {
        final name = GeoScatter3dService.baseName(path);
        expect(
          name.contains('\\') || name.contains('/'),
          isFalse,
          reason: '$path 解析出 "$name"，仍含分隔符 → 界面会被整条路径撑爆',
        );
        expect(
          name.contains(':'),
          isFalse,
          reason: '$path 解析出 "$name"，仍含盘符冒号',
        );
      }
    });

    test('尾部分隔符取上一段目录名，而不是回退成整条路径', () {
      expect(GeoScatter3dService.baseName(r'C:\data\subdir\'), 'subdir');
      expect(GeoScatter3dService.baseName('/var/data/'), 'data');
      expect(GeoScatter3dService.baseName(r'D:\a\b\\'), 'b');
    });

    test('根路径这类无文件名可取的输入，行为明确且写死在此', () {
      // 只剩分隔符/盘符时没有任何"名字"可返回；此时保留原样比返回空串更好判断。
      expect(GeoScatter3dService.baseName('/'), '/');
      expect(GeoScatter3dService.baseName(r'C:\'), 'C:');
    });
  });
}
