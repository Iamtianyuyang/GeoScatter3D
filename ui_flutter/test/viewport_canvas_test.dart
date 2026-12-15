import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/workbench_surface.dart';
import 'package:ui_flutter/src/widgets/viewport_canvas.dart';
import 'support/fake_engine.dart';
import 'support/fake_viewport.dart';
import 'support/fake_present_surface.dart';

void main() {
  testWidgets('鼠标右键或中键平移，不误触点选或旋转', (tester) async {
    final service = FakeViewport();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ViewportCanvas(service: service)),
      ),
    );
    for (final button in [kSecondaryMouseButton, kMiddleMouseButton]) {
      service.calls.clear();
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
        buttons: button,
      );
      final center = tester.getCenter(
        find.byKey(const ValueKey('viewport_gestures')),
      );
      expect(center.dx, greaterThan(0));
      await mouse.down(center);
      await mouse.moveBy(const Offset(16, -30));
      await mouse.up();
      await tester.pump();
      expect(service.calls.map((c) => (c.action, c.params)), hasLength(1));
      expect(service.calls.single.action, 'camera.input');
      expect(service.calls.single.params, {'panDx': 16.0, 'panDy': -30.0});
      await mouse.removePointer();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'displayed frame survives service replacement until widget rebuild',
    (tester) async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      final source = picture.toImageSync(2, 2);
      picture.dispose();
      final engine = FakeEngine()..render = () async => source.clone();
      final service = GeoScatter3dService(engine: engine);
      addTearDown(() {
        service.dispose();
        source.dispose();
      });
      await service.initialize();
      await service.renderNextFrame();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ViewportCanvas(service: service)),
        ),
      );
      final displayed = tester
          .widget<RawImage>(find.byKey(const ValueKey('viewport_frame')))
          .image!;
      await service.renderNextFrame();
      // 服务旧帧已经释放，显示端独立引用仍必须可用。
      final retained = displayed.clone();
      retained.dispose();
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('纹理尺寸按设备 dpr 折算成物理像素（与屏幕 1:1）', (tester) async {
    // 默认测试视口是 2400×1800 物理 / dpr 3（逻辑 800×600）。
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final engine = FakeEngine();
    final binder = FakePresentSurfaceBinder();
    final service = GeoScatter3dService(engine: engine, presentBinder: binder);
    addTearDown(service.dispose);
    await service.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ViewportCanvas(service: service)),
      ),
    );
    for (var i = 0; i < 4 && !service.zeroCopyPresent; i++) {
      await tester.pump();
    }
    expect(service.zeroCopyPresent, isTrue);
    // 逻辑 1200×900 × dpr 2 = 物理 2400×1800：与屏幕像素一一对应。
    expect(binder.attachSizes.single, (2400, 1800));
    service.executeAction('camera.input', {'rotDx': 20.5, 'scrollY': 2.0});
    expect(engine.input!['rotDx'], 41);
    expect(engine.input!['scrollY'], 2);
    service.executeAction('camera.input', {'panDx': 9, 'panDy': -4});
    expect(engine.input!['panDx'], 18);
    expect(engine.input!['panDy'], -8);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'native startup failure displays its cause, without a fake viewport',
    (tester) async {
      var starts = 0;
      final service = GeoScatter3dService(
        createEngine: () async {
          if (++starts == 1) throw StateError('Vulkan unavailable fixture');
          return FakeEngine();
        },
      );
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ViewportCanvas(service: service)),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('vulkan_engine_error')), findsOneWidget);
      expect(find.textContaining('Vulkan unavailable fixture'), findsOneWidget);
      expect(find.byKey(const ValueKey('viewport_frame')), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.byKey(const ValueKey('retry_viewport')));
      await tester.pump();
      await tester.pump();
      expect(starts, 2);
      expect(service.ready, isTrue);
      expect(find.byKey(const ValueKey('vulkan_engine_error')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'texture path renders a Texture layer instead of a RawImage frame',
    (tester) async {
      final engine = FakeEngine();
      final binder = FakePresentSurfaceBinder();
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: binder,
      );
      addTearDown(service.dispose);
      await service.initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ViewportCanvas(service: service)),
        ),
      );
      // 首帧 build 提交视口尺寸 → 下一 tick 接管纹理（两条 pump 覆盖 ticker）。
      for (var i = 0; i < 4 && !service.zeroCopyPresent; i++) {
        await tester.pump();
      }
      expect(service.zeroCopyPresent, isTrue);
      await tester.pump();
      expect(find.byKey(const ValueKey('viewport_texture')), findsOneWidget);
      expect(find.byKey(const ValueKey('viewport_frame')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('embedded viewport leaves telemetry to the bottom shell', (
    tester,
  ) async {
    final service = GeoScatter3dService(engine: FakeEngine());
    addTearDown(service.dispose);
    await service.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ViewportCanvas(service: service, embedded: true)),
      ),
    );

    expect(find.byKey(const ValueKey('telemetry_hud')), findsNothing);
    expect(find.byKey(const ValueKey('viewport_gestures')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('视口本体不含 chrome：相机操作只在主壳浮层里有一份', (tester) async {
    final service = GeoScatter3dService(engine: FakeEngine());
    addTearDown(service.dispose);
    await service.initialize();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppTokens.dark]),
        home: Scaffold(body: ViewportCanvas(service: service, embedded: true)),
      ),
    );
    await tester.pump();

    // 上一版这里既有一条 lens 玻璃控制条、又有一个"复位相机"，与主壳浮层重复
    // 且多占一个实时模糊配额。现在生产档视口只有画面，没有第二套控件。
    expect(find.byType(WorkbenchSurface), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const ValueKey('camera_reset')), findsNothing);
    expect(find.byKey(const ValueKey('viewport_debug_bar')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
