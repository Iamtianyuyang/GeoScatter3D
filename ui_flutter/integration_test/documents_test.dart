import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ui_flutter/src/ffi/documents.dart';
import 'package:ui_flutter/src/ffi/geoscatter3d_service.dart';
import 'package:ui_flutter/src/presentation/viewport_controller.dart';
import 'package:ui_flutter/src/ffi/gs3d_engine.dart';

import '../test/support/live_workflow.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android 系统文档选择与保存', (tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    debugPrint('GS3D_SAF_START');
    final directory = await Directory.systemTemp.createTemp('gs3d-saf-');
    final engine = await Gs3dEngine.createForPlatform(width: 320, height: 240);
    final service = GeoScatter3dService(engine: engine);
    try {
      await service.initialize();
      expect(service.ready, isTrue, reason: service.error);
      const data = 'x,y,z,value\n10,20,30,4\n11,22,33,5\n12,24,36,6\n';
      final documents = WorkbenchDocuments();
      debugPrint('GS3D_SAF_SEED');
      late final File staged;
      final seed = await documents
          .export('csv', 'gs3d-river', (path) async {
            staged = File(path);
            await staged.writeAsString(data);
            return const ActionOutcome(ok: true);
          })
          .timeout(const Duration(seconds: 105));
      expect(seed?.ok, isTrue, reason: seed?.message);
      expect(await staged.parent.exists(), isFalse);
      debugPrint('GS3D_SAF_OPEN');
      final loaded = await service.openDocument().timeout(
        const Duration(seconds: 105),
      );
      expect(loaded?.ok, isTrue, reason: loaded?.message);
      expect(service.sourcePointCount, 3);
      expect(service.datasetLabel, 'gs3d-river_export.csv');
      debugPrint('GS3D_SAF_SAVE');
      final saved = await service
          .exportDocument('csv')
          .timeout(const Duration(seconds: 105));
      expect(saved?.ok, isTrue, reason: saved?.message);
      debugPrint('GS3D_SAF_CANCEL');
      final cancelled = await service.openDocument().timeout(
        const Duration(seconds: 105),
      );
      expect(cancelled, isNull);
      expect(service.sourcePointCount, 3);
      expect(service.datasetLabel, 'gs3d-river_export.csv');
      debugPrint('GS3D_SAF_VERIFY');
      final output = await documents
          .pick(folder: false)
          .timeout(const Duration(seconds: 105));
      expect(output, isNotNull);
      try {
        final bytes = await File(output!).readAsString();
        expect(bytes.trim().replaceAll('\r\n', '\n'), data.trim());
      } finally {
        if (output != null) await documents.release(output);
      }
      expect(await File(output).parent.exists(), isFalse);
      expect(service.sourcePointCount, 3);
      await service.measureRegion(minX: 10, maxX: 12, minY: 20, maxY: 24);
      expect(service.regionStats?.count, 3);
      debugPrint('GS3D_SAF_REPORT_SAVE');
      final report = await service.exportAnalysis().timeout(
        const Duration(seconds: 105),
      );
      expect(report?.ok, isTrue, reason: report?.message);
      debugPrint('GS3D_SAF_REPORT_OPEN');
      final reportPath = await documents
          .pick(folder: false)
          .timeout(const Duration(seconds: 105));
      expect(reportPath, isNotNull);
      try {
        final lines = await File(reportPath!).readAsLines();
        expect(lines, hasLength(2));
        final row = Map.fromIterables(lines[0].split(','), lines[1].split(','));
        expect(row['record'], 'region');
        expect(row['count'], '3');
        expect(double.parse(row['mean']!), 5);
        expect(double.parse(row['max_y']!), 24);
      } finally {
        if (reportPath != null) await documents.release(reportPath);
      }
      debugPrint('GS3D_SAF_OK');
    } finally {
      await requestQuit(engine, '${directory.path}/control.json');
      service.dispose();
      engine.dispose();
      await directory.delete(recursive: true);
    }
  }, skip: !Platform.isAndroid);
}
