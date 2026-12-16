import 'dart:ffi' as ffi;
import 'dart:io';
import 'package:ffi/ffi.dart';

// Native struct for gs3d_engine_config
final class Gs3dEngineConfigNative extends ffi.Struct {
  external ffi.Pointer<Utf8> preferredGpuUuid;
  @ffi.Uint32()
  external int viewportWidth;
  @ffi.Uint32()
  external int viewportHeight;
  external ffi.Pointer<Utf8> shaderDir;
  @ffi.Int32()
  external int enableValidation;
}

// Opaque engine pointer
final class Gs3dEngineOpaque extends ffi.Opaque {}

typedef Gs3dEnginePtr = ffi.Pointer<Gs3dEngineOpaque>;

// C Function signatures
typedef CVersion = ffi.Pointer<Utf8> Function();
typedef DartVersion = ffi.Pointer<Utf8> Function();

typedef CLastGlobalError = ffi.Pointer<Utf8> Function();
typedef DartLastGlobalError = ffi.Pointer<Utf8> Function();

typedef CCreate =
    Gs3dEnginePtr Function(ffi.Pointer<Gs3dEngineConfigNative> cfg);
typedef DartCreate =
    Gs3dEnginePtr Function(ffi.Pointer<Gs3dEngineConfigNative> cfg);

typedef CCreateSimple =
    Gs3dEnginePtr Function(ffi.Uint32 width, ffi.Uint32 height);
typedef DartCreateSimple = Gs3dEnginePtr Function(int width, int height);

typedef CDestroy = ffi.Void Function(Gs3dEnginePtr e);
typedef DartDestroy = void Function(Gs3dEnginePtr e);

typedef CLoadDataset =
    ffi.Int32 Function(Gs3dEnginePtr e, ffi.Pointer<Utf8> path);
typedef DartLoadDataset = int Function(Gs3dEnginePtr e, ffi.Pointer<Utf8> path);

typedef CLoadSample = ffi.Int32 Function(Gs3dEnginePtr e);
typedef DartLoadSample = int Function(Gs3dEnginePtr e);

typedef CLoadSynthetic =
    ffi.Int32 Function(Gs3dEnginePtr e, ffi.Uint64 pointCount);
typedef DartLoadSynthetic = int Function(Gs3dEnginePtr e, int pointCount);

typedef CSetPointBudget =
    ffi.Int32 Function(Gs3dEnginePtr e, ffi.Uint64 maxPoints);
typedef DartSetPointBudget = int Function(Gs3dEnginePtr e, int maxPoints);

typedef CSourcePointCount = ffi.Uint64 Function(Gs3dEnginePtr e);
typedef DartSourcePointCount = int Function(Gs3dEnginePtr e);

typedef CDrawnPointCount = ffi.Uint64 Function(Gs3dEnginePtr e);
typedef DartDrawnPointCount = int Function(Gs3dEnginePtr e);

typedef CUnloadDataset = ffi.Int32 Function(Gs3dEnginePtr e);
typedef DartUnloadDataset = int Function(Gs3dEnginePtr e);

typedef CResize =
    ffi.Int32 Function(Gs3dEnginePtr e, ffi.Uint32 w, ffi.Uint32 h);
typedef DartResize = int Function(Gs3dEnginePtr e, int w, int h);

typedef CSetPointSize = ffi.Int32 Function(Gs3dEnginePtr e, ffi.Float size);
typedef DartSetPointSize = int Function(Gs3dEnginePtr e, double size);

typedef CSetViewScale = ffi.Int32 Function(Gs3dEnginePtr e, ffi.Float scale);
typedef DartSetViewScale = int Function(Gs3dEnginePtr e, double scale);

typedef CSetColormap = ffi.Int32 Function(Gs3dEnginePtr e, ffi.Int32 index);
typedef DartSetColormap = int Function(Gs3dEnginePtr e, int index);

typedef CSetPointShape = ffi.Int32 Function(Gs3dEnginePtr e, ffi.Int32 shape);
typedef DartSetPointShape = int Function(Gs3dEnginePtr e, int shape);

typedef CSetBackground =
    ffi.Int32 Function(
      Gs3dEnginePtr e,
      ffi.Float r,
      ffi.Float g,
      ffi.Float b,
      ffi.Float a,
    );
typedef DartSetBackground =
    int Function(Gs3dEnginePtr e, double r, double g, double b, double a);

typedef CRenderRgba =
    ffi.Int32 Function(
      Gs3dEnginePtr e,
      ffi.Pointer<ffi.Uint8> outRgba,
      ffi.Uint32 maxBytes,
      ffi.Pointer<ffi.Uint32> outW,
      ffi.Pointer<ffi.Uint32> outH,
    );
typedef DartRenderRgba =
    int Function(
      Gs3dEnginePtr e,
      ffi.Pointer<ffi.Uint8> outRgba,
      int maxBytes,
      ffi.Pointer<ffi.Uint32> outW,
      ffi.Pointer<ffi.Uint32> outH,
    );

typedef CCameraInput =
    ffi.Int32 Function(
      Gs3dEnginePtr e,
      ffi.Float rotDx,
      ffi.Float rotDy,
      ffi.Float panDx,
      ffi.Float panDy,
      ffi.Float scrollY,
    );
typedef DartCameraInput =
    int Function(
      Gs3dEnginePtr e,
      double rotDx,
      double rotDy,
      double panDx,
      double panDy,
      double scrollY,
    );

typedef CResetCamera = ffi.Int32 Function(Gs3dEnginePtr e);
typedef DartResetCamera = int Function(Gs3dEnginePtr e);

/// 语义命令层：动作清单/描述/执行。返回线程内保留的 JSON 文本。
typedef CActionsList = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);
typedef DartActionsList = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);

typedef CActionDescribe =
    ffi.Pointer<Utf8> Function(Gs3dEnginePtr e, ffi.Pointer<Utf8> name);
typedef DartActionDescribe =
    ffi.Pointer<Utf8> Function(Gs3dEnginePtr e, ffi.Pointer<Utf8> name);

typedef CActionExecute =
    ffi.Pointer<Utf8> Function(
      Gs3dEnginePtr e,
      ffi.Pointer<Utf8> name,
      ffi.Pointer<Utf8> paramsJson,
    );
typedef DartActionExecute =
    ffi.Pointer<Utf8> Function(
      Gs3dEnginePtr e,
      ffi.Pointer<Utf8> name,
      ffi.Pointer<Utf8> paramsJson,
    );

/// 控制面：本地 TCP + JSON-RPC（MCP/CLI 走同一条通路）。
typedef CControlEndpoint = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);
typedef DartControlEndpoint = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);

typedef CControlStart =
    ffi.Pointer<Utf8> Function(
      Gs3dEnginePtr e,
      ffi.Uint16 port,
      ffi.Pointer<Utf8> endpointPath,
    );
typedef DartControlStart =
    ffi.Pointer<Utf8> Function(
      Gs3dEnginePtr e,
      int port,
      ffi.Pointer<Utf8> endpointPath,
    );

typedef CControlStop = ffi.Void Function(Gs3dEnginePtr e);
typedef DartControlStop = void Function(Gs3dEnginePtr e);

typedef CRequestFrame = ffi.Int32 Function(Gs3dEnginePtr e);
typedef DartRequestFrame = int Function(Gs3dEnginePtr e);

typedef CExternalPresentEnable = ffi.Int32 Function(Gs3dEnginePtr e);
typedef DartExternalPresentEnable = int Function(Gs3dEnginePtr e);

typedef CExternalPresentInfo = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);
typedef DartExternalPresentInfo = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);

typedef CRenderFrameExternal = ffi.Int32 Function(Gs3dEnginePtr e);
typedef DartRenderFrameExternal = int Function(Gs3dEnginePtr e);

typedef CRenderFrameSync = ffi.Int32 Function(Gs3dEnginePtr e);
typedef DartRenderFrameSync = int Function(Gs3dEnginePtr e);

typedef CReadFrameRgba =
    ffi.Int32 Function(
      Gs3dEnginePtr e,
      ffi.Pointer<ffi.Uint8> outRgba,
      ffi.Uint32 maxBytes,
      ffi.Pointer<ffi.Uint32> outW,
      ffi.Pointer<ffi.Uint32> outH,
      ffi.Pointer<ffi.Uint32> outStride,
      ffi.Pointer<ffi.Uint64> outSequence,
    );
typedef DartReadFrameRgba =
    int Function(
      Gs3dEnginePtr e,
      ffi.Pointer<ffi.Uint8> outRgba,
      int maxBytes,
      ffi.Pointer<ffi.Uint32> outW,
      ffi.Pointer<ffi.Uint32> outH,
      ffi.Pointer<ffi.Uint32> outStride,
      ffi.Pointer<ffi.Uint64> outSequence,
    );

typedef CFrameSequence = ffi.Uint64 Function(Gs3dEnginePtr e);
typedef DartFrameSequence = int Function(Gs3dEnginePtr e);

typedef CLastRenderMs = ffi.Double Function(Gs3dEnginePtr e);
typedef DartLastRenderMs = double Function(Gs3dEnginePtr e);

typedef CGetDiagnosticsJson = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);
typedef DartGetDiagnosticsJson = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);

typedef CLastError = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);
typedef DartLastError = ffi.Pointer<Utf8> Function(Gs3dEnginePtr e);

typedef CPointCount = ffi.Uint64 Function(Gs3dEnginePtr e);
typedef DartPointCount = int Function(Gs3dEnginePtr e);

/// 低层动态链接库函数表
class Gs3dBindings {
  final ffi.DynamicLibrary lib;

  late final DartVersion version;
  late final DartLastGlobalError lastGlobalError;
  late final DartCreate create;
  late final DartCreateSimple createSimple;
  late final DartDestroy destroy;
  late final DartLoadDataset loadDataset;
  late final DartLoadSample loadSample;
  late final DartLoadSynthetic loadSynthetic;
  late final DartSetPointBudget setPointBudget;
  late final DartSourcePointCount sourcePointCount;
  late final DartDrawnPointCount drawnPointCount;
  late final DartUnloadDataset unloadDataset;
  late final DartResize resize;
  late final DartSetPointSize setPointSize;
  late final DartSetViewScale setViewScale;
  late final DartSetColormap setColormap;
  late final DartSetPointShape setPointShape;
  late final DartSetBackground setBackground;
  late final DartRenderRgba renderRgba;
  late final DartRequestFrame requestFrame;
  late final DartRenderFrameSync renderFrameSync;
  late final DartExternalPresentEnable externalPresentEnable;
  late final DartExternalPresentInfo externalPresentInfo;
  late final DartRenderFrameExternal renderFrameExternal;
  late final DartReadFrameRgba readFrameRgba;
  late final DartFrameSequence frameSequence;
  late final DartLastRenderMs lastRenderMs;
  late final DartCameraInput cameraInput;
  late final DartResetCamera resetCamera;
  late final DartActionsList actionsList;
  late final DartActionDescribe actionDescribe;
  late final DartActionExecute actionExecute;
  late final DartControlEndpoint controlEndpoint;
  late final DartControlStart controlStart;
  late final DartControlStop controlStop;
  late final int Function(Gs3dEnginePtr) controlQuitRequested;
  late final DartGetDiagnosticsJson getDiagnosticsJson;
  late final DartLastError lastError;
  late final DartPointCount pointCount;

  Gs3dBindings(this.lib) {
    version = lib.lookupFunction<CVersion, DartVersion>('gs3d_engine_version');
    lastGlobalError = lib.lookupFunction<CLastGlobalError, DartLastGlobalError>(
      'gs3d_engine_last_global_error',
    );
    create = lib.lookupFunction<CCreate, DartCreate>('gs3d_engine_create');
    createSimple = lib.lookupFunction<CCreateSimple, DartCreateSimple>(
      'gs3d_engine_create_simple',
    );
    destroy = lib.lookupFunction<CDestroy, DartDestroy>('gs3d_engine_destroy');
    loadDataset = lib.lookupFunction<CLoadDataset, DartLoadDataset>(
      'gs3d_engine_load_dataset',
    );
    loadSample = lib.lookupFunction<CLoadSample, DartLoadSample>(
      'gs3d_engine_load_sample',
    );
    loadSynthetic = lib.lookupFunction<CLoadSynthetic, DartLoadSynthetic>(
      'gs3d_engine_load_synthetic',
    );
    setPointBudget = lib.lookupFunction<CSetPointBudget, DartSetPointBudget>(
      'gs3d_engine_set_point_budget',
    );
    sourcePointCount = lib
        .lookupFunction<CSourcePointCount, DartSourcePointCount>(
          'gs3d_engine_source_point_count',
        );
    drawnPointCount = lib.lookupFunction<CDrawnPointCount, DartDrawnPointCount>(
      'gs3d_engine_drawn_point_count',
    );
    unloadDataset = lib.lookupFunction<CUnloadDataset, DartUnloadDataset>(
      'gs3d_engine_unload_dataset',
    );
    resize = lib.lookupFunction<CResize, DartResize>('gs3d_engine_resize');
    setPointSize = lib.lookupFunction<CSetPointSize, DartSetPointSize>(
      'gs3d_engine_set_point_size',
    );
    setViewScale = lib.lookupFunction<CSetViewScale, DartSetViewScale>(
      'gs3d_engine_set_view_scale',
    );
    setColormap = lib.lookupFunction<CSetColormap, DartSetColormap>(
      'gs3d_engine_set_colormap_index',
    );
    setPointShape = lib.lookupFunction<CSetPointShape, DartSetPointShape>(
      'gs3d_engine_set_point_shape',
    );
    setBackground = lib.lookupFunction<CSetBackground, DartSetBackground>(
      'gs3d_engine_set_background',
    );
    renderRgba = lib.lookupFunction<CRenderRgba, DartRenderRgba>(
      'gs3d_engine_render_rgba',
    );
    requestFrame = lib.lookupFunction<CRequestFrame, DartRequestFrame>(
      'gs3d_engine_request_frame',
    );
    renderFrameSync = lib.lookupFunction<CRenderFrameSync, DartRenderFrameSync>(
      'gs3d_engine_render_frame_sync',
    );
    externalPresentEnable = lib.lookupFunction<CExternalPresentEnable,
        DartExternalPresentEnable>('gs3d_engine_external_present_enable');
    externalPresentInfo = lib.lookupFunction<CExternalPresentInfo,
        DartExternalPresentInfo>('gs3d_engine_external_present_info');
    renderFrameExternal = lib.lookupFunction<CRenderFrameExternal,
        DartRenderFrameExternal>('gs3d_engine_render_frame_external');
    readFrameRgba = lib.lookupFunction<CReadFrameRgba, DartReadFrameRgba>(
      'gs3d_engine_read_frame_rgba',
    );
    frameSequence = lib.lookupFunction<CFrameSequence, DartFrameSequence>(
      'gs3d_engine_frame_sequence',
    );
    lastRenderMs = lib.lookupFunction<CLastRenderMs, DartLastRenderMs>(
      'gs3d_engine_last_render_ms',
    );
    cameraInput = lib.lookupFunction<CCameraInput, DartCameraInput>(
      'gs3d_engine_camera_input',
    );
    resetCamera = lib.lookupFunction<CResetCamera, DartResetCamera>(
      'gs3d_engine_reset_camera',
    );
    actionsList = lib.lookupFunction<CActionsList, DartActionsList>(
      'gs3d_engine_actions_list',
    );
    actionDescribe = lib.lookupFunction<CActionDescribe, DartActionDescribe>(
      'gs3d_engine_action_describe',
    );
    actionExecute = lib.lookupFunction<CActionExecute, DartActionExecute>(
      'gs3d_engine_action_execute',
    );
    controlEndpoint = lib.lookupFunction<CControlEndpoint, DartControlEndpoint>(
      'gs3d_engine_control_endpoint',
    );
    controlStart = lib.lookupFunction<CControlStart, DartControlStart>(
      'gs3d_engine_control_start',
    );
    controlQuitRequested = lib
        .lookupFunction<
          ffi.Int32 Function(Gs3dEnginePtr),
          int Function(Gs3dEnginePtr)
        >('gs3d_engine_control_quit_requested');
    controlStop = lib.lookupFunction<CControlStop, DartControlStop>(
      'gs3d_engine_control_stop',
    );
    getDiagnosticsJson = lib
        .lookupFunction<CGetDiagnosticsJson, DartGetDiagnosticsJson>(
          'gs3d_engine_get_diagnostics_json',
        );
    lastError = lib.lookupFunction<CLastError, DartLastError>(
      'gs3d_engine_last_error',
    );
    pointCount = lib.lookupFunction<CPointCount, DartPointCount>(
      'gs3d_engine_point_count',
    );
  }

  static ffi.DynamicLibrary openLibrary() {
    if (Platform.isAndroid) {
      return ffi.DynamicLibrary.open('libgs3d_ffi.so');
    }
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidates = [
        '$exeDir\\gs3d_ffi.dll',
        // 构建树兜底：原生代码产物在 src/ffi/ 下。
        '../tmp/build-win/src/ffi/Release/gs3d_ffi.dll',
        '../../tmp/build-win/src/ffi/Release/gs3d_ffi.dll',
        'tmp/build-win/src/ffi/Release/gs3d_ffi.dll',
        'build/windows/x64/runner/Release/gs3d_ffi.dll',
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) {
          try {
            return ffi.DynamicLibrary.open(path);
          } catch (_) {}
        }
      }
      return ffi.DynamicLibrary.open('gs3d_ffi.dll');
    }
    if (Platform.isLinux) {
      return ffi.DynamicLibrary.open('libgs3d_ffi.so');
    }
    if (Platform.isMacOS || Platform.isIOS) {
      return ffi.DynamicLibrary.open('libgs3d_ffi.dylib');
    }
    throw UnsupportedError('Unsupported platform: ${Platform.operatingSystem}');
  }
}
