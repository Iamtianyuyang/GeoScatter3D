import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'gs3d_bindings.dart';

/// GeoScatter3D 面向对象引擎封装 (纯净 Dart FFI)
class Gs3dEngine {
  final Gs3dBindings _bindings;
  Gs3dEnginePtr _ptr;
  int _width;
  int _height;
  bool _disposed = false;

  ffi.Pointer<ffi.Uint8>? _rgbaBuffer;
  int _rgbaBufferSize = 0;
  final ffi.Pointer<ffi.Uint32> _outW = calloc<ffi.Uint32>();
  final ffi.Pointer<ffi.Uint32> _outH = calloc<ffi.Uint32>();
  final ffi.Pointer<ffi.Uint32> _outStride = calloc<ffi.Uint32>();
  final ffi.Pointer<ffi.Uint64> _outSequence = calloc<ffi.Uint64>();

  Gs3dEngine._(this._bindings, this._ptr, this._width, this._height);

  /// 将 APK 中的着色器准备为原生核心可读取的文件。
  static Future<Gs3dEngine> createForPlatform({
    int width = 1024,
    int height = 1024,
  }) async {
    String? shaderDir;
    if (Platform.isAndroid) {
      shaderDir =
          await const MethodChannel('com.geoscatter3d.ui_flutter/documents')
              .invokeMethod<String>('prepareEngineShaders')
              .timeout(
                const Duration(seconds: 30),
                onTimeout: () => throw StateError('加载渲染资源超时，请在应用回到前台后重试。'),
              );
      if (shaderDir == null || shaderDir.isEmpty) {
        throw StateError('Android 着色器目录不可用');
      }
    }
    return create(width: width, height: height, shaderDir: shaderDir);
  }

  static Gs3dEngine create({
    int width = 1024,
    int height = 1024,
    String? shaderDir,
    String? preferredGpu,
    bool enableValidation = false,
  }) {
    final bindings = Gs3dBindings(Gs3dBindings.openLibrary());
    final cfg = calloc<Gs3dEngineConfigNative>();
    try {
      cfg.ref.viewportWidth = width;
      cfg.ref.viewportHeight = height;
      cfg.ref.preferredGpuUuid = preferredGpu != null
          ? preferredGpu.toNativeUtf8()
          : ffi.Pointer<Utf8>.fromAddress(0);
      cfg.ref.shaderDir = shaderDir != null
          ? shaderDir.toNativeUtf8()
          : ffi.Pointer<Utf8>.fromAddress(0);
      cfg.ref.enableValidation = enableValidation ? 1 : 0;

      final ptr = bindings.create(cfg);
      if (ptr.address == 0) {
        final err = bindings.lastGlobalError().toDartString();
        throw StateError('单进程引擎启动失败: $err');
      }
      return Gs3dEngine._(bindings, ptr, width, height);
    } finally {
      if (cfg.ref.preferredGpuUuid.address != 0) {
        calloc.free(cfg.ref.preferredGpuUuid);
      }
      if (cfg.ref.shaderDir.address != 0) {
        calloc.free(cfg.ref.shaderDir);
      }
      calloc.free(cfg);
    }
  }

  /// 引擎句柄（不透明指针地址）：仅供平台层把它交回 JNI 附加 surface。
  int get nativeHandle => _disposed ? 0 : _ptr.address;

  int get width => _width;
  int get height => _height;
  bool get isDisposed => _disposed;

  String get version => _bindings.version().toDartString();

  int get pointCount {
    if (_disposed) return 0;
    return _bindings.pointCount(_ptr);
  }

  String get lastError {
    if (_disposed) return '';
    return _bindings.lastError(_ptr).toDartString();
  }

  Map<String, dynamic> get diagnostics {
    if (_disposed) return {};
    final jsonStr = _bindings.getDiagnosticsJson(_ptr).toDartString();
    if (jsonStr.isEmpty) return {};
    try {
      return json.decode(jsonStr) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  int loadSample() {
    _checkDisposed();
    return _bindings.loadSample(_ptr);
  }

  /// 载入内置合成地形（基准/压力测试）：point_count 取接近的完全平方数。
  int loadSynthetic(int pointCount) {
    _checkDisposed();
    return _bindings.loadSynthetic(_ptr, pointCount);
  }

  /// 每帧绘制点预算（0 = 按视口自动）；决定 LOD 选层。
  void setPointBudget(int maxPoints) {
    _checkDisposed();
    _bindings.setPointBudget(_ptr, maxPoints);
  }

  /// 数据集总点数（源）。
  int get sourcePointCount {
    if (_disposed) return 0;
    return _bindings.sourcePointCount(_ptr);
  }

  /// 最近一帧实际绘制点数（LOD 后）。
  int get drawnPointCount {
    if (_disposed) return 0;
    return _bindings.drawnPointCount(_ptr);
  }

  int loadDataset(String path) {
    _checkDisposed();
    final pUtf8 = path.toNativeUtf8();
    try {
      return _bindings.loadDataset(_ptr, pUtf8);
    } finally {
      calloc.free(pUtf8);
    }
  }

  void unloadDataset() {
    if (_disposed) return;
    _bindings.unloadDataset(_ptr);
  }

  void resize(int w, int h) {
    _checkDisposed();
    if (w <= 0 || h <= 0) return;
    if (_width == w && _height == h) return;
    final rc = _bindings.resize(_ptr, w, h);
    if (rc != 0) {
      throw StateError('视口调整失败 (rc=$rc): $lastError');
    }
    _width = w;
    _height = h;
  }

  void cameraInput({
    double rotDx = 0.0,
    double rotDy = 0.0,
    double panDx = 0.0,
    double panDy = 0.0,
    double scrollY = 0.0,
  }) {
    _checkDisposed();
    final rc = _bindings.cameraInput(_ptr, rotDx, rotDy, panDx, panDy, scrollY);
    if (rc != 0) throw StateError('相机输入失败 (rc=$rc): $lastError');
  }

  void resetCamera() {
    _checkDisposed();
    final rc = _bindings.resetCamera(_ptr);
    if (rc != 0) throw StateError('相机复位失败 (rc=$rc): $lastError');
  }

  /// 动作清单：[{name, summary, affinity}]，与 TCP 控制面 / MCP 同源。
  ///
  /// 真正来源是 C++ `ActionRegistry`：这里不维护第二份动作表，也不做语义
  /// 翻译。新增动作只需在 C++ 侧注册，UI 侧自动可见。
  List<Map<String, dynamic>> actionsList() {
    _checkDisposed();
    final envelope = _decodeEnvelope(
      _bindings.actionsList(_ptr).toDartString(),
    );
    if (envelope['ok'] != true) {
      throw StateError('动作清单读取失败: ${envelope['error'] ?? ''}');
    }
    final actions = envelope['actions'];
    if (actions is! List) return const [];
    return [
      for (final action in actions)
        if (action is Map) Map<String, dynamic>.from(action),
    ];
  }

  /// 单个动作的完整描述（含 params_schema / result_schema）。
  Map<String, dynamic> actionDescribe(String name) {
    _checkDisposed();
    final namePtr = name.toNativeUtf8();
    try {
      final envelope = _decodeEnvelope(
        _bindings.actionDescribe(_ptr, namePtr).toDartString(),
      );
      if (envelope['ok'] != true) {
        throw UnsupportedError('${envelope['error'] ?? '未实现的动作: $name'}');
      }
      final action = envelope['action'];
      return action is Map ? Map<String, dynamic>.from(action) : const {};
    } finally {
      calloc.free(namePtr);
    }
  }

  /// 执行一个原子动作，返回统一信封 `{ok, state, warnings, evidence}`。
  ///
  /// 失败时**不抛异常**：调用方按 `code`（unknown_action / invalid_params /
  /// rejected）决定语义，避免靠错误文本匹配。
  Map<String, dynamic> executeAction(
    String name, [
    Map<String, Object?> params = const {},
  ]) {
    _checkDisposed();
    final namePtr = name.toNativeUtf8();
    final paramsPtr = json.encode(params).toNativeUtf8();
    try {
      return _decodeEnvelope(
        _bindings.actionExecute(_ptr, namePtr, paramsPtr).toDartString(),
      );
    } finally {
      calloc.free(namePtr);
      calloc.free(paramsPtr);
    }
  }

  // 仅把地址和可发送的值传给工作 isolate。任务完成前持有引擎的所有权，
  // 避免关窗或切后台在文件读写、全量统计途中释放句柄。
  int _jobs = 0;

  Future<Map<String, dynamic>> executeBackgroundAction(
    String name,
    Map<String, Object?> params,
  ) async {
    _checkDisposed();
    _jobs++;
    try {
      return await _runBackgroundAction(_ptr.address, name, jsonEncode(params));
    } finally {
      if (--_jobs == 0 && _disposed) _destroy();
    }
  }

  static Future<Map<String, dynamic>> _runBackgroundAction(
    int address,
    String name,
    String params,
  ) => Isolate.run(() {
    final bindings = Gs3dBindings(Gs3dBindings.openLibrary());
    final action = name.toNativeUtf8();
    final arguments = params.toNativeUtf8();
    try {
      final raw = bindings.actionExecute(
        ffi.Pointer<Gs3dEngineOpaque>.fromAddress(address),
        action,
        arguments,
      );
      return jsonDecode(raw.toDartString()) as Map<String, dynamic>;
    } finally {
      calloc.free(action);
      calloc.free(arguments);
    }
  });

  /// 当前控制面端点（未启动时 enabled=false）。
  ///
  /// 这是 agent/MCP 的发现入口：拿到 port 后连 127.0.0.1 的 TCP JSON-RPC。
  Map<String, dynamic> controlEndpoint() {
    _checkDisposed();
    return _decodeEnvelope(_bindings.controlEndpoint(_ptr).toDartString());
  }

  /// 启动本地控制面；[port] 为 0 时由系统分配。
  /// [endpointPath] 为 null 时由原生层写 tmp/gs3d-control.json。
  Map<String, dynamic> controlStart({int port = 0, String? endpointPath}) {
    _checkDisposed();
    final pathPtr = endpointPath != null
        ? endpointPath.toNativeUtf8()
        : ffi.Pointer<Utf8>.fromAddress(0);
    try {
      return _decodeEnvelope(
        _bindings.controlStart(_ptr, port, pathPtr).toDartString(),
      );
    } finally {
      if (pathPtr.address != 0) calloc.free(pathPtr);
    }
  }

  /// 停止控制面并删除端点文件（幂等）。
  bool get controlQuitRequested =>
      !_disposed && _bindings.controlQuitRequested(_ptr) != 0;

  void controlStop() {
    if (_disposed) return;
    _bindings.controlStop(_ptr);
  }

  /// 解码统一信封；非法/空响应不得当成成功。
  Map<String, dynamic> _decodeEnvelope(String raw) {
    if (raw.isEmpty) return {'ok': false, 'error': '空的动作响应'};
    try {
      final decoded = json.decode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'ok': false, 'error': '非法动作响应: $raw'};
    } catch (_) {
      return {'ok': false, 'error': '动作响应不是合法 JSON: $raw'};
    }
  }

  void setPointSize(double size) {
    _checkDisposed();
    _bindings.setPointSize(_ptr, size);
  }

  /// 设置「渲染像素 / 逻辑像素」汇率（见 `Config::view_scale`）：
  /// 纹理按物理像素建立时必须告知引擎，否则内核的像素门槛（瓦片投影尺寸、
  /// 底图目标点距、自动点预算）整体偏大，会把瓦片层挤出预算。
  /// 回读路径（逻辑像素渲染）传 1.0。
  void setViewScale(double scale) {
    _checkDisposed();
    if (!scale.isFinite || scale <= 0) return;
    final rc = _bindings.setViewScale(_ptr, scale);
    if (rc != 0) throw StateError('视图像素汇率设置失败 (rc=$rc): $lastError');
  }

  void setColormap(int index) {
    _checkDisposed();
    _bindings.setColormap(_ptr, index);
  }

  void setPointShape(int shape) {
    _checkDisposed();
    _bindings.setPointShape(_ptr, shape);
  }

  void setBackground(double r, double g, double b, [double a = 1.0]) {
    _checkDisposed();
    _bindings.setBackground(_ptr, r, g, b, a);
  }

  /// 渲染一帧离屏 RGBA8，并异步转码为 ui.Image
  ///
  /// 同步兼容路径：会阻塞在原生渲染线程上直到这一帧回读完成。
  /// 交互式前端应改用 [requestFrame] + [readFrame]。
  Future<ui.Image?> renderFrame() async {
    if (_disposed || _width <= 0 || _height <= 0) return null;

    _ensureBuffer(_width * _height * 4);

    final rc = _bindings.renderRgba(
      _ptr,
      _rgbaBuffer!,
      _rgbaBufferSize,
      _outW,
      _outH,
    );
    if (rc != 0) {
      throw StateError('原生帧渲染失败 (rc=$rc): $lastError');
    }

    final rw = _outW.value;
    final rh = _outH.value;
    if (rw <= 0 || rh <= 0 || rw * rh * 4 > _rgbaBufferSize) {
      throw StateError('原生帧尺寸无效: ${rw}x$rh');
    }

    return _decode(rw, rh);
  }

  /// 已发布帧序号；每次成功渲染递增。渲染线程空闲时不变。
  int get frameSequence {
    if (_disposed) return 0;
    return _bindings.frameSequence(_ptr);
  }

  /// 最近一帧在渲染线程上的耗时（毫秒，含 GPU 提交与回读）。
  double get lastRenderMs {
    if (_disposed) return 0;
    return _bindings.lastRenderMs(_ptr);
  }

  /// 请求渲染线程异步绘制一帧（非阻塞，渲染中重复请求会被合并）。
  void requestFrame() {
    _checkDisposed();
    final rc = _bindings.requestFrame(_ptr);
    if (rc != 0) {
      throw StateError('异步帧请求失败 (rc=$rc): $lastError');
    }
  }

  /// 同步绘制一帧：等到渲染线程画完并发布。
  ///
  /// 返回 `true` 表示发布了新帧（应立刻 [readFrame]），`false` 表示画面无变化
  /// （静止跳帧）。失败抛 [StateError]。
  ///
  /// 与 [requestFrame] 的取舍：异步通路是「本帧请求、下帧才读」，每个交互
  /// 白送一个垂直同步；同步通路把这段延迟收回来，代价是阻塞一次绘制。
  /// **只用于回读通路**——纹理呈现通路的 present 有 100 ms 的 acquire 超时，
  /// 同步等它会卡死 UI 线程。
  bool renderFrameSync() {
    _checkDisposed();
    final rc = _bindings.renderFrameSync(_ptr);
    if (rc < 0) {
      throw StateError('同步出帧失败 (rc=$rc): $lastError');
    }
    return rc == 0;
  }

  /*
   * 零拷贝呈现（Windows，可选，默认关闭）。
   *
   * 三步：enable 建可导出图像 → info 取 NT 共享句柄交给平台注册纹理 →
   * 每帧 renderFrameExternal 出帧并直接写进共享纹理。任何一步失败都抛
   * [StateError]，调用方必须退回 RGBA 回读通路。
   */
  void enableExternalPresent() {
    _checkDisposed();
    final rc = _bindings.externalPresentEnable(_ptr);
    if (rc != 0) {
      throw StateError('零拷贝呈现不可用 (rc=$rc): $lastError');
    }
  }

  /// 共享纹理信息：`{ok, width, height, format, shared_handle}`。
  Map<String, dynamic> externalPresentInfo() {
    _checkDisposed();
    return _decodeEnvelope(
      _bindings.externalPresentInfo(_ptr).toDartString(),
    );
  }

  /// 零拷贝通路的每帧入口（出帧 + 写进共享纹理）。
  ///
  /// 返回 true 表示共享纹理已更新；false 表示画面无变化（静止跳帧），
  /// 不必通知合成器重采样。
  bool renderFrameExternal() {
    _checkDisposed();
    final rc = _bindings.renderFrameExternal(_ptr);
    if (rc < 0) {
      throw StateError('零拷贝出帧失败 (rc=$rc): $lastError');
    }
    return rc == 0;
  }

  /// 读取最近完成帧并转码为 ui.Image；尚无帧时返回 null。
  ///
  /// 该调用不触发 Vulkan、也不等待渲染线程，等待代价上限是一次 memcpy。
  Future<ui.Image?> readFrame() async {
    if (_disposed) return null;

    // 首次读取时按已知视口尺寸预分配，避免一次探测往返。
    if (_rgbaBuffer == null && _width > 0 && _height > 0) {
      _ensureBuffer(_width * _height * 4);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final rc = _bindings.readFrameRgba(
        _ptr,
        _rgbaBuffer ?? ffi.nullptr.cast<ffi.Uint8>(),
        _rgbaBufferSize,
        _outW,
        _outH,
        _outStride,
        _outSequence,
      );
      if (rc == -2) return null; // 尚无已完成帧
      if (rc == -1) {
        // 容量不足：ABI 已回填实际宽高，扩容后重试一次。
        final needed = _outW.value * _outH.value * 4;
        if (needed <= 0) {
          throw StateError('原生帧尺寸无效: ${_outW.value}x${_outH.value}');
        }
        _ensureBuffer(needed);
        continue;
      }
      if (rc != 0) {
        throw StateError('读取原生帧失败 (rc=$rc): $lastError');
      }

      final rw = _outW.value;
      final rh = _outH.value;
      if (rw <= 0 || rh <= 0 || rw * rh * 4 > _rgbaBufferSize) {
        throw StateError('原生帧尺寸无效: ${rw}x$rh');
      }
      return _decode(rw, rh);
    }
    throw StateError('原生帧缓冲扩容后仍无法读取: $lastError');
  }

  void _ensureBuffer(int bytes) {
    if (_rgbaBuffer != null && _rgbaBufferSize >= bytes) return;
    if (_rgbaBuffer != null) {
      calloc.free(_rgbaBuffer!);
    }
    _rgbaBufferSize = bytes;
    _rgbaBuffer = calloc<ffi.Uint8>(bytes);
  }

  Future<ui.Image> _decode(int width, int height) {
    /*
     * 直接以本地内存视图交给 Flutter，不再做一次 Dart 侧整帧拷贝。
     *
     * 安全性：_rgbaBuffer 由本对象持有，ABI 的回读在帧通道锁内完成
     * （读到的始终是一帧完整、不会再被改写的图），而这里只是在锁外把
     * 同一块内存交给解码器；解码期间渲染线程写的是它自己的 scratch，
     * 不会碰到这块缓冲。
     */
    final pixels = _rgbaBuffer!.asTypedList(width * height * 4);

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      (image) => completer.complete(image),
    );
    return completer.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_jobs == 0) _destroy();
  }

  void _destroy() {
    _bindings.destroy(_ptr);
    _ptr = ffi.Pointer.fromAddress(0);
    if (_rgbaBuffer != null) {
      calloc.free(_rgbaBuffer!);
      _rgbaBuffer = null;
    }
    calloc.free(_outW);
    calloc.free(_outH);
    calloc.free(_outStride);
    calloc.free(_outSequence);
  }

  void _checkDisposed() {
    if (_disposed) {
      throw StateError('Gs3dEngine has already been disposed.');
    }
  }
}
