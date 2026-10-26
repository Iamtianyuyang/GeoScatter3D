import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';
import 'package:ui_flutter/src/widgets/telemetry_hud.dart';

import 'support/fake_viewport.dart';

/// 诊断浮层与状态条的投影测试。
///
/// 这两个组件现在只接受 [FakeViewport]（真实实现是 GeoScatter3dService），
/// 断言的核心是「显示的每个数都来自引擎」与「拿不到就显示占位，不显示 0」。
void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    AppTokens tokens = AppTokens.dark,
    TextScaler scaler = TextScaler.noScaling,
    Size size = const Size(900, 1200),
    double dpr = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [tokens]),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: scaler),
            child: child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('诊断浮层逐项显示 native 回读的读数', (tester) async {
    await pump(tester, TelemetryHud(service: FakeViewport()));

    expect(find.byKey(const Key('telemetry_hud')), findsOneWidget);
    expect(find.text('59.6'), findsOneWidget);
    expect(find.text('FPS'), findsOneWidget);
    expect(find.text('16.80 ms'), findsOneWidget, reason: '帧耗时来自遥测');
    expect(find.text('2.40 ms'), findsOneWidget, reason: '引擎耗时来自渲染线程');
    expect(find.text('39,000 / 124,000'), findsOneWidget);
    expect(find.text('5.4 MB'), findsOneWidget, reason: '回读字节来自诊断快照');
    expect(find.text('0.40 ms'), findsOneWidget, reason: '送 UI 耗时');
    expect(find.text('32.0°'), findsOneWidget, reason: '相机方位角');
    expect(find.text('18.0°'), findsOneWidget, reason: '相机仰角');
    expect(find.text('120.0'), findsOneWidget, reason: '相机距离');
    expect(find.text('3/6'), findsOneWidget, reason: 'LOD 层级');
    expect(find.text('零拷贝纹理'), findsOneWidget);
    expect(find.text('NVIDIA GeForce RTX 4070'), findsOneWidget);
    expect(find.text('就绪'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('引擎没给读数时显示占位，不显示 0 冒充', (tester) async {
    await pump(
      tester,
      TelemetryHud(
        service: FakeViewport(
          ready: false,
          statusText: '正在初始化…',
          diagnosticsSnapshot: const <String, Object?>{},
        ),
      ),
    );

    expect(find.text('正在初始化…'), findsOneWidget);
    // 没有诊断快照时，相机/LOD/回读一律是 em dash，而不是 0 或 0.00。
    expect(find.text('—'), findsWidgets);
    expect(find.text('0.0'), findsNothing);
    expect(find.text('0.00 ms'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('200% 文字缩放下浮层不溢出', (tester) async {
    await pump(
      tester,
      SizedBox(width: 360, child: TelemetryHud(service: FakeViewport())),
      scaler: const TextScaler.linear(2),
      size: const Size(1800, 2400),
      dpr: 2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('状态条渲染真实读数（值 + 标签成组）', (tester) async {
    await pump(
      tester,
      const SizedBox(
        height: 56,
        child: TelemetryStatusBar(
          key: ValueKey('telemetry_status_bar'),
          fps: 125.6,
          frameTimeMs: 7.96,
          renderTimeMs: 2.34,
          visiblePoints: 10000,
          gpuName: 'Adreno (TM) 650',
          status: '就绪',
          renderPath: '零拷贝纹理',
        ),
      ),
      size: const Size(1600, 600),
    );

    expect(find.byKey(const ValueKey('telemetry_status_bar')), findsOneWidget);
    expect(find.text('125.6'), findsOneWidget);
    expect(find.text('7.96 ms'), findsOneWidget);
    expect(find.text('2.34 ms'), findsOneWidget);
    expect(find.text('1.0 万'), findsOneWidget, reason: '点数用中文规模');
    expect(find.textContaining('零拷贝纹理'), findsOneWidget);
    expect(find.textContaining('Adreno (TM) 650'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('折叠状态条信息等价（不丢 FPS 与通路）', (tester) async {
    await pump(
      tester,
      const SizedBox(
        height: 34,
        child: TelemetryStatusBar(
          key: ValueKey('telemetry_status_bar'),
          fps: 125.6,
          frameTimeMs: 7.96,
          renderTimeMs: 2.34,
          visiblePoints: 10000,
          status: '就绪',
          renderPath: 'RGBA 回读',
          compact: true,
        ),
      ),
      size: const Size(420, 200),
    );

    // 折叠/手机档只保留两个主指标：4 组数字在 360 宽下放不下，
    // 而整行等比缩放会糊成一团（D-045），所以宁可少显示，展开态再给全。
    expect(find.text('125.6'), findsOneWidget);
    expect(find.text('FPS'), findsOneWidget);
    expect(find.text('2.34 ms'), findsOneWidget);
    expect(find.text('引擎'), findsOneWidget);
    expect(find.textContaining('RGBA 回读'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('浮层是 lens 层，随降级开关一起退成静态玻璃', (tester) async {
    Future<bool> blurs(AppTokens tokens) async {
      await pump(tester, TelemetryHud(service: FakeViewport()), tokens: tokens);
      final found = find.byType(BackdropFilter).evaluate().isNotEmpty;
      return found;
    }

    expect(AppTokens.dark.glass.blur.realBlur, isTrue);
    expect(await blurs(AppTokens.dark), isTrue);

    final degraded = AppTokens.dark.copyWith(
      glass: AppTokens.dark.glass.copyWith(
        blur: const AppBlurTokens(
          lensSigma: 0,
          inspectorSigma: 0,
          saturate: 1.0,
          chromeSigma: 0,
          realBlur: false,
        ),
      ),
    );
    expect(await blurs(degraded), isFalse, reason: '降级开关关掉后浮层也不允许再挂实时模糊');
    expect(tester.takeException(), isNull);
  });

  testWidgets('未回读时状态条不许冒充设备名（D-058）', (tester) async {
    // 旧实现有两条假路：服务字段初始化成 'Vulkan GPU'，
    // 解析失败也 return 'Vulkan GPU'。设备名只能来自原生回读，
    // 拿不到就必须显示「未回读」，而不是一个看起来像事实的占位串。
    await pump(
      tester,
      const SizedBox(
        height: 56,
        child: TelemetryStatusBar(
          fps: 60,
          frameTimeMs: 16.7,
          visiblePoints: 39000,
          renderPath: 'RGBA 回读',
          gpuName: null,
        ),
      ),
      size: const Size(1600, 600),
    );
    expect(find.textContaining('GPU 未回读'), findsOneWidget);
    expect(find.textContaining('Vulkan GPU'), findsNothing);
  });
}
