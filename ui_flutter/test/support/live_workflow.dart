import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/documents.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';
import 'package:ui_flutter/src/ffi/present_surface.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';

/// 只替换系统选取器，读取、解析、渲染、查询与保存均执行发布版动作。
class LocalDocuments extends WorkbenchDocuments {
  String? source;
  String? target;
  Completer<String?>? pending;
  final released = <String>[];

  @override
  Future<String?> pick({required bool folder}) async {
    if (pending != null) return pending!.future;
    return source;
  }

  @override
  Future<void> release(String path) async {
    released.add(path);
  }

  @override
  Future<ActionOutcome?> export(
    String format,
    String label,
    SavePoints write,
  ) async {
    final path = target;
    return path == null ? null : write(path);
  }
}

const worldX = 12345678.125;
const worldY = 6543210.625;
const worldZ = 720.375;

/// 使用带 BOM 的乱序表头，整数部分大于 float 的精确小数范围。
String surveyCsv() {
  final lines = StringBuffer('\ufeffvalue,x,Height,y\r\n');
  for (var dx = -3; dx <= 3; dx++) {
    for (var dy = -3; dy <= 3; dy++) {
      lines.writeln(
        '${50 + dx * 2 + dy},${worldX + dx},${worldZ + dx / 2},${worldY + dy}',
      );
    }
  }
  return lines.toString();
}

Future<void> verifyLiveWorkflow() async {
  final root = await Directory.systemTemp.createTemp('gs3d-flow-');
  final documents = LocalDocuments();
  final engine = await Gs3dEngine.createForPlatform(width: 320, height: 240);
  final service = GeoScatter3dService(
    engine: engine,
    documents: documents,
    presentBinder: const UnsupportedPresentSurfaceBinder(),
  );
  try {
    await service.initialize();
    expect(service.ready, isTrue, reason: service.error);
    documents.pending = Completer<String?>();
    final first = service.openDocument();
    expect(service.activeOperation, isNotNull);
    expect((await service.openDocument())!.ok, isFalse);
    documents.pending!.complete(null);
    expect(await first, isNull);
    expect(service.ready, isTrue);
    documents.pending = null;

    final source = File('${root.path}/河谷 01.csv');
    await source.writeAsString(surveyCsv());
    documents.source = source.path;
    final loaded = await service.openDocument();
    expect(loaded?.ok, isTrue, reason: loaded?.message ?? engine.lastError);
    expect(service.datasetLabel, '河谷 01.csv');
    expect(service.sourcePointCount, 49);
    expect(root.listSync(), hasLength(1));
    expect(service.invoke('camera.gizmo_axis', {'axis': 4}).ok, isTrue);
    expect(service.invoke('render.set_point_size', {'size': 5.0}).ok, isTrue);

    Future<List<int>> pixels() async {
      final image = await engine.renderFrame();
      expect(image, isNotNull, reason: engine.lastError);
      try {
        final bytes = await image!.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        return bytes!.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
      } finally {
        image?.dispose();
      }
    }

    final before = await pixels();
    final changed = service.invoke('render.set_colormap_index', {'index': 3});
    expect(changed.ok, isTrue);
    expect(changed.state['colormap_index'], 3);
    final after = await pixels();
    expect(listEquals(after, before), isFalse, reason: '调色必须改变 GPU 输出');
    service.pickAt(const ui.Offset(160, 120), pixelRatio: 2.75);
    final hit = service.pickedPoint;
    expect(hit?.hit, isTrue, reason: hit?.failedMessage ?? engine.lastError);
    expect(hit?.x, worldX);
    expect(hit?.y, worldY);
    expect(hit?.z, worldZ);
    expect(hit?.value, 50);
    await service.measureRegion(
      minX: worldX - 1,
      maxX: worldX + 1,
      minY: worldY - 1,
      maxY: worldY + 1,
    );
    final stats = service.regionStats!;
    expect(stats.count, 9);
    expect(stats.mean, 50);
    expect(stats.min, 47);
    expect(stats.max, 53);
    expect(stats.histogram.reduce((a, b) => a + b), 9);

    final malformed = File('${root.path}/坏数据.dat');
    await malformed.writeAsString('x y z value\n1 2 3 4\n0 nan 9 4\n');
    documents.source = malformed.path;
    final rejected = await service.openDocument();
    expect(rejected?.ok, isFalse, reason: '有损坏的数据行必须拒绝加载');
    expect(service.datasetLabel, '河谷 01.csv');
    expect(service.sourcePointCount, 49);
    expect(service.pickedPoint?.x, worldX);
    expect(documents.released, contains(malformed.path));
    expect(listEquals(await pixels(), after), isTrue);
    expect(await service.exportDocument('csv'), isNull);
    documents.target = source.path;
    expect((await service.exportDocument('csv'))!.ok, isFalse);
    expect((await service.exportAnalysis())!.ok, isFalse);
    expect(await source.readAsBytes(), utf8.encode(surveyCsv()));

    final report = File('${root.path}/分析 记录.csv');
    documents.target = report.path;
    await report.writeAsString('old');
    expect((await service.exportAnalysis())!.ok, isTrue);
    final records = await report.readAsLines();
    expect(records, hasLength(3));
    final names = records.first.split(',');
    final selected = Map.fromIterables(names, records[1].split(','));
    final summary = Map.fromIterables(names, records[2].split(','));
    expect(selected['record'], 'point');
    expect(double.parse(selected['x']!), worldX);
    expect(double.parse(selected['y']!), worldY);
    expect(double.parse(selected['z']!), worldZ);
    expect(summary['record'], 'region');
    expect(summary['count'], '9');
    expect(double.parse(summary['min_x']!), worldX - 1);
    expect(double.parse(summary['mean']!), 50);
    expect(root.listSync().whereType<Directory>(), isEmpty);

    for (final format in ['csv', 'ply']) {
      final file = File('${root.path}/分析结果.$format');
      await file.writeAsString('old data');
      documents.target = file.path;
      final exported = await service.exportDocument(format);
      expect(
        exported?.ok,
        isTrue,
        reason: exported?.message ?? engine.lastError,
      );
      final rows = await file.readAsLines();
      final csv = format == 'csv';
      expect(rows.first, csv ? 'x,y,z,value' : 'ply');
      if (!csv) {
        expect(rows, contains('element vertex 49'));
        expect(rows, contains('property double x'));
      }
      final points = rows.skip(csv ? 1 : rows.indexOf('end_header') + 1);
      expect(points, hasLength(49));
      expect(points.elementAt(24).split(csv ? ',' : ' ').map(double.parse), [
        worldX,
        worldY,
        worldZ,
        50,
      ]);
    }

    expect(service.pickMarker, isNotNull);
    expect(
      service.invoke('render.set_colormap_index', {'index': 2}).ok,
      isTrue,
    );
    expect(service.pickMarker, isNotNull);
    expect(service.invoke('camera.gizmo_axis', {'axis': 4}).ok, isTrue);
    expect(service.pickMarker, isNull);
    expect(service.pickedPoint?.x, worldX);
    service.pickAt(const ui.Offset(160, 120), pixelRatio: 1);
    expect(service.pickMarker, isNotNull);
    service.requestSize(const ui.Size(480, 320));
    expect(service.pickMarker, isNull);
    expect(service.pickedPoint?.x, worldX);
    final version = service.sceneVersion;
    expect(service.invoke('dataset.unload').ok, isTrue);
    expect(service.sceneVersion, greaterThan(version));
    expect(service.sourcePointCount, 0);
    expect(service.regionStats, isNull);
    expect(service.pickedPoint, isNull);
    expect((await service.exportAnalysis())!.ok, isFalse);
    expect(documents.released, contains(source.path));
    documents.source = '${root.path}/分析结果.csv';
    expect((await service.openDocument())!.ok, isTrue);
    expect(service.sourcePointCount, 49);
    expect(service.ready, isTrue);
  } finally {
    service.dispose();
    engine.dispose();
    await root.delete(recursive: true);
  }
}

Future<void> requestQuit(Gs3dEngine engine, String endpointFile) async {
  final status = engine.controlStart(endpointPath: endpointFile);
  final port = (status['endpoint'] as Map)['port'] as int;
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    socket.writeln(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'quit'}));
    await socket.flush();
    final response = await socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 8));
    expect(jsonDecode(response)['id'], 1);
    expect(engine.controlQuitRequested, isTrue);
  } finally {
    socket.destroy();
    engine.controlStop();
  }
}
