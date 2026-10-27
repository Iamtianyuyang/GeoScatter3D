import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

import 'support/fake_viewport.dart';
import 'support/native_like.dart';

/// 【临时产物】逐 crop 像素验收的证据流水线（收口前删除本文件）。
///
/// 输出目录：`tmp/design-evidence-v2/round1/`
/// - `<scene>.png`          整屏渲染（含 chrome）
/// - `_bg-<w>x<h>.png`      同场景去掉 chrome 的纯背景（供有效不透明度反解）
/// - `manifest-<scene>.json` 元素清单：key → 我这边的实际盒子（供裁图与 Δ 度量）
///
/// 四条已踩过的坑都在这里处理掉：一个 testWidgets 只拍一张；toImage 必须包在
/// `tester.runAsync` 里；测试 isolate 不加载 app 字体（默认 Ahem 全是豆腐块），
/// 必须用 FontLoader 注册 GeoSans / NotoSansCJKsc / MaterialIcons；
/// RepaintBoundary 要包在 **App 根**上，包在视口上只会拍到点云。
const String outDir =
    'C:/Users/tianyy/code/GeoScatter3D/tmp/design-evidence-v2/round1';

/// 元素清单：显示名 → widget key。截图后逐个量盒子。
const Map<String, String> chromeElements = <String, String>{
  'top_bar': 'top_bar',
  'theme_toggle': 'theme_mode_toggle',
  'diagnostics_toggle': 'toggle_diagnostics',
  'inspector_toggle': 'toggle_inspector',
  'rail': 'workspace_dock',
  'rail_data': 'rail_data',
  'rail_appearance': 'rail_appearance',
  'rail_analysis': 'rail_analysis',
  'context_card': 'dataset_context_card',
  'gizmo': 'axis_gizmo',
  'gizmo_+Z': 'gizmo_axis_4',
  'gizmo_-Z': 'gizmo_axis_5',
  'gizmo_-X': 'gizmo_axis_0',
  'gizmo_+X': 'gizmo_axis_1',
  'gizmo_-Y': 'gizmo_axis_2',
  'gizmo_+Y': 'gizmo_axis_3',
  'fab': 'viewport_fab',
  'fab_reset': 'camera_reset',
  'fab_standard': 'camera_standard_view',
  'fab_diag': 'camera_diagnostics',
  'status_strip': 'status_strip',
  'status_bar': 'telemetry_status_bar',
  'stat_fps': 'stat_FPS',
  'stat_frame': 'stat_帧耗时',
  'stat_points': 'stat_可见点',
  'stat_engine': 'stat_引擎',
  'status_toggle': 'toggle_status_strip',
  'domain_nav': 'domain_nav',
  'nav_data': 'nav_data',
  'nav_analysis': 'nav_analysis',
};

const Map<String, String> panelElements = <String, String>{
  'inspector': 'inspector_panel',
  'insp_eyebrow': 'inspector_eyebrow',
  'insp_title': 'inspector_title',
  'insp_subtitle': 'inspector_subtitle',
  'insp_close': 'inspector_close',
};

const Map<String, String> appearanceElements = <String, String>{
  'sld_point': 'slider_点大小',
  'sld_point_value': 'slider_value_点大小',
  'seg_square': 'segment_方形',
  'seg_circle': 'segment_圆形',
  'seg_diamond': 'segment_菱形',
  'seg_triangle': 'segment_三角',
  'swatch': 'swatch_toggle',
  'swatch_name': 'swatch_name',
  'swatch_index': 'swatch_index',
  'sld_height': 'slider_高程夸张',
  'clip_switch': 'clip_enabled_switch',
  'clip_min': 'clip_field_下界',
  'clip_max': 'clip_field_上界',
  'clip_apply': 'btn_应用',
  'bg_chip_dark': 'background_深场',
  'notice': 'notice_box',
};

const Map<String, String> dataElements = <String, String>{
  'card_source': 'metric_源点数',
  'card_drawn': 'metric_当前绘制点数',
  'row_name': 'row_名称',
  'row_format': 'row_格式',
  'row_lod': 'row_LOD 摘要',
  'path_field': 'path_field',
  'btn_load': 'btn_打开数据',
  'btn_unload': 'btn_卸载',
  'btn_csv': 'btn_导出 CSV',
  'btn_ply': 'btn_导出 PLY',
  'budget_field': 'budget_field',
  'btn_budget': 'btn_应用预算',
};

const Map<String, String> analysisElements = <String, String>{
  'pick_block': 'pick_hit',
  'row_xyz': 'row_X / Y / Z',
  'row_value': 'row_Value',
  'region_minx': 'region_min X',
  'region_maxx': 'region_max X',
  'region_miny': 'region_min Y',
  'region_maxy': 'region_max Y',
  'btn_stats': 'btn_统计该区域',
  'histogram': 'histogram',
  'hud': 'telemetry_hud',
  'hud_fps': 'viewport_metrics',
};

/// 场景表：名称 → (尺寸, 主题, 打开的域, 是否展开诊断, 对应参考图)。
class Scene {
  const Scene(
    this.name,
    this.width,
    this.height,
    this.brightness,
    this.navKey,
    this.diagnostics,
    this.reference,
  );

  final String name;
  final double width;
  final double height;
  final Brightness brightness;

  /// 要点的入口键（rail_* 或 nav_*）；null 表示不展开面板。
  final String? navKey;
  final bool diagnostics;

  /// 参考图文件名（同位比对用）；null = 参考图未画这个态，只走自检标准。
  final String? reference;
}

const List<Scene> scenes = <Scene>[
  Scene(
    '01-wide-dark-appearance',
    1600,
    1000,
    Brightness.dark,
    'rail_appearance',
    false,
    '01_desktop_dark_render.png',
  ),
  Scene(
    '02-wide-light-data',
    1600,
    1000,
    Brightness.light,
    'rail_data',
    false,
    '02_desktop_light_data.png',
  ),
  Scene(
    '03-narrow-dark-analysis',
    860,
    910,
    Brightness.dark,
    'nav_analysis',
    false,
    '03_narrow_dark_analysis.png',
  ),
  Scene(
    '04-phone-light-analysis',
    430,
    932,
    Brightness.light,
    'nav_analysis',
    false,
    '04_android_portrait_light.png',
  ),
  Scene(
    '05-wide-dark-idle',
    1668,
    944,
    Brightness.dark,
    null,
    false,
    '01_desktop_dark_render.png',
  ),
  Scene(
    '06-wide-light-diagnostic',
    1668,
    944,
    Brightness.light,
    null,
    true,
    null,
  ),
  Scene(
    '07-wide-dark-analysis',
    1600,
    1000,
    Brightness.dark,
    'rail_analysis',
    false,
    '01_desktop_dark_render.png',
  ),
  Scene(
    '08-wide-light-appearance',
    1668,
    944,
    Brightness.light,
    'rail_appearance',
    false,
    '02_desktop_light_data.png',
  ),
  Scene(
    '09-narrow-light-data',
    820,
    1180,
    Brightness.light,
    'nav_data',
    false,
    '03_narrow_dark_analysis.png',
  ),
  Scene(
    '10-phone-dark-analysis-collapsed',
    360,
    640,
    Brightness.dark,
    'nav_analysis',
    false,
    '04_android_portrait_light.png',
  ),
];

Future<void> loadFonts() async {
  for (final entry in <String, String>{
    'NotoSansCJKsc': 'assets/fonts/NotoSansCJKsc-Regular.otf',
    'GeoSans': 'assets/fonts/Roboto-Regular.ttf',
    'MaterialIcons':
        'C:/src/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  }.entries) {
    final Future<ByteData> source = entry.value.startsWith('C:/')
        ? File(entry.value).readAsBytes().then(
            (bytes) => ByteData.sublistView(Uint8List.fromList(bytes)),
          )
        : rootBundle.load(entry.value);
    final loader = FontLoader(entry.key)..addFont(source);
    await loader.load();
  }
}

/// 合成点云背景（稿里是合成插画，真引擎画面必然不同：中心区不参与保真比对）。
Future<ui.Image> cloudImage(double w, double h) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final rect = Rect.fromLTWH(0, 0, w, h);
  canvas.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFF0B2A3F),
          Color(0xFF1E5F87),
          Color(0xFF3C2A6E),
        ],
      ).createShader(rect),
  );
  final paint = Paint()..style = PaintingStyle.stroke;
  for (var row = 0; row < 46; row++) {
    final path = Path();
    final y0 = h * (0.40 + row * 0.0125);
    for (var x = 0; x <= w; x += 6) {
      final t = x / w;
      final a = (1 - (t - 0.32).abs() * 3.2).clamp(0.0, 1.0);
      final b = (1 - (t - 0.62).abs() * 3.0).clamp(0.0, 1.0);
      final bump = 90 * a * (1 - a) * 3.6 + 70 * b;
      final y = y0 - bump + 6 * (row / 46);
      if (x == 0) {
        path.moveTo(x.toDouble(), y);
      } else {
        path.lineTo(x.toDouble(), y);
      }
    }
    paint
      ..color = HSLColor.fromAHSL(
        0.75,
        (190 + row * 4.2) % 360,
        0.72,
        0.55,
      ).toColor()
      ..strokeWidth = 1.1;
    canvas.drawPath(path, paint);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(w.round(), h.round());
  picture.dispose();
  return image;
}

Future<void> shoot(
  WidgetTester tester,
  Scene scene, {
  bool chromeOnlyBackground = false,
}) async {
  // 注意：字体注册只能在 setUp/setUpAll 阶段做——测试体里 await FontLoader.load()
  // 需要真实事件循环，会永不返回。
  tester.view.physicalSize = Size(scene.width, scene.height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // toImage 在测试的假异步区里永不返回（与 RenderRepaintBoundary.toImage 同一坑），
  // 必须包 runAsync。
  late final ui.Image cloud;
  await tester.runAsync(() async {
    cloud = await cloudImage(scene.width, scene.height);
  });
  addTearDown(cloud.dispose);
  final controller = AppThemeController(
    mode: scene.brightness == Brightness.dark
        ? ThemeMode.dark
        : ThemeMode.light,
  );
  addTearDown(controller.dispose);
  final service = FakeViewport(handler: nativeLike)..frameImage = cloud;
  addTearDown(service.dispose);

  if (chromeOnlyBackground) {
    // 纯背景：给「有效不透明度」逐像素反解当基准（同场景、同尺寸、无 chrome）。
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: MediaQuery(
          data: MediaQueryData(size: Size(scene.width, scene.height)),
          child: RawImage(image: cloud, fit: BoxFit.fill),
        ),
      ),
    );
  } else {
    await tester.pumpWidget(
      AppThemeScope(
        controller: controller,
        child: MaterialApp(
          theme: buildAppTheme(AppTokens.light, Brightness.light),
          darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
          themeMode: controller.mode,
          home: RepaintBoundary(
            key: const ValueKey('shot'),
            child: MainShell(service: service),
          ),
        ),
      ),
    );
  }
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 24));
  }

  // ignore: avoid_print
  print('STAGE ${scene.name} after-pump');
  if (!chromeOnlyBackground) {
    if (scene.navKey != null) {
      await tester.tap(find.byKey(ValueKey(scene.navKey!)));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 24));
      }
    }
    if (scene.diagnostics) {
      await tester.tap(find.byKey(const ValueKey('toggle_diagnostics')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 24));
      }
    }
    // 分析域要有真实内容：一次命中拾取 + 一次区域统计。
    if (scene.navKey == 'rail_analysis' || scene.navKey == 'nav_analysis') {
      service.pickAt(
        Offset(scene.width * 0.44, scene.height * 0.46),
        pixelRatio: 1,
      );
      service.measureRegion(minX: -50, maxX: 50, minY: -50, maxY: 50);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 24));
      }
    }
    // ignore: avoid_print
    print('STAGE ${scene.name} after-nav');
    dumpManifest(tester, scene);
  }

  // ignore: avoid_print
  print('STAGE ${scene.name} after-manifest');
  final name = chromeOnlyBackground
      ? '_bg-${scene.width.round()}x${scene.height.round()}.png'
      : '${scene.name}.png';
  // 出图用 matchesGoldenFile + --update-goldens：
  // 手动 boundary.toImage() 包在 runAsync 里，会被 ViewportCanvas 的 Ticker
  // （每帧都排帧）拖住永不返回，实测每条用例卡满 10 分钟超时。
  // ignore: avoid_print
  print('STAGE ${scene.name} before-golden');
  await expectLater(
    find.byKey(const ValueKey('shot')),
    matchesGoldenFile(Uri.file('$outDir/$name')),
  );
}

void dumpManifest(WidgetTester tester, Scene scene) async {
  final groups = <String, Map<String, String>>{
    'chrome': chromeElements,
    'panel': panelElements,
    'appearance': appearanceElements,
    'data': dataElements,
    'analysis': analysisElements,
  };
  final elements = <Map<String, Object?>>[];
  for (final group in groups.entries) {
    for (final element in group.value.entries) {
      final finder = find.byKey(ValueKey(element.value));
      if (finder.evaluate().isEmpty) continue;
      final rect = tester.getRect(finder);
      elements.add(<String, Object?>{
        'group': group.key,
        'name': element.key,
        'key': element.value,
        'rect': <String, double>{
          'l': double.parse(rect.left.toStringAsFixed(1)),
          't': double.parse(rect.top.toStringAsFixed(1)),
          'r': double.parse(rect.right.toStringAsFixed(1)),
          'b': double.parse(rect.bottom.toStringAsFixed(1)),
        },
      });
    }
  }
  final manifest = <String, Object?>{
    'scene': scene.name,
    'size': <num>[scene.width, scene.height],
    'theme': scene.brightness == Brightness.dark ? 'dark' : 'light',
    'reference': scene.reference,
    'elementCount': elements.length,
    'elements': elements,
  };
  // 同步写：假异步区里 await 文件 IO 同样要等真实事件循环。
  File(
    '$outDir/manifest-${scene.name}.json',
  ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(manifest));
  // ignore: avoid_print
  print('MANIFEST ${scene.name} elements=${elements.length}');
}

void main() {
  setUpAll(() async {
    await Directory(outDir).create(recursive: true);
    await loadFonts();
  });

  for (final scene in scenes) {
    testWidgets('capture ${scene.name}', (tester) async {
      await shoot(tester, scene);
    });
  }

  // 纯背景（每种尺寸一张）：用于有效不透明度的精确反解。
  for (final size in const <List<double>>[
    [1600, 1000],
    [1668, 944],
    [860, 910],
    [430, 932],
    [820, 1180],
    [360, 640],
  ]) {
    testWidgets('capture bg ${size[0].round()}x${size[1].round()}', (
      tester,
    ) async {
      await shoot(
        tester,
        Scene('bg', size[0], size[1], Brightness.dark, null, false, null),
        chromeOnlyBackground: true,
      );
    });
  }
}
