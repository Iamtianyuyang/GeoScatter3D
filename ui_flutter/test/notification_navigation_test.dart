import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

import 'support/app_fonts.dart';
import 'support/fake_viewport.dart';

Finder _key(String id) => find.byKey(ValueKey(id));

const _original = '原始.csv';
const _opened = '河谷.csv';
const _reason = '第 7 行缺少高程字段';

enum _Result { success, failure, cancel }

class _DocumentViewport extends FakeViewport {
  _DocumentViewport(_Result result)
    : super(
        datasetLabelText: _original,
        handler: (action, params) =>
            action == 'dataset.load' && result == _Result.failure
            ? const ActionOutcome(
                ok: false,
                code: 'invalid_data',
                message: _reason,
              )
            : null,
      ) {
    if (result != _Result.cancel) openPath = 'C:/data/$_opened';
  }

  int requests = 0;

  @override
  Future<ActionOutcome?> openDocument({bool folder = false}) async {
    requests++;
    return super.openDocument(folder: folder);
  }
}

/// 引擎由外部注入时，初始化可能在返回 Future 之前就通知所有监听者。
class _SynchronousViewport extends FakeViewport {
  int starts = 0;
  int frames = 0;
  (Size, double)? _pending;
  (Size, double)? initializedWith;

  bool get observed => hasListeners;

  @override
  String get datasetLabel => starts == 0 ? _original : _opened;

  @override
  void requestSize(Size size, {double pixelRatio = 1}) {
    _pending = (size, pixelRatio);
  }

  @override
  Future<void> initialize({bool loadSample = true}) {
    starts++;
    initializedWith = _pending;
    notifyListeners();
    return Future<void>.value();
  }

  @override
  void renderNextFrame() => frames++;
}

Future<void> _mount(
  WidgetTester tester,
  FakeViewport service,
  Size size,
  TargetPlatform platform, {
  bool canvas = false,
}) async {
  final android = platform == TargetPlatform.android;
  final density = android ? 2.625 : 1.0;
  tester.view.devicePixelRatio = density;
  tester.view.physicalSize = size * density;
  addTearDown(tester.view.reset);
  addTearDown(service.dispose);
  final theme = android
      ? buildAppTheme(AppTokens.light, Brightness.light)
      : buildAppTheme(AppTokens.dark, Brightness.dark);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme.copyWith(platform: platform),
      home: MainShell(
        service: service,
        viewport: canvas ? null : const SizedBox.expand(),
      ),
    ),
  );
  await tester.pump();
}

/// 只推进一次入场过渡，防止等到文件提示消失才验证点击。
Future<void> _tap(WidgetTester tester, String id) async {
  final target = _key(id);
  expect(target.hitTestable(), findsOneWidget, reason: id);
  await tester.tap(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  for (final (size, platform, navigation) in [
    (const Size(411, 890), TargetPlatform.android, 'nav'),
    (const Size(320, 640), TargetPlatform.android, 'nav'),
    (const Size(1264, 681), TargetPlatform.windows, 'rail'),
  ]) {
    for (final result in _Result.values) {
      final outcome = switch (result) {
        _Result.success => '打开成功',
        _Result.failure => '打开失败',
        _Result.cancel => '取消选择',
      };
      testWidgets('$size $outcome 后能立即切换工具并操作相机', (tester) async {
        final service = _DocumentViewport(result);
        await _mount(tester, service, size, platform);
        await _tap(tester, 'open_document');
        expect(service.requests, 1);
        final loads = service.calls.where((c) => c.action == 'dataset.load');
        expect(loads, hasLength(result == _Result.cancel ? 0 : 1));
        expect(
          tester.widget<Text>(_key('dataset_name')).data,
          result == _Result.success ? _opened : _original,
        );
        if (result == _Result.failure) {
          expect(find.textContaining(_reason), findsOneWidget);
        } else if (result == _Result.cancel) {
          expect(find.byType(SnackBar), findsNothing);
          expect(find.textContaining('已打开'), findsNothing);
          expect(find.textContaining('打开点云失败'), findsNothing);
        }
        for (final id in [
          '${navigation}_data',
          '${navigation}_appearance',
          '${navigation}_analysis',
          'camera_reset',
          'camera_standard_view',
        ]) {
          expect(
            _key(id).hitTestable(),
            findsOneWidget,
            reason: '$outcome 遮挡 $id',
          );
        }
        await _tap(tester, '${navigation}_appearance');
        expect(tester.widget<Text>(_key('inspector_title')).data, '显示设置');
        await _tap(tester, '${navigation}_analysis');
        expect(tester.widget<Text>(_key('inspector_title')).data, '拾取与分析');
        await _tap(tester, 'camera_reset');
        expect(
          service.calls.where((c) => c.action == 'camera.reset'),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('同步初始化在视口布局后执行一次，移除后释放监听并停止帧泵', (tester) async {
    final service = _SynchronousViewport();
    await _mount(
      tester,
      service,
      const Size(411, 890),
      TargetPlatform.android,
      canvas: true,
    );
    expect(tester.takeException(), isNull);
    expect(service.observed, isTrue);
    expect(service.starts, 1);
    expect(service.initializedWith, (
      tester.getSize(_key('viewport_gestures')),
      tester.view.devicePixelRatio,
    ));
    expect(tester.widget<Text>(_key('dataset_name')).data, _opened);
    await _tap(tester, 'nav_appearance');
    expect(service.starts, 1);
    expect(service.frames, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(service.observed, isFalse);
    final frames = service.frames;
    await tester.pump(const Duration(seconds: 1));
    expect(service.frames, frames);
    expect(service.starts, 1);
    expect(tester.takeException(), isNull);
  });
}
