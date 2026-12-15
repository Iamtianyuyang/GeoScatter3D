import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../presentation/viewport_controller.dart';
import 'gs3d_bindings.dart';

typedef SavePoints = Future<ActionOutcome> Function(String path);
typedef _Choose =
    ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);

/// 系统对话框取消返回 null。只有目标写入完成才向界面报告成功。
class WorkbenchDocuments {
  static const _channel = MethodChannel(
    'com.geoscatter3d.ui_flutter/documents',
  );

  Future<String?> pick({required bool folder}) {
    if (Platform.isAndroid) {
      return _channel.invokeMethod<String>(
        folder ? 'pickDirectory' : 'pickFile',
      );
    }
    return _windows(folder ? 'folder' : 'file', '');
  }

  Future<void> release(String path) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('releaseImport', {'path': path});
    }
  }

  static String _baseName(String label) => label.replaceFirst(
    RegExp(r'\.(gs3d(\.bundle)?|csv|dat)$', caseSensitive: false),
    '',
  );

  Future<ActionOutcome?> exportAnalysis(
    String label,
    String contents, {
    String? sourcePath,
  }) {
    return export('csv', '${_baseName(label)}_analysis', (path) async {
      final target = File(path);
      if (sourcePath != null &&
          await target.exists() &&
          await FileSystemEntity.identical(sourcePath, path)) {
        return const ActionOutcome(ok: false, message: '请选择其他文件，不能覆盖当前点云');
      }
      // 在同一卷内写完临时文件后再替换，写入失败时不截断已有文档。
      final stage = await target.parent.createTemp('.gs3d-report-');
      try {
        final report = File('${stage.path}/analysis.csv');
        await report.writeAsString(contents, flush: true);
        await report.rename(path);
        return ActionOutcome(ok: true, state: {'path': path});
      } finally {
        await stage.delete(recursive: true);
      }
    });
  }

  Future<ActionOutcome?> export(
    String format,
    String label,
    SavePoints write,
  ) async {
    if (format != 'csv' && format != 'ply') {
      throw ArgumentError('只支持 CSV 或 PLY');
    }
    final base = _baseName(label);
    final name = '${base}_export.$format';
    if (!Platform.isAndroid) {
      final path = await _windows(format, name);
      if (path == null) return null;
      if (!path.toLowerCase().endsWith('.$format')) {
        return ActionOutcome(ok: false, message: '目标文件名需要以 .$format 结尾');
      }
      final outcome = await write(path);
      return outcome.ok
          ? ActionOutcome(ok: true, state: {'path': path})
          : outcome;
    }
    // SAF 返回的 URI 不能传给 std::ofstream。先写应用独占的缓存文件。
    final path = await _channel.invokeMethod<String>('createExportTarget', {
      'format': format,
    });
    if (path == null || path.isEmpty) {
      return const ActionOutcome(ok: false, message: '无法创建导出缓存');
    }
    try {
      final outcome = await write(path);
      if (!outcome.ok) return outcome;
      final saved = await _channel.invokeMethod<bool>('saveFile', {
        'sourcePath': path,
        'suggestedName': name,
        'mimeType': format == 'csv' ? 'text/csv' : 'application/octet-stream',
      });
      if (saved != true) return null;
      return ActionOutcome(ok: true, state: {'format': format});
    } finally {
      try {
        await release(path);
      } on PlatformException {
        // 已经写入系统文档的结果不受缓存回收失败影响，下一进程会重试。
      }
    }
  }

  static Future<String?> _windows(String kind, String name) {
    if (!Platform.isWindows) throw UnsupportedError('当前平台没有文件选择器');
    return Isolate.run(() {
      final choose = Gs3dBindings.openLibrary()
          .lookupFunction<_Choose, _Choose>('gs3d_choose_document');
      final action = kind.toNativeUtf8();
      final filename = name.toNativeUtf8();
      try {
        final doc = jsonDecode(choose(action, filename).toDartString()) as Map;
        final error = doc['error'] as String?;
        if (error != null && error.isNotEmpty) throw FileSystemException(error);
        return doc['path'] as String?;
      } finally {
        calloc.free(action);
        calloc.free(filename);
      }
    });
  }
}
