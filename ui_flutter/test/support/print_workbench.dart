// 设计校样。只在无头测试环境执行，不访问桌面、设备屏幕或应用窗口。
// 唯一的影像输入为原生控制面的 screenshot 回包。图框采用 Flutter 组件的绘图指令离线排版。
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';
import 'package:ui_flutter/src/ffi/present_surface.dart';
import 'package:ui_flutter/src/layouts/main_shell.dart';
import 'package:ui_flutter/src/theme/app_theme.dart';
import 'package:ui_flutter/src/theme/app_tokens.dart';

import 'app_fonts.dart';

Future<Map> _command(int port, String method) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    socket.writeln(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': method}));
    await socket.flush();
    final line = await socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 15));
    final response = jsonDecode(line) as Map;
    if (response['error'] != null) {
      throw StateError(response['error'].toString());
    }
    return response;
  } finally {
    socket.destroy();
  }
}

/// 按控件原有的位移、裁剪和叠放顺序向独立文档重放矢量绘图。无屏幕取色或帧缓冲访问。
void _paintLayout(Canvas document, Layer node) {
  if (node is PictureLayer) {
    document.drawPicture(node.picture!);
    return;
  }
  if (node is! ContainerLayer) {
    throw UnsupportedError('不支持的绘图指令 ${node.runtimeType}');
  }
  if (node is OpacityLayer && node.alpha == 0) return;
  document.save();
  if (node is LeaderLayer) document.translate(node.offset.dx, node.offset.dy);
  if (node is FollowerLayer) {
    document.translate(node.unlinkedOffset!.dx, node.unlinkedOffset!.dy);
    final transform = node.getLastTransform();
    if (transform != null) document.transform(transform.storage);
  }
  if (node is OffsetLayer) document.translate(node.offset.dx, node.offset.dy);
  if (node is TransformLayer) document.transform(node.transform!.storage);
  if (node is ClipRectLayer) document.clipRect(node.clipRect!);
  if (node is ClipRRectLayer) document.clipRRect(node.clipRRect!);
  if (node is ClipPathLayer) document.clipPath(node.clipPath!);
  if (node is OpacityLayer && node.alpha != 255) {
    document.saveLayer(
      null,
      Paint()..color = Colors.white.withAlpha(node.alpha!),
    );
  }
  for (
    Layer? child = node.firstChild;
    child != null;
    child = child.nextSibling
  ) {
    _paintLayout(document, child);
  }
  if (node is OpacityLayer && node.alpha != 255) document.restore();
  document.restore();
}

Future<void> _print(
  WidgetTester tester,
  String name,
  Size size,
  double scale,
) async {
  final page = ui.PictureRecorder();
  final canvas = Canvas(page)..scale(scale);
  final layout = tester.renderObject<RenderObject>(
    find.byKey(const ValueKey('paper')),
  );
  _paintLayout(canvas, layout.debugLayer!);
  final picture = page.endRecording();
  await tester.runAsync(() async {
    final image = await picture.toImage(
      (size.width * scale).round(),
      (size.height * scale).round(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('../tmp/layout-$name.png');
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
    picture.dispose();
  });
}

void main() {
  final outputs = Platform.environment['GS3D_PRINT_LAYOUTS']?.split(',') ?? [];
  for (final name in outputs) {
    testWidgets('工作台印样 $name', (tester) async {
      expect(
        const String.fromEnvironment('GS3D_START_ARGS'),
        contains('--no-welcome'),
      );
      final size = switch (name) {
        'phone' ||
        'phone_pick' ||
        'phone_display' ||
        'phone_data' ||
        'phone_analysis' => const Size(411, 890),
        'small' => const Size(320, 568),
        'tablet' => const Size(1200, 768),
        'landscape' => const Size(844, 390),
        'mini' => const Size(568, 320),
        'narrow' => const Size(800, 600),
        'windows' => const Size(1264, 681),
        'large' => const Size(1024, 768),
        _ => const Size(1440, 900),
      };
      final android =
          name == 'tablet' ||
          name == 'small' ||
          name == 'landscape' ||
          name == 'mini' ||
          name.startsWith('phone');
      final dark = name == 'dark';
      final data = dark ? AppTokens.dark : AppTokens.light;
      final theme =
          buildAppTheme(
            data,
            dark ? Brightness.dark : Brightness.light,
          ).copyWith(
            platform: android ? TargetPlatform.android : TargetPlatform.windows,
          );
      final scale = android && size.width < 600 ? 2.0 : 1.0;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(loadAppFonts);
      final engine = (await tester.runAsync(
        () => Gs3dEngine.createForPlatform(),
      ))!;
      final service = GeoScatter3dService(
        engine: engine,
        presentBinder: const UnsupportedPresentSurfaceBinder(),
      );
      final status = engine.controlStart(
        endpointPath: '../tmp/layout-control-$name.json',
      );
      final port = (status['endpoint'] as Map)['port'] as int;
      final viewport = ValueNotifier<ui.Image?>(null);
      try {
        await tester.runAsync(() => service.initialize());
        expect(service.ready, isTrue, reason: service.error);
        if (dark) {
          final color = data.colors.viewport;
          expect(
            service.invoke('render.set_background', {
              'r': color.r,
              'g': color.g,
              'b': color.b,
              'a': 1.0,
            }).ok,
            isTrue,
          );
        }
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('paper'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: MainShell(
                service: service,
                viewport: ValueListenableBuilder(
                  valueListenable: viewport,
                  builder: (context, image, _) =>
                      RawImage(image: image, fit: BoxFit.fill),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final view = tester.getSize(
          find.byKey(const ValueKey('center_viewport_panel')),
        );
        // 模拟 Android 按物理像素创建的纹理，文档仍按逻辑尺寸排版。
        final texture = view * scale;
        engine.resize(texture.width.round(), texture.height.round());
        final domain = switch (name) {
          'data' || 'phone_data' => 'data',
          'phone_analysis' || 'analysis' || 'tablet' || 'large' => 'analysis',
          'display' ||
          'phone_display' ||
          'windows' ||
          'dark' ||
          'light' ||
          'narrow' ||
          'small' ||
          'mini' ||
          'landscape' => 'appearance',
          _ => null,
        };
        if (domain == 'analysis' || name.endsWith('pick')) {
          service.pickAt(texture.center(Offset.zero), pixelRatio: 1);
        }
        if (domain != null) {
          final key =
              find.byKey(const ValueKey('workspace_dock')).evaluate().isNotEmpty
              ? 'rail_$domain'
              : 'nav_$domain';
          await tester.tap(find.byKey(ValueKey(key)));
          await tester.pumpAndSettle();
        }
        if (name == 'diagnostics') {
          await tester.tap(find.byKey(const ValueKey('toggle_diagnostics')));
          await tester.pumpAndSettle();
        }
        await tester.runAsync(() async {
          final evidence =
              (await _command(port, 'screenshot'))['result'] as Map;
          expect(evidence['width'], texture.width.round());
          expect(evidence['height'], texture.height.round());
          final bytes = base64Decode(evidence['data'] as String);
          final codec = await ui.instantiateImageCodec(bytes);
          viewport.value = (await codec.getNextFrame()).image;
          codec.dispose();
        });
        expect(viewport.value, isNotNull);
        await tester.pumpAndSettle();
        await _print(tester, name, size, scale);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => _command(port, 'quit'));
        final quit = engine.controlQuitRequested;
        engine.controlStop();
        viewport.value?.dispose();
        viewport.dispose();
        service.dispose();
        engine.dispose();
        expect(quit, isTrue);
      }
    });
  }
}
