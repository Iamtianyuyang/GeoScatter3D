import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/shell_chrome.dart';

import '../test/support/live_workflow.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('手机与平板使用同一套文件和渲染引擎', (tester) async {
    await verifyLiveWorkflow();
    final directory = await Directory.systemTemp.createTemp('gs3d-view-');
    final source = File('${directory.path}/实测点云.csv');
    await source.writeAsString(surveyCsv());
    final docs = LocalDocuments()..source = source.path;
    final engine = await Gs3dEngine.createForPlatform(width: 640, height: 480);
    final service = GeoScatter3dService(engine: engine, documents: docs);
    final theme = AppThemeController();
    addTearDown(() async {
      await requestQuit(engine, '${directory.path}/control.json');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      service.dispose();
      await tester.pump(const Duration(milliseconds: 400));
      engine.dispose();
      theme.dispose();
      await directory.delete(recursive: true);
    });

    await tester.pumpWidget(
      AppThemeScope(
        controller: theme,
        child: ListenableBuilder(
          listenable: theme,
          builder: (context, child) => MaterialApp(
            theme: buildAppTheme(AppTokens.light, Brightness.light),
            darkTheme: buildAppTheme(AppTokens.dark, Brightness.dark),
            themeMode: theme.mode,
            home: child,
          ),
          child: MainShell(service: service),
        ),
      ),
    );

    Future<void> until(bool Function() done, String reason) async {
      for (var i = 0; i < 180 && !done() && service.error == null; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(service.error, isNull);
      expect(done(), isTrue, reason: reason);
    }

    Finder key(String value) => find.byKey(ValueKey(value));
    Future<void> tap(String value) async {
      final finder = key(value);
      await tester.ensureVisible(finder);
      await tester.pump(const Duration(milliseconds: 180));
      expect(finder.hitTestable(), findsOneWidget, reason: '$value 不能被浮层遮挡');
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await until(
      () => service.ready && (service.frame != null || service.zeroCopyPresent),
      '未能呈现原生视口',
    );
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final viewport = tester.getSize(key('center_viewport_panel'));
    final nav = key('rail_data').evaluate().isNotEmpty ? 'rail' : 'nav';
    debugPrint(
      'GS3D_DEVICE ${size.width}x${size.height} $nav viewport=${viewport.width}x${viewport.height} ${service.renderPath} ${service.gpuName}',
    );
    expect(service.sourcePointCount, greaterThan(0));
    Map render() => service.invoke('diagnostics.get').state['render'] as Map;
    expect(render()['colormap_index'], 9);
    final mist = List<num>.from(render()['background'] as List);
    expect(mist, hasLength(4));
    expect(mist.take(3).map((c) => (c * 255).round()), [241, 243, 247]);
    expect(mist.last, 1);
    for (final brightness in [Brightness.dark, Brightness.light]) {
      await tap('theme_mode_toggle');
      await until(
        () => Theme.of(tester.element(key('top_bar'))).brightness == brightness,
        '外观切换后控件明暗未生效',
      );
      expect(render()['background'], mist);
    }
    await tester.drag(key('viewport_gestures'), const Offset(32, 22));
    await tester.pump(const Duration(milliseconds: 500));
    await tap('camera_reset');
    await tap('open_document');
    await until(
      () => service.ready && service.sourcePointCount == 49,
      '本地文件打开失败',
    );
    expect(service.datasetLabel, '实测点云.csv');
    await tester.pump(const Duration(seconds: 1));
    await tap('${nav}_appearance');
    void checkLegend({required bool shown, required bool enabled}) {
      expect(key('viewport_legend'), shown ? findsOneWidget : findsNothing);
      if (nav != 'nav') return;
      final control = tester.widget<ToolButton>(key('toggle_status_strip'));
      expect(control.selected, shown);
      expect(control.onPressed != null, enabled);
    }

    checkLegend(shown: nav != 'nav', enabled: false);
    await tap('segment_属性值');
    expect(render()['color_source'], 1);
    expect(render()['color_min'], 41);
    expect(render()['color_max'], 59);
    final range = key(nav == 'nav' ? 'panel_color_limits' : 'viewport_legend');
    expect(range, findsOneWidget);
    for (final value in ['41', '59']) {
      expect(
        find.descendant(
          of: range,
          matching: find.textContaining(value, findRichText: true),
        ),
        findsOneWidget,
      );
    }
    await tap('swatch_toggle');
    await tap('swatch_option_3');
    expect(render()['colormap_index'], 3);
    expect(service.invoke('camera.gizmo_axis', {'axis': 4}).ok, isTrue);
    await tester.pump(const Duration(milliseconds: 350));
    // 打开控制区前后，触点都要穿过图框变换回到同一个原始坐标。
    Future<void> pickCenter() async {
      final previous = service.pickMarkerSerial;
      await tester.tapAt(tester.getCenter(key('viewport_gestures')));
      await tester.pump(const Duration(milliseconds: 300));
      // 重新命中必须生成新事件，避免复用上次残留的坐标。
      expect(service.pickMarkerSerial, previous + 1);
      expect(service.pickMarker, isNotNull);
      expect(service.pickedPoint?.hit, isTrue);
      expect(service.pickedPoint?.value, 50);
      expect(service.pickedPoint?.x, worldX);
      expect(service.pickedPoint?.y, worldY);
      expect(service.pickedPoint?.z, worldZ);
    }

    await pickCenter();
    await tap('inspector_close');
    await tester.pump(const Duration(milliseconds: 350));
    await pickCenter();
    checkLegend(shown: true, enabled: true);
    if (nav == 'nav') {
      await tap('toggle_status_strip');
      checkLegend(shown: false, enabled: true);
      await tap('toggle_status_strip');
      checkLegend(shown: true, enabled: true);
    }
    await tap('pick_details');
    checkLegend(shown: nav != 'nav', enabled: false);
    expect(key('inspector_panel'), findsOneWidget);
    if (key('region_toggle').evaluate().isNotEmpty) {
      await tap('region_toggle');
    }
    for (final field in ['min X', 'max X', 'min Y', 'max Y']) {
      expect(
        tester.getSize(key('region_$field')).height,
        greaterThanOrEqualTo(48),
      );
    }
    await tap('btn_统计该区域');
    await until(() => service.ready && service.regionStats != null, '区域统计未完成');
    expect(service.regionStats?.count, 49);
    final report = File('${directory.path}/区间读数.csv');
    docs.target = report.path;
    await tap('btn_导出分析 CSV');
    await until(() => service.ready && report.existsSync(), '分析结果无法保存');
    final records = await report.readAsLines();
    expect(records, hasLength(3));
    final selected = records[1].split(',');
    expect(selected[1], worldX.toString());
    expect(double.parse(selected[2]), worldY);
    expect(double.parse(selected[3]), worldZ);
    expect(double.parse(selected[4]), 50);
    final region = records[2].split(',');
    expect(selected.first, 'point');
    expect(region.first, 'region');
    expect(region.sublist(5, 13).map(double.parse), [
      worldX - 3,
      worldX + 3,
      worldY - 3,
      worldY + 3,
      49,
      41,
      59,
      50,
    ]);
    expect(
      region.skip(14).map(int.parse).fold<int>(0, (sum, n) => sum + n),
      49,
    );
    await tester.pump(const Duration(seconds: 5));
    await tap('inspector_close');
    await tap('${nav}_data');
    for (final format in ['CSV', 'PLY']) {
      final target = File('${directory.path}/读数.${format.toLowerCase()}');
      docs.target = target.path;
      await tap('btn_导出 $format');
      await until(() => service.ready && target.existsSync(), '未能导出 $format');
      final lines = await target.readAsLines();
      final csv = format == 'CSV';
      final header = csv ? 1 : 8;
      expect(lines, hasLength(header + 49));
      expect(lines[header - 1], csv ? 'x,y,z,value' : 'end_header');
      // 点云文件必须保留所有原始坐标和属性，不受当前色表与选点影响。
      final expected = {
        for (var dx = -3; dx <= 3; dx++)
          for (var dy = -3; dy <= 3; dy++)
            (
              worldX + dx,
              worldY + dy,
              worldZ + dx / 2,
              (50 + dx * 2 + dy).toDouble(),
            ),
      };
      for (final line in lines.skip(header)) {
        final fields = line.split(csv ? ',' : ' ').map(double.parse).toList();
        expect(fields, hasLength(4));
        expect(
          expected.remove((fields[0], fields[1], fields[2], fields[3])),
          isTrue,
          reason: '$format 坐标或属性不符 $line',
        );
      }
      expect(expected, isEmpty);
    }
    await tap('inspector_close');
    expect(tester.takeException(), isNull);
    debugPrint(
      'GS3D_FLOW_OK $nav ${service.sourcePointCount} theme=both range=41..59 picks=2 legend=checked fields=48dp rows=49x2',
    );
    await _verifyLargeSurvey(directory, docs, service);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _verifyLargeSurvey(
  Directory directory,
  LocalDocuments docs,
  GeoScatter3dService service,
) async {
  // 奇数列使视口正中恰好有一个样点，末行不满可检查尾块是否丢失。
  const count = 100000;
  const width = 399;
  const midX = width ~/ 2;
  const midY = (count - 1) ~/ width ~/ 2;
  const center = midY * width + midX;
  const header = 'x,y,z,value';
  final source = File('${directory.path}/十万点.csv');
  final target = File('${directory.path}/十万点导出.csv');
  final csv = StringBuffer()..writeln(header);
  for (var i = 0; i < count; ++i) {
    final dx = i % width - midX;
    final dy = i ~/ width - midY;
    csv.writeln(
      '${(worldX + dx).toStringAsFixed(6)},${(worldY + dy).toStringAsFixed(6)},${worldZ + dx / 2},$i',
    );
  }
  await source.writeAsString(csv.toString());
  csv.clear();
  // 数据区超过 4 MiB 才进入分块规划，导出超过 65536 点才启用多槽写出。
  final bytes = source.lengthSync();
  expect(bytes - header.length - 1, greaterThan(4 * 1024 * 1024));
  docs.source = source.path;
  final loaded = await service.openDocument();
  expect(loaded?.ok, isTrue, reason: loaded?.message);
  expect(service.sourcePointCount, count);
  expect(service.pickedPoint, isNull);
  expect(service.regionStats, isNull);

  expect(service.invoke('camera.gizmo_axis', {'axis': 4}).ok, isTrue);
  final viewport = service.invoke('diagnostics.get').state['viewport'] as Map;
  final pick = service.invoke('pick.point', {
    'x': (viewport['width'] as num) / 2,
    'y': (viewport['height'] as num) / 2,
  });
  expect(pick.ok, isTrue, reason: pick.message);
  expect(pick.state['point'], [worldX, worldY, worldZ, center]);
  await service.measureRegion(
    minX: worldX - 1,
    maxX: worldX + 1,
    minY: worldY - 1,
    maxY: worldY + 1,
  );
  final stats = service.regionStats!;
  expect(stats.count, 9);
  expect(stats.min, center - width - 1);
  expect(stats.max, center + width + 1);
  expect(stats.mean, center);
  expect(stats.histogram.reduce((a, b) => a + b), 9);

  docs.target = target.path;
  final saved = await service.exportDocument('csv');
  expect(saved?.ok, isTrue, reason: saved?.message);
  // 属性就是行序号，流式校验全部行的顺序及每个导出块两端的原始坐标。
  final lines = target
      .openRead()
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  var index = -1;
  await for (final line in lines) {
    if (index == -1) {
      expect(line, header);
    } else {
      final value = double.parse(line.substring(line.lastIndexOf(',') + 1));
      if (value != index) fail('十万点导出顺序不符，第 $index 点属性为 $value');
      if (index % 8192 == 0 || (index + 1) % 8192 == 0 || index == count - 1) {
        final dx = index % width - midX;
        expect(line.split(',').map(double.parse), [
          worldX + dx,
          worldY + (index ~/ width - midY),
          worldZ + dx / 2,
          index,
        ]);
      }
    }
    ++index;
  }
  expect(index, count);
  debugPrint(
    'GS3D_FLOW_100K_OK bytes=$bytes picked=$center region=9 rows=$index',
  );
}
