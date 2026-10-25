import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';

void main() {
  _controlPlaneE2E();
  testWidgets('native readback, orbit, reset and resize are valid', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final engine = Gs3dEngine.create(
        width: 256,
        height: 256,
        enableValidation: true,
      );
      try {
        expect(engine.loadSample(), 0, reason: engine.lastError);
        Future<List<int>> pixels() async {
          final image = await engine.renderFrame();
          expect(image, isNotNull);
          try {
            final data = await image!.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return data!.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
          } finally {
            image?.dispose();
          }
        }

        final initial = await pixels();
        engine.cameraInput(rotDx: 80, rotDy: 20);
        expect(listEquals(initial, await pixels()), isFalse);
        engine.resetCamera();
        expect(listEquals(initial, await pixels()), isTrue);
        engine.resize(320, 240);
        expect((await pixels()).length, 320 * 240 * 4);
      } finally {
        engine.dispose();
      }
    });
  }, skip: Platform.environment['GS3D_ENGINE_E2E'] != '1');
  test(
    'large bundle: lod sidecar plus full-resolution tile streaming',
    () async {
      const bundle = '../tmp/bench-bundle-1m';
      final engine = Gs3dEngine.create(
        width: 1280,
        height: 720,
        enableValidation: true,
      );
      addTearDown(engine.dispose);
      expect(engine.loadDataset(bundle), 0, reason: engine.lastError);
      expect(engine.sourcePointCount, 1000000);

      final lod = engine.diagnostics['lod'] as Map<String, dynamic>;
      // 粗尺度：读预处理产出的 lod.gs3dlod（5 个粗化层 + 全量层）。
      expect(lod['tiles_available'], isTrue, reason: 'bundle 带 tiles sidecar');
      expect(lod['tile_count'], greaterThan(0));
      expect(lod['level_count'], greaterThan(1), reason: 'lod.gs3dlod 已生效');

      // 细尺度：连续出帧后应有瓦片驻留并叠加绘制全精度点。
      var resident = 0;
      var tilePoints = 0;
      for (var i = 0; i < 60; i++) {
        engine.requestFrame();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final current = engine.diagnostics['lod'] as Map<String, dynamic>;
        resident = (current['tile_resident'] as num?)?.toInt() ?? 0;
        tilePoints = (current['tile_drawn_points'] as num?)?.toInt() ?? 0;
        if (resident > 0 && tilePoints > 0) break;
      }
      expect(resident, greaterThan(0), reason: '瓦片应被读取并上传到 GPU');
      expect(tilePoints, greaterThan(0), reason: '瓦片应参与合成绘制');

      final image = await engine.readFrame();
      expect(image, isNotNull, reason: 'LOD + tile 合成后必须能取到帧');
      image?.dispose();
    },
    skip: Platform.environment['GS3D_ENGINE_E2E'] != '1'
        ? '需要 GS3D_ENGINE_E2E=1；先运行 gs3d_bench_bundle 生成 tmp/bench-bundle-1m'
        : false,
  );
  test(
    'native engine loads sample and reports diagnostics',
    () {
      final engine = Gs3dEngine.create(
        width: 256,
        height: 256,
        enableValidation: true,
      );
      addTearDown(engine.dispose);
      expect(engine.isDisposed, isFalse);
      expect(engine.loadSample(), 0, reason: engine.lastError);
      expect(engine.pointCount, 10000);
      expect(engine.diagnostics, isNotEmpty);
      engine.dispose();
      expect(engine.isDisposed, isTrue);
    },
    skip: Platform.environment['GS3D_ENGINE_E2E'] != '1'
        ? '需要 GS3D_ENGINE_E2E=1 及已部署的原生 Vulkan 库'
        : false,
  );
}

/// 控制面 E2E：agent/MCP 通路的最小闭环证明。
///
/// MCP facade 只是 stdio 到本 TCP 通道的转发器，所以这里验证更底层的契约：
/// 引擎能开控制面 → 端点可发现 → `actions.list` 与 `actions.invoke` 在
/// 127.0.0.1 上真正可用 → 动作确实驱动了渲染内核（相机复位不报错）。
void _controlPlaneE2E() {
  testWidgets('control plane exposes actions over 127.0.0.1 TCP', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final endpointFile = File(
        '${Directory.systemTemp.path}/gs3d-control-e2e.json',
      );
      if (endpointFile.existsSync()) endpointFile.deleteSync();
      final engine = Gs3dEngine.create(width: 256, height: 256);
      Socket? socket;
      try {
        expect(engine.loadSample(), 0, reason: engine.lastError);

        final started = engine.controlStart(
          port: 0,
          endpointPath: endpointFile.path,
        );
        expect(started['enabled'], isTrue, reason: '$started');
        final port = started['endpoint']['port'] as int;
        expect(port, greaterThan(0));
        expect(started['endpoint']['transport'], 'tcp-jsonrpc');
        expect(started['endpoint']['pid'], isPositive);

        // 端点文件必须写出来，CLI / MCP facade 靠它发现端口。
        expect(endpointFile.existsSync(), isTrue);
        final onDisk = endpointFile.readAsStringSync();
        expect(onDisk, contains('"port":$port'));

        socket = await Socket.connect('127.0.0.1', port);
        final lines = socket
            .cast<List<int>>()
            .transform(const Utf8Decoder())
            .transform(const LineSplitter());
        final incoming = StreamIterator<String>(lines);

        Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
          socket!.write('${jsonEncode(request)}\n');
          await socket.flush();
          expect(await incoming.moveNext(), isTrue);
          return jsonDecode(incoming.current) as Map<String, dynamic>;
        }

        final listed = await call({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'actions.list',
        });
        final actions = listed['result']['actions'] as List;
        final names = actions
            .map((a) => (a as Map)['name'] as String)
            .toSet();
        expect(names, containsAll(['camera.input', 'camera.reset']));

        final described = await call({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'actions.describe',
          'params': {'action': 'camera.reset'},
        });
        expect(described['result']['action']['name'], 'camera.reset');
        expect(
          described['result']['action']['params_schema'],
          isA<Map<String, dynamic>>(),
        );

        final invoked = await call({
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'actions.invoke',
          'params': {'action': 'camera.reset'},
        });
        expect(invoked['result']['ok'], isTrue, reason: '$invoked');

        final unknown = await call({
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'actions.invoke',
          'params': {'action': 'camera.ghost'},
        });
        expect(unknown['result']['ok'], isFalse);
        expect(unknown['result']['code'], 'unknown_action');

        engine.controlStop();
        expect(engine.controlEndpoint()['enabled'], isFalse);
        expect(endpointFile.existsSync(), isFalse);
      } finally {
        await socket?.close();
        engine.dispose();
        if (endpointFile.existsSync()) endpointFile.deleteSync();
      }
    });
  }, skip: Platform.environment['GS3D_ENGINE_E2E'] != '1');
}
