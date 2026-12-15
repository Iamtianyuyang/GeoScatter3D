import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';

void main() {
  _controlPlaneE2E();
  _mcpFacadeE2E();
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

        int renderedFrames() =>
            (engine.diagnostics['viewport'] as Map)['frames_rendered'] as int;
        final initial = await pixels();
        final beforeOrbit = renderedFrames();
        expect(beforeOrbit, greaterThan(0));
        engine.cameraInput(rotDx: 80, rotDy: 20);
        expect(listEquals(initial, await pixels()), isFalse);
        expect(renderedFrames(), greaterThan(beforeOrbit));
        engine.resetCamera();
        expect(listEquals(initial, await pixels()), isTrue);
        engine.resize(320, 240);
        expect((await pixels()).length, 320 * 240 * 4);
        engine.resize(240, 540);
        final autoPortrait = await pixels();
        engine.resetCamera();
        expect(
          listEquals(autoPortrait, await pixels()),
          isTrue,
          reason: '新载入的点云应随视口比例自动取景',
        );
        engine.cameraInput(rotDx: 22, rotDy: 16, scrollY: 1);
        final manual = await pixels();
        engine.resize(540, 240);
        engine.resize(240, 540);
        expect(
          listEquals(manual, await pixels()),
          isTrue,
          reason: '尺寸变化不得重置手动视角',
        );
        expect(listEquals(autoPortrait, manual), isFalse);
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
      // 先放大到整片可见区域都达到全精度阈值，再验证流式调入。
      engine.cameraInput(scrollY: 9);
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
  test('拒绝损坏的 GS3D、过时 LOD 和不连续瓦片，原场景仍能渲染和导出', () async {
    const sourceDir = '../tmp/bench-bundle-1m';
    final temp = await Directory.systemTemp.createTemp('点云-校验-');
    final engine = Gs3dEngine.create(width: 360, height: 240);
    addTearDown(() async {
      engine.dispose();
      await temp.delete(recursive: true);
    });
    expect(engine.loadSample(), 0);
    final folder = await Directory('${temp.path}/场景.gs3d.bundle').create();
    File fixture(String name) => File('$sourceDir/$name');
    File member(String name) => File('${folder.path}/$name');
    Future<void> rejected([String? reason]) async {
      final outcome = await engine.executeBackgroundAction('dataset.load', {
        'path': folder.path,
      });
      expect(outcome['ok'], isFalse, reason: '$outcome');
      if (reason != null) expect(outcome.toString(), contains(reason));
      expect(engine.diagnostics['dataset_kind'], 'sample');
      expect(engine.sourcePointCount, 320 * 320);
    }

    const data = 'source.gs3d';
    final partial = await fixture(data).openRead(0, 108).first;
    await member(data).writeAsBytes(partial);
    await rejected();
    await fixture(data).copy(member(data).path);
    const lod = 'lod.gs3dlod';
    final header = Uint8List.fromList(await fixture(lod).openRead(0, 96).first);
    final bytes = ByteData.sublistView(header);
    bytes.setUint32(8, 1, Endian.little);
    await member(lod).writeAsBytes(header);
    await rejected('v1');
    bytes.setUint32(8, 2, Endian.little);
    bytes.setUint64(24, 1 << 41, Endian.little);
    await member(lod).writeAsBytes(header);
    await rejected('重建');
    await member(lod).delete();
    const index = 'tiles.gs3dtiles.index';
    const tiles = 'tiles.gs3dtiles';
    final records = await fixture(index).readAsBytes();
    await member(index).writeAsBytes(records);
    await rejected('重建');
    await fixture(tiles).copy(member(tiles).path);
    // 索引头 136 字节，每条 80 字节，偏移字段从第 24 字节开始。
    const pos = 136 + 80 + 24;
    final recordsData = ByteData.sublistView(records);
    final offset = recordsData.getUint64(pos, Endian.little);
    recordsData.setUint64(pos, offset + 1, Endian.little);
    await member(index).writeAsBytes(records);
    await rejected('contiguous');
    recordsData.setUint64(pos, offset, Endian.little);
    await member(index).writeAsBytes(records);
    final shortFile = await member(tiles).open(mode: FileMode.append);
    await shortFile.truncate(await shortFile.length() - 1);
    await shortFile.close();
    await rejected('重建');
    final frame = await engine.renderFrame();
    expect(frame, isNotNull, reason: engine.lastError);
    frame?.dispose();
    final backup = File('${temp.path}/完整场景.csv');
    final exported = await engine.executeBackgroundAction('dataset.export', {
      'path': backup.path,
      'format': 'csv',
    });
    expect(exported['ok'], isTrue, reason: '$exported');
    expect(
      await backup
          .openRead()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .length,
      320 * 320 + 1,
    );
  }, skip: Platform.environment['GS3D_ENGINE_E2E'] != '1');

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
      expect(engine.sourcePointCount, 320 * 320);
      expect(engine.diagnostics, isNotEmpty);

      // 清单第 5 项：数据集身份必须在**两份**快照里都成立。
      // C-ABI 快照历史上只发 `ready`，动作快照只发 `has_dataset`；缺一个
      // 就会让 UI 的“未加载”分支永远不生效 —— 这个只有真引擎测得出来，
      // 替身只要“两边都发明键”就永远测不出降级。
      final diag = engine.diagnostics;
      expect(diag['ready'], isTrue);
      expect(diag['has_dataset'], isTrue, reason: 'C-ABI 快照必须同时发 has_dataset');
      expect(
        diag['dataset_kind'],
        'sample',
        reason: 'loadSample() 的身份必须是 sample（而不是“未知”或“文件”）',
      );
      expect(diag['dataset_name'], '', reason: '内置示例是合成数据，没有文件名');

      // 外部通路（MCP / TCP）换成合成数据：kind 必须变成 synthetic，
      // 否则 UI 无法区分“还是那个内置示例”与“已经被外部换掉了”。
      final swapped = engine.executeAction('dataset.load_synthetic', {
        'point_count': 500,
      });
      expect(swapped['ok'], isTrue, reason: '${swapped['message']}');
      expect(engine.diagnostics['dataset_kind'], 'synthetic');
      expect(engine.diagnostics['dataset_name'], '');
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
        final names = actions.map((a) => (a as Map)['name'] as String).toSet();
        // 动作集是「引擎真实能力」的清单：这里断言完整集合，防止某个
        // 注册函数悄悄掉链子（例如提前 return 少注册一族动作）。
        expect(names, {
          'camera.input',
          'camera.reset',
          'camera.look_at',
          'dataset.load',
          'dataset.load_sample',
          'dataset.load_synthetic',
          'dataset.unload',
          'render.set_point_size',
          'render.set_colormap_index',
          'render.set_point_shape',
          'render.set_value_clip',
          'render.set_view_scale',
          'render.set_background',
          'render.set_height_source',
          'render.set_color_source',
          'render.set_height_exaggeration',
          'pick.point',
          'measure.region_stats',
          'camera.gizmo_axis',
          'dataset.set_point_budget',
          'dataset.export',
          'cache.clear',
          'viewport.resize',
          'diagnostics.get',
          'frame.capture_png',
        });

        // task-1 契约：每个动作都要声明真实返回结构，信封字段齐全、
        // state.properties 非空（统一塞 {"type":"object"} 的占位写法不允许复活）。
        for (final actionName in names) {
          final describedAction = await call({
            'jsonrpc': '2.0',
            'id': 20,
            'method': 'actions.describe',
            'params': {'action': actionName},
          });
          final schema =
              (describedAction['result']['action']['result_schema']
                      as Map)['properties']
                  as Map<String, dynamic>;
          expect(
            schema.keys,
            containsAll([
              'ok',
              'code',
              'state',
              'warnings',
              'evidence',
              'error',
            ]),
            reason: '$actionName 的信封 schema 不完整',
          );
          expect(schema['ok']['type'], 'boolean');
          expect(schema['warnings']['type'], 'array');
          final state = schema['state'] as Map<String, dynamic>;
          // 失败信封的 state 是 null，所以声明为 object|null 联合。
          expect(state['type'], ['object', 'null']);
          expect(
            (state['properties'] as Map).keys,
            isNotEmpty,
            reason: '$actionName 的 result.state 没有声明任何字段（占位 schema）',
          );
        }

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

        // 只读状态回读：agent 判断「改完之后到底变成什么」的依据。
        final diagnostics = await call({
          'jsonrpc': '2.0',
          'id': 5,
          'method': 'actions.invoke',
          'params': {'action': 'diagnostics.get'},
        });
        final diagState = diagnostics['result']['state'] as Map;
        // 声明与实现对账：state 实际返回的键必须等于 result_schema 声明的键。
        final diagDeclared = await call({
          'jsonrpc': '2.0',
          'id': 16,
          'method': 'actions.describe',
          'params': {'action': 'diagnostics.get'},
        });
        final declaredStateKeys =
            (((diagDeclared['result']['action']['result_schema']
                            as Map)['properties']
                        as Map)['state']
                    as Map)['properties']
                as Map;
        expect(
          diagState.keys.toSet(),
          declaredStateKeys.keys.toSet(),
          reason: 'diagnostics.get 的实际返回与 result_schema 漂移',
        );
        final declaredCameraKeys =
            ((declaredStateKeys['camera'] as Map)['properties'] as Map).keys
                .toSet();
        expect(
          (diagState['camera'] as Map).keys.toSet(),
          declaredCameraKeys,
          reason: 'camera 子状态的字段与声明漂移',
        );
        expect(diagState['has_dataset'], isTrue);
        expect(diagState['render']['point_size'], isA<num>());
        expect(diagState['camera']['position'], isA<List>());

        // 真实变更 + 回读：ok 必须来自状态不变量，而不是「没抛异常」。
        final sized = await call({
          'jsonrpc': '2.0',
          'id': 6,
          'method': 'actions.invoke',
          'params': {
            'action': 'render.set_point_size',
            'params': {'size': 3.5},
          },
        });
        expect(sized['result']['ok'], isTrue, reason: '$sized');
        final afterSize = await call({
          'jsonrpc': '2.0',
          'id': 7,
          'method': 'actions.invoke',
          'params': {'action': 'diagnostics.get'},
        });
        expect(afterSize['result']['state']['render']['point_size'], 3.5);

        // ── task-4 契约：显示域每一项动作在真引擎上的正/负向语义 ──
        // 界面上每个控件都走这些动作，所以这里的拒绝必须是真的拒绝，
        // 而不是前端夹取出来的"看起来合法"。
        Future<Map<String, dynamic>> invoke(
          String action, [
          Map<String, Object?> params = const {},
        ]) async {
          final reply = await call({
            'jsonrpc': '2.0',
            'id': 60,
            'method': 'actions.invoke',
            'params': {'action': action, 'params': params},
          });
          return reply['result'] as Map<String, dynamic>;
        }

        for (final index in <int>[0, 8]) {
          final mapped = await invoke('render.set_colormap_index', {
            'index': index,
          });
          expect(mapped['ok'], isTrue, reason: '色表 $index 必须可用：$mapped');
          expect(mapped['state']['colormap_index'], index);
          final readBack = await invoke('diagnostics.get');
          expect(
            readBack['state']['render']['colormap_index'],
            index,
            reason: '色表切换要能被诊断读回',
          );
        }

        final zeroSize = await invoke('render.set_point_size', {'size': 0});
        expect(zeroSize['ok'], isFalse, reason: 'size=0 不许被静默接受');
        expect(zeroSize['code'], 'invalid_params');

        final shapeOut = await invoke('render.set_point_shape', {'shape': 9});
        expect(shapeOut['ok'], isFalse, reason: 'shape=9 越界必须被拒：$shapeOut');
        expect(shapeOut['code'], 'invalid_params');
        // 拒绝之后当前形状不能被改动（前端因此可以安全地保留旧值显示）。
        final afterShape = await invoke('diagnostics.get');
        expect(
          afterShape['state']['render']['point_shape'],
          anyOf(0, 1, 2, 3),
          reason: '越界请求之后形状仍是合法值：${afterShape['state']['render']}',
        );

        final shaped = await invoke('render.set_point_shape', {'shape': 2});
        expect(shaped['ok'], isTrue);
        expect(shaped['state']['point_shape'], 2);

        final exaggerated = await invoke('render.set_height_exaggeration', {
          'mult': 2,
        });
        expect(exaggerated['ok'], isTrue);
        expect(exaggerated['state']['height_mult'], 2);
        final badMult = await invoke('render.set_height_exaggeration', {
          'mult': 0,
        });
        expect(badMult['ok'], isFalse, reason: '高程夸张必须 > 0');
        expect(badMult['code'], 'invalid_params');

        // 背景色：原生把 RGBA 原样回读，界面显示"当前背景（原生回读）"。
        final background = await invoke('render.set_background', {
          'r': 0.03,
          'g': 0.07,
          'b': 0.12,
          'a': 1.0,
        });
        expect(background['ok'], isTrue);
        expect(background['state']['background'], <double>[
          0.03,
          0.07,
          0.12,
          1.0,
        ], reason: "背景要能被读回，界面才有资格显示当前值");

        // 数值裁切：bool 参数经 JSON 通道原样到达。
        final clipped = await invoke('render.set_value_clip', {
          'enabled': true,
          'min': 1.0,
          'max': 9.0,
        });
        expect(clipped['ok'], isTrue, reason: '$clipped');
        expect(clipped['state']['value_clip_enabled'], isTrue);
        expect(clipped['state']['value_clip_min'], 1.0);
        expect(clipped['state']['value_clip_max'], 9.0);
        final unclip = await invoke('render.set_value_clip', {
          'enabled': false,
          'min': 1.0,
          'max': 9.0,
        });
        expect(unclip['state']['value_clip_enabled'], isFalse);

        // 导航球：0..5 全部可用，且回读把轴号原样带回来（界面中心字母靠它）。
        for (final axis in <int>[4, 5, 0, 1, 2, 3]) {
          final turned = await invoke('camera.gizmo_axis', {'axis': axis});
          expect(turned['ok'], isTrue, reason: '轴 $axis 必须可达：$turned');
          expect(turned['state']['axis'], axis);
        }
        final badAxis = await invoke('camera.gizmo_axis', {'axis': 6});
        expect(badAxis['ok'], isFalse, reason: '轴 6 越界必须被拒');
        expect(badAxis['code'], 'invalid_params');

        // 新增族：属性源选择 + 拾取 + 缓存 + 导出。
        final heightSource = await call({
          'jsonrpc': '2.0',
          'id': 10,
          'method': 'actions.invoke',
          'params': {
            'action': 'render.set_height_source',
            'params': {'index': 1},
          },
        });
        expect(heightSource['result']['ok'], isTrue, reason: '$heightSource');
        expect(heightSource['result']['state']['height_source'], 1);

        final picked = await call({
          'jsonrpc': '2.0',
          'id': 11,
          'method': 'actions.invoke',
          'params': {
            'action': 'pick.point',
            'params': {'x': 128, 'y': 128, 'tolerance': 40},
          },
        });
        // 未命中是正常结果：ok 表示查询已执行，命中与否看 state.hit。
        expect(picked['result']['ok'], isTrue, reason: '$picked');
        expect(picked['result']['state']['hit'], isA<bool>());
        if (picked['result']['state']['hit'] as bool) {
          expect((picked['result']['state']['point'] as List).length, 4);
        }

        // 区域统计：与 A 组共用 data::compute_region_stats（扫描完整源文件）。
        final stats = await call({
          'jsonrpc': '2.0',
          'id': 14,
          'method': 'actions.invoke',
          'params': {
            'action': 'measure.region_stats',
            'params': {
              'min_x': -1.0e6,
              'max_x': 1.0e6,
              'min_y': -1.0e6,
              'max_y': 1.0e6,
            },
          },
        });
        expect(stats['result']['ok'], isTrue, reason: '$stats');
        final statsState = stats['result']['state'] as Map;
        final statCount = statsState['count'] as int;
        expect(statCount, greaterThan(0));
        expect(
          statsState['min'] as num,
          lessThanOrEqualTo(statsState['max'] as num),
        );
        expect(statsState['mean'] as num, isNotNull);
        expect(statsState['std_dev'] as num, greaterThanOrEqualTo(0));
        final histogram = (statsState['histogram'] as List).cast<int>();
        expect(histogram.length, 5);
        expect(histogram.reduce((a, b) => a + b), statCount);

        // 空区域：查询已执行（ok=true），只是没有点 —— 不是工具故障。
        final emptyStats = await call({
          'jsonrpc': '2.0',
          'id': 15,
          'method': 'actions.invoke',
          'params': {
            'action': 'measure.region_stats',
            'params': {
              'min_x': 1.0e9,
              'max_x': 1.0e9 + 10,
              'min_y': 1.0e9,
              'max_y': 1.0e9 + 10,
            },
          },
        });
        expect(emptyStats['result']['ok'], isTrue, reason: '$emptyStats');
        expect(emptyStats['result']['state']['count'], 0);
        expect(emptyStats['result']['warnings'], isNotEmpty);

        // 新增动作：预置视角（回读提交后的相机位姿）+ 点预算（回读生效值）。
        final beforeGizmo = diagState['camera'] as Map;
        final gizmo = await call({
          'jsonrpc': '2.0',
          'id': 17,
          'method': 'actions.invoke',
          'params': {
            'action': 'camera.gizmo_axis',
            'params': {'axis': 1},
          },
        });
        expect(gizmo['result']['ok'], isTrue, reason: '$gizmo');
        final gizmoState = gizmo['result']['state'] as Map<String, dynamic>;
        expect(gizmoState['axis'], 1);
        // 副作用必须可验证：相机真的动了，且新的位姿被回读出来。
        expect(gizmoState['camera']['position'], isA<List>());
        expect(
          (gizmoState['camera']['position'] as List)
              .map((v) => (v as num).round())
              .toList(),
          isNot(
            (beforeGizmo['position'] as List)
                .map((v) => (v as num).round())
                .toList(),
          ),
          reason: '预置视角没有改变相机位姿',
        );
        // 越界一律拒绝，不夹到最近的合法视角。
        final gizmoBad = await call({
          'jsonrpc': '2.0',
          'id': 18,
          'method': 'actions.invoke',
          'params': {
            'action': 'camera.gizmo_axis',
            'params': {'axis': 9},
          },
        });
        expect(gizmoBad['result']['ok'], isFalse);
        expect(gizmoBad['result']['code'], 'invalid_params');

        final budget = await call({
          'jsonrpc': '2.0',
          'id': 19,
          'method': 'actions.invoke',
          'params': {
            'action': 'dataset.set_point_budget',
            'params': {'max_points': 123456},
          },
        });
        expect(budget['result']['ok'], isTrue, reason: '$budget');
        final budgetState = budget['result']['state'] as Map<String, dynamic>;
        expect(budgetState['budget'], 123456);
        expect(budgetState['automatic_budget'], isFalse);

        final budgetCheck = await call({
          'jsonrpc': '2.0',
          'id': 21,
          'method': 'actions.invoke',
          'params': {'action': 'diagnostics.get'},
        });
        expect(budgetCheck['result']['state']['lod']['budget'], 123456);

        // 回到自动预算，别把状态留在测试设定值上。
        final autoBudget = await call({
          'jsonrpc': '2.0',
          'id': 22,
          'method': 'actions.invoke',
          'params': {
            'action': 'dataset.set_point_budget',
            'params': {'max_points': 0},
          },
        });
        expect(autoBudget['result']['state']['automatic_budget'], isTrue);

        final cleared = await call({
          'jsonrpc': '2.0',
          'id': 12,
          'method': 'actions.invoke',
          'params': {'action': 'cache.clear'},
        });
        expect(cleared['result']['ok'], isTrue, reason: '$cleared');

        final exportPath = '../tmp/gs3d-e2e-export.csv';
        final exported = await call({
          'jsonrpc': '2.0',
          'id': 13,
          'method': 'actions.invoke',
          'params': {
            'action': 'dataset.export',
            'params': {'path': exportPath, 'format': 'csv'},
          },
        });
        expect(exported['result']['ok'], isTrue, reason: '$exported');
        final exportedFile = File(exportPath);
        expect(exportedFile.existsSync(), isTrue);
        expect(exportedFile.lengthSync(), greaterThan(16));
        expect(exportedFile.readAsLinesSync().first, 'x,y,z,value');
        exportedFile.deleteSync();

        // ── task-5 契约：数据域的失败路径与卸载语义（真机） ──
        Future<Map<String, dynamic>> dataInvoke(
          String action, [
          Map<String, Object?> params = const {},
        ]) async {
          final reply = await call({
            'jsonrpc': '2.0',
            'id': 70,
            'method': 'actions.invoke',
            'params': {'action': action, 'params': params},
          });
          return reply['result'] as Map<String, dynamic>;
        }

        // PLY 也在支持列表里，导出要真的落盘。
        final plyPath = '../tmp/gs3d-e2e-export.ply';
        final ply = await dataInvoke('dataset.export', {
          'path': plyPath,
          'format': 'ply',
        });
        expect(ply['ok'], isTrue, reason: '$ply');
        expect(ply['state']['exported'], isTrue);
        final plyFile = File(plyPath);
        expect(plyFile.existsSync(), isTrue);
        // PLY 头：第一行 'ply'，第二行才是 'format ascii 1.0'。
        final plyLines = plyFile.readAsLinesSync();
        expect(plyLines.first, 'ply');
        expect(
          plyLines[1],
          'format ascii 1.0',
          reason: '导出必须是文本 PLY（引擎写的是 ascii 1.0 头）',
        );
        expect(plyLines.length, greaterThan(3));
        plyFile.deleteSync();

        // 不支持的格式必须被拒（界面因此可以放心地只给 csv/ply 两个按钮）。
        final lasPath = '../tmp/gs3d-e2e-export.las';
        final badFormat = await dataInvoke('dataset.export', {
          'path': lasPath,
          'format': 'las',
        });
        expect(badFormat['ok'], isFalse);
        expect(badFormat['code'], 'invalid_params');
        expect(File(lasPath).existsSync(), isFalse);

        // 负预算：非法值明确拒绝，且不能把已生效的预算改掉。
        final budgetBefore = await dataInvoke('diagnostics.get');
        final effectiveBudget = budgetBefore['state']['lod']['budget'];
        final negativeBudget = await dataInvoke('dataset.set_point_budget', {
          'max_points': -1,
        });
        expect(negativeBudget['ok'], isFalse, reason: '$negativeBudget');
        expect(negativeBudget['code'], 'invalid_params');
        final budgetAfter = await dataInvoke('diagnostics.get');
        expect(
          budgetAfter['state']['lod']['budget'],
          effectiveBudget,
          reason: '被拒的请求不许改动引擎状态（自动预算下生效值可能非 0）',
        );

        // ── task-6 契约：pick.point 的三态与坐标空间（真机） ──
        final viewSize = await dataInvoke('diagnostics.get');
        final vw = (viewSize['state']['viewport']['width'] as num).toDouble();
        final vh = (viewSize['state']['viewport']['height'] as num).toDouble();
        expect(vw, greaterThan(0));

        // 画面正中：查询必须成功执行（命中与否都是 ok=true）。
        final center = await dataInvoke('pick.point', {
          'x': vw / 2,
          'y': vh / 2,
          'tolerance': 24,
        });
        expect(center['ok'], isTrue, reason: '$center');
        expect(center['state']['hit'], isA<bool>());
        expect(center['state'].containsKey('point'), isTrue);
        if (center['state']['hit'] == true) {
          expect((center['state']['point'] as List).length, 4);
        }

        // 视口外：是"未命中"，不是错误 —— 界面因此不该弹错。
        final outside = await dataInvoke('pick.point', {
          'x': -100000,
          'y': -100000,
          'tolerance': 4,
        });
        expect(outside['ok'], isTrue, reason: '未命中不该是失败：$outside');
        expect(outside['state']['hit'], isFalse);
        expect(outside['state']['point'], isNull);

        // 非法容差：原生确实拒绝（界面不许把它夹成正数）。
        final badTolerance = await dataInvoke('pick.point', {
          'x': 10,
          'y': 10,
          'tolerance': 0,
        });
        expect(badTolerance['ok'], isFalse, reason: '$badTolerance');
        expect(badTolerance['code'], 'invalid_params');
        expect(badTolerance['error'], contains('tolerance must be positive'));

        // 缺必填坐标或区间倒置时，避免给出貌似可靠的查询结果。
        final missingY = await dataInvoke('pick.point', {'x': 10});
        expect(missingY['ok'], isFalse);
        expect(missingY['code'], 'invalid_params');
        final inverted = await dataInvoke('measure.region_stats', {
          'min_x': 5,
          'max_x': -5,
          'min_y': 0,
          'max_y': 1,
        });
        expect(inverted['ok'], isFalse);
        expect(inverted['code'], 'invalid_params');

        // 合法区间：逐字段回读，字段名与界面显示一一对应。
        final statsReal = await dataInvoke('measure.region_stats', {
          'min_x': -1e9,
          'max_x': 1e9,
          'min_y': -1e9,
          'max_y': 1e9,
        });
        expect(statsReal['ok'], isTrue, reason: '$statsReal');
        final globalStats = statsReal['state'] as Map;
        expect(globalStats['count'], greaterThan(0), reason: '全数据集范围必有计数');
        expect(
          globalStats.keys,
          containsAll(<String>[
            'count',
            'mean',
            'min',
            'max',
            'std_dev',
            'histogram',
            'rect',
          ]),
          reason: '界面逐字段显示这些值，名字不能漂',
        );
        expect((globalStats['histogram'] as List).length, 5, reason: '5 档直方图');
        expect(globalStats['rect'], isA<Map>(), reason: '原生回显矩形，界面优先用它');

        // 不存在的路径：如实报错，界面不能显示"已装载"。
        final bogus = await dataInvoke('dataset.load', {
          'path': 'Z:/definitely/not/here.gs3d',
        });
        expect(bogus['ok'], isFalse, reason: '$bogus');
        expect(bogus['code'], isNot('unknown_action'));
        expect(bogus['message'] ?? bogus['error'], isNotNull);

        // 卸载 → has_dataset 变 false，随后导出必须失败（没有数据集）。
        final unloaded = await dataInvoke('dataset.unload');
        expect(unloaded['ok'], isTrue, reason: '$unloaded');
        final afterUnload = await dataInvoke('diagnostics.get');
        expect(afterUnload['state']['has_dataset'], isFalse);
        expect(
          afterUnload['state']['lod']['source_points'],
          0,
          reason: '卸载后点数读数归零，界面显示的是引擎真值',
        );
        final exportWithoutData = await dataInvoke('dataset.export', {
          'path': '../tmp/gs3d-e2e-none.csv',
          'format': 'csv',
        });
        expect(exportWithoutData['ok'], isFalse, reason: '$exportWithoutData');
        expect(File('../tmp/gs3d-e2e-none.csv').existsSync(), isFalse);

        // 恢复内置示例，后面的抓帧与拾取断言才有数据可用。
        final reloaded = await dataInvoke('dataset.load_sample');
        expect(reloaded['ok'], isTrue, reason: '$reloaded');
        expect(
          (await dataInvoke('diagnostics.get'))['state']['has_dataset'],
          isTrue,
        );

        // 诊断与异步渲染在同一原生队列，用诊断作为屏障，避免固定等待时间。
        engine.requestFrame();
        await invoke('diagnostics.get');
        final idleSequence = engine.frameSequence;
        expect(idleSequence, greaterThan(0));
        for (var i = 0; i < 6; ++i) {
          engine.requestFrame();
          await invoke('diagnostics.get');
        }
        expect(engine.frameSequence, idleSequence, reason: '静止时不应重复发布同一画面');
        await invoke('render.set_colormap_index', {'index': 4});

        // 控制面从引擎 GPU 暂存区读回当前视口，核对尺寸和 PNG 文件头。
        final captured = await call({
          'jsonrpc': '2.0',
          'id': 9,
          'method': 'screenshot',
        });
        final evidence = captured['result'] as Map;
        expect(evidence['format'], 'png');
        expect(engine.frameSequence, idleSequence, reason: '读回不占用前台帧通道');
        engine.requestFrame();
        await invoke('diagnostics.get');
        expect(
          engine.frameSequence,
          greaterThan(idleSequence),
          reason: '同步读回不能让下一次前台请求吞掉调色结果',
        );
        expect(evidence['width'], 256);
        expect(evidence['height'], 256);
        final pngBytes = base64Decode(evidence['data'] as String);
        expect(pngBytes.length, greaterThan(24));
        // PNG 签名 89 50 4E 47 0D 0A 1A 0A
        expect(pngBytes.sublist(0, 8), [
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
        ]);
        // IHDR：宽度与高度为大端 32 位，位于偏移 16/20。
        int readUint32(List<int> b, int offset) =>
            (b[offset] << 24) |
            (b[offset + 1] << 16) |
            (b[offset + 2] << 8) |
            b[offset + 3];
        expect(readUint32(pngBytes, 16), 256);
        expect(readUint32(pngBytes, 20), 256);

        // 非法参数由注册表拒绝并给出 invalid_params（不是静默夹取）。
        final bad = await call({
          'jsonrpc': '2.0',
          'id': 8,
          'method': 'actions.invoke',
          'params': {
            'action': 'render.set_point_shape',
            'params': {'shape': 9},
          },
        });
        expect(bad['result']['ok'], isFalse);
        expect(bad['result']['code'], 'invalid_params');

        expect(engine.controlQuitRequested, isFalse);
        await call({'jsonrpc': '2.0', 'id': 23, 'method': 'quit'});
        expect(engine.controlQuitRequested, isTrue);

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

/// MCP 端到端：真实引擎 + 真实 control plane + 真实 `gs3d_mcp` 子进程。
///
/// 工具查找顺序：已部署进 Runner 的副本（与用例加载的 `gs3d_ffi.dll` 同一份产物）
/// -> 构建树 `tmp/build-win/src/Release/`。
///
/// 注意语义：设置了 `GS3D_ENGINE_E2E=1` 却找不到工具时必须**失败**，不能静默跳过。
/// 旧写法把"没构建 facade"和"MCP 全绿"混成了一个 skip，2026-10-26 目录搬迁后就
/// 出现过 52 通过/1 跳过的假绿（路径写死在旧的 `build-win/src/`）。
void _mcpFacadeE2E() {
  const mcpExeDeployed = 'build/windows/x64/runner/Release/gs3d_mcp.exe';
  const mcpExeBuild = '../tmp/build-win/src/Release/gs3d_mcp.exe';
  final mcpExe = File(
    File(mcpExeDeployed).existsSync() ? mcpExeDeployed : mcpExeBuild,
  ).absolute.path;
  // 与其它引擎用例一致：需要显式 GS3D_ENGINE_E2E=1（真 GPU + 真实 DLL）。
  final requested = Platform.environment['GS3D_ENGINE_E2E'] == '1';

  testWidgets('gs3d_mcp tools/list and tools/call drive the real engine', (
    tester,
  ) async {
    await tester.runAsync(() async {
      expect(
        File(mcpExe).existsSync(),
        isTrue,
        reason:
            'GS3D_ENGINE_E2E=1 但找不到 gs3d_mcp.exe（查过 $mcpExeDeployed 与 '
            '$mcpExeBuild）。请先跑 scripts/build_workbench.ps1 -Platform Windows '
            'Release，这是构建缺失、不是 MCP 失败，因此按报错处理而非跳过。',
      );
      final endpointFile = File(
        '${Directory.systemTemp.path}/gs3d-control-mcp.json',
      );
      if (endpointFile.existsSync()) endpointFile.deleteSync();
      final engine = Gs3dEngine.create(width: 256, height: 256);
      Process? mcp;
      try {
        expect(engine.loadSample(), 0, reason: engine.lastError);
        final started = engine.controlStart(
          port: 0,
          endpointPath: endpointFile.path,
        );
        expect(started['enabled'], isTrue, reason: '$started');

        mcp = await Process.start(mcpExe, ['--endpoint', endpointFile.path]);
        final stdoutLines = mcp.stdout
            .transform(const Utf8Decoder())
            .transform(const LineSplitter());
        final incoming = StreamIterator<String>(stdoutLines);

        Future<Map<String, dynamic>> rpc(Map<String, Object?> request) async {
          mcp!.stdin.write('${jsonEncode(request)}\n');
          await mcp.stdin.flush();
          expect(
            await incoming.moveNext().timeout(const Duration(seconds: 15)),
            isTrue,
            reason: 'gs3d_mcp 未在超时内响应',
          );
          return jsonDecode(incoming.current) as Map<String, dynamic>;
        }

        final init = await rpc({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': {'protocolVersion': '2025-06-18', 'capabilities': {}},
        });
        expect(init['result']['capabilities']['tools'], isNotNull);
        // 支持的版本必须原样回显：客户端据此决定要不要读 structuredContent。
        expect(init['result']['protocolVersion'], '2025-06-18');

        // 另开一条裸 TCP 通道，用来把 tools/list 与 actions.describe 对账。
        final tcp = await Socket.connect(
          '127.0.0.1',
          (started['endpoint']['port'] as int),
        );
        final tcpLines = StreamIterator<String>(
          tcp
              .cast<List<int>>()
              .transform(const Utf8Decoder())
              .transform(const LineSplitter()),
        );
        var tcpId = 100;
        Future<Map<String, dynamic>> tcpCall(Map<String, Object?> req) async {
          tcp.write(jsonEncode(req) + String.fromCharCode(10));
          await tcp.flush();
          await tcpLines.moveNext();
          return jsonDecode(tcpLines.current) as Map<String, dynamic>;
        }

        Future<Map<String, dynamic>> describe(String action) async {
          final res = await tcpCall({
            'jsonrpc': '2.0',
            'id': tcpId++,
            'method': 'actions.describe',
            'params': {'action': action},
          });
          return res['result']['action'] as Map<String, dynamic>;
        }

        // tools/list 必须与引擎 actions.list 完全一致（同源，不许二次翻译）。
        final toolsList = await rpc({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/list',
        });
        final toolNames = (toolsList['result']['tools'] as List)
            .map((t) => (t as Map)['name'] as String)
            .toList();
        expect(toolNames.length, 25, reason: 'tools/list 必须与引擎动作集同源');
        expect(
          toolNames,
          containsAll([
            'camera.input',
            'camera.reset',
            'diagnostics.get',
            'frame.capture_png',
          ]),
        );
        final schema =
            (toolsList['result']['tools'] as List)
                    .cast<Map<String, dynamic>>()
                    .firstWhere(
                      (t) => t['name'] == 'camera.input',
                    )['inputSchema']
                as Map<String, dynamic>;
        expect(
          (schema['properties'] as Map<String, dynamic>).keys,
          containsAll(['rotDx', 'rotDy', 'panDx', 'panDy', 'scrollY']),
        );

        // 一致性不是靠约定：每个工具的 inputSchema / outputSchema 必须与
        // 注册表声明逐字段相等（facade 只做转发，不翻译、不裁剪）。
        for (final tool
            in (toolsList['result']['tools'] as List)
                .cast<Map<String, dynamic>>()) {
          expect(
            tool['outputSchema'],
            isA<Map<String, dynamic>>(),
            reason: '${tool['name']} 缺 outputSchema',
          );
          final declared = await describe(tool['name'] as String);
          expect(
            tool['inputSchema'],
            declared['params_schema'],
            reason: '${tool['name']} inputSchema 与 params_schema 不一致',
          );
          expect(
            tool['outputSchema'],
            declared['result_schema'],
            reason: '${tool['name']} outputSchema 与 result_schema 不一致',
          );
        }

        final called = await rpc({
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {'name': 'camera.reset', 'arguments': <String, Object?>{}},
        });
        expect(called['result']['isError'], isFalse, reason: '$called');
        // structuredContent 是按 result_schema 校验过的类型化结果。
        final structured =
            called['result']['structuredContent'] as Map<String, dynamic>;
        expect(structured['ok'], isTrue);
        expect(structured['state']['applied'], isTrue);
        expect(structured['warnings'], isA<List>());
        final envelope =
            jsonDecode(
                  (called['result']['content'] as List).first['text'] as String,
                )
                as Map<String, dynamic>;
        expect(envelope, structured, reason: 'content 与 structuredContent 同源');

        final rejected = await rpc({
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'tools/call',
          'params': {'name': 'camera.ghost', 'arguments': <String, Object?>{}},
        });
        expect(rejected['result']['isError'], isTrue);
        final rejectedEnvelope =
            jsonDecode(
                  (rejected['result']['content'] as List).first['text']
                      as String,
                )
                as Map<String, dynamic>;
        expect(rejectedEnvelope['code'], 'unknown_action');
        // 预置视角的 structuredContent 必须通过 outputSchema 校验：
        // state.camera 是声明过的子对象，没声明就会被判成漂移。
        final mcpGizmo = await rpc({
          'jsonrpc': '2.0',
          'id': 8,
          'method': 'tools/call',
          'params': {
            'name': 'camera.gizmo_axis',
            'arguments': {'axis': 0},
          },
        });
        expect(mcpGizmo['result']['isError'], isFalse, reason: '$mcpGizmo');
        final mcpStructured =
            mcpGizmo['result']['structuredContent'] as Map<String, dynamic>;
        expect(mcpStructured['state']['axis'], 0);
        expect(mcpStructured['state']['camera']['position'], isA<List>());

        // 失败信封 state=null 是合法结构，不能被误报成 schema 违规。
        final rejectText = (rejected['result']['content'] as List)
            .map((b) => (b as Map)['text'] as String)
            .join(' ');
        expect(rejectText, isNot(contains('result_schema violation')));
        // 未注册动作没有 result_schema 可校验，因此按规范不返回
        // structuredContent（有 outputSchema 的工具才必须带结构化结果）。
        expect(rejected['result'].containsKey('structuredContent'), isFalse);

        // 已注册但执行失败的动作：state=null 是合法结构，必须带结构化结果。
        final failedKnown = await rpc({
          'jsonrpc': '2.0',
          'id': 6,
          'method': 'tools/call',
          'params': {
            'name': 'dataset.load',
            'arguments': {'path': '../tmp/definitely-missing.gs3d'},
          },
        });
        expect(failedKnown['result']['isError'], isTrue);
        final failedStructured =
            failedKnown['result']['structuredContent'] as Map<String, dynamic>;
        expect(failedStructured['ok'], isFalse);
        expect(failedStructured['code'], isNotNull);
        // 动作自己失败时仍回读提交后的状态（applied=false + 请求路径），
        // 这正是 outputSchema 声明过的结构——校验通过才会返回到这里。
        final failedState = failedStructured['state'] as Map<String, dynamic>;
        expect(failedState['applied'], isFalse);
        expect(failedState['path'], '../tmp/definitely-missing.gs3d');
        final status = await Process.run(
          mcpExe,
          ['--endpoint', endpointFile.path, '--status'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(status.exitCode, 0, reason: '${status.stderr}');
        final report =
            jsonDecode(status.stdout as String) as Map<String, dynamic>;
        expect(report['reachable'], isTrue);
        expect(report['action_count'], 25);
        expect(report['endpoint_source'], endpointFile.path);
        // 端点里的 pid 就是当前测试进程：残留判定走真进程表，不是猜的。
        expect(report['endpoint_pid'], pid);
        expect(
          report.containsKey('code'),
          isFalse,
          reason: '宓主存活时不得误报 stale_endpoint',
        );

        /*
         * 残留端点：上一轮被强杀/关窗留下的文件（引擎只在 controlStop 时删）。
         * 以前只会报“端口无人监听”，现在必须给出可处置的 code，并且不能
         * 与“文件根本不存在”混成同一个 code。
         */
        final staleFile = File('tmp/stale-endpoint.json');
        staleFile.parent.createSync(recursive: true);
        // port 用 1：回环上不可能有监听者，也不会撞上系统动态分配的真实端口。
        staleFile.writeAsStringSync(
          '{"pid":2147483647,"port":1,"transport":"tcp-jsonrpc"}',
        );
        addTearDown(() {
          if (staleFile.existsSync()) staleFile.deleteSync();
        });

        final stale = await Process.run(
          mcpExe,
          ['--endpoint', staleFile.path, '--status'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(stale.exitCode, 1, reason: '${stale.stderr}');
        final staleReport =
            jsonDecode(stale.stdout as String) as Map<String, dynamic>;
        expect(staleReport['reachable'], isFalse);
        expect(staleReport['code'], 'stale_endpoint');
        expect(staleReport['reason'], contains('2147483647'));
        expect(staleReport['endpoint_pid'], 2147483647);

        // CLI 通道同样区分残留与“没开控制面”，退出码仍为传输类错误 2。
        final staleCli = await Process.run(
          mcpExe,
          ['--endpoint', staleFile.path, '--actions'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(staleCli.exitCode, 2);
        expect(
          (jsonDecode(staleCli.stdout as String) as Map)['code'],
          'stale_endpoint',
        );

        // 文件不存在依旧 code=transport：不能把两种失败归成一个。
        final absent = await Process.run(
          mcpExe,
          ['--endpoint', 'tmp/definitely-absent.json', '--status'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(absent.exitCode, 1);
        expect(
          (jsonDecode(absent.stdout as String) as Map)['code'],
          isNot('stale_endpoint'),
        );

        // CLI 传输（同一份注册表，不经 MCP 客户端）：三条退出路径。
        Future<ProcessResult> cli(List<String> args) => Process.run(
          mcpExe,
          [...args, '--endpoint', endpointFile.path],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );

        // ① 成功：退出码 0，ok=true，并回读提交后的状态。
        final cliList = await cli(['--actions']);
        expect(cliList.exitCode, 0, reason: '${cliList.stderr}');
        final cliActions =
            jsonDecode(cliList.stdout as String)['actions'] as List;
        expect(cliActions.length, 25, reason: 'CLI 必须看到同一份动作集');
        expect(
          cliActions.every((a) => (a as Map)['bound'] == true),
          isTrue,
          reason: '引擎宿主上这些动作都应已绑定执行体',
        );

        final cliInvoke = await cli([
          '--invoke',
          'render.set_point_size',
          '{"size":2.25}',
        ]);
        expect(
          cliInvoke.exitCode,
          0,
          reason: '${cliInvoke.stdout}${cliInvoke.stderr}',
        );
        final cliEnvelope =
            jsonDecode(cliInvoke.stdout as String) as Map<String, dynamic>;
        expect(cliEnvelope['ok'], isTrue);
        expect(cliEnvelope['state']['point_size'], 2.25);

        // ② 未注册动作：退出码 1 + code=unknown_action，绝不兜底成成功。
        final cliUnknown = await cli(['--invoke', 'camera.ghost']);
        expect(cliUnknown.exitCode, 1);
        final unknownEnvelope =
            jsonDecode(cliUnknown.stdout as String) as Map<String, dynamic>;
        expect(unknownEnvelope['ok'], isFalse);
        expect(unknownEnvelope['code'], 'unknown_action');

        // ③ 非法参数：注册表校验拒绝（不静默夹取），同样退出码 1。
        final cliBadParams = await cli([
          '--invoke',
          'render.set_point_shape',
          '{"shape":9}',
        ]);
        expect(cliBadParams.exitCode, 1);
        final badEnvelope =
            jsonDecode(cliBadParams.stdout as String) as Map<String, dynamic>;
        expect(badEnvelope['ok'], isFalse);
        expect(badEnvelope['code'], 'invalid_params');

        // 传输层错误用退出码 2 与动作失败（1）区分开。
        final cliNoEndpoint = await Process.run(
          mcpExe,
          ['--actions', '--endpoint', 'tmp/definitely-absent.json'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(cliNoEndpoint.exitCode, 2);
        expect(
          (jsonDecode(cliNoEndpoint.stdout as String) as Map)['code'],
          'transport',
        );

        // --list-tools 走服务器默认能力，也要带 outputSchema。
        final probe = await Process.run(
          mcpExe,
          ['--endpoint', endpointFile.path, '--list-tools'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(probe.exitCode, 0, reason: '${probe.stderr}');
        final probedTools = jsonDecode(probe.stdout as String) as List;
        expect(probedTools.length, 25, reason: '--list-tools 必须等于引擎动作集');
        // 自检模式、交互模式、引擎动作表三者同源。
        expect(
          probedTools.map((t) => (t as Map)['name']).toList(),
          toolNames,
          reason: '自检模式与 MCP 交互模式必须给出同一份清单',
        );
        expect(
          (probedTools.first as Map).containsKey('outputSchema'),
          isTrue,
          reason: '自检模式应输出客户端实际会收到的清单',
        );

        // 控制面停掉后自检必须失败退出，而不是回退到内置清单。
        engine.controlStop();
        final stopped = await Process.run(
          mcpExe,
          ['--endpoint', endpointFile.path, '--status'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(stopped.exitCode, 1);
        expect(
          (jsonDecode(stopped.stdout as String) as Map)['reachable'],
          isFalse,
        );
        tcp.destroy();
      } finally {
        mcp?.stdin.close();
        mcp?.kill();
        await mcp?.exitCode.timeout(
          const Duration(seconds: 10),
          onTimeout: () => -1,
        );
        engine.controlStop();
        engine.dispose();
        if (endpointFile.existsSync()) endpointFile.deleteSync();
      }
    });
  }, skip: !requested);
}
