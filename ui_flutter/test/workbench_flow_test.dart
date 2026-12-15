import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';

import 'support/live_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final native = Platform.environment['GS3D_ENGINE_E2E'] == '1';
  test('带大坐标的现场数据能调色、拾取、统计、无损导出并重新打开', verifyLiveWorkflow, skip: !native);

  test('加载期间销毁句柄等待工作线程返回', () async {
    final engine = Gs3dEngine.create(width: 128, height: 128);
    final pending = engine.executeBackgroundAction('dataset.load', {
      'path': '../tmp/bench-bundle-1m',
    });
    engine.dispose();
    expect(engine.isDisposed, isTrue);
    expect((await pending)['ok'], isTrue);
  }, skip: !native);
}
