import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../theme/app_render_presets.dart';
import '../presentation/analysis_csv.dart';
import '../presentation/viewport_controller.dart';
import 'frame_telemetry.dart';
import 'documents.dart';
import 'gs3d_engine.dart';
import 'present_surface.dart';

/// 基准/压力测试入口：以 --dart-define=GS3D_BENCH_POINTS=10000000 构建，
/// 启动后直接生成该点数的合成地形（用于真机验证千万级数据的 LOD 与帧预算）。
const int kBenchPointCount = int.fromEnvironment('GS3D_BENCH_POINTS');

/// 真机验证入口：`--dart-define=GS3D_BENCH_DATASET=<bundle 路径>`，
/// 直接加载磁盘上的 .gs3d.bundle（带 lod.gs3dlod / tiles.gs3dtiles* 时
/// 走“粗尺度 LOD + 细尺度 tile”路径）。
const String kBenchDatasetPath = String.fromEnvironment('GS3D_BENCH_DATASET');

/// 拾取容差（**逻辑像素**）：手指/鼠标点不精确，按原生 `tolerance` 的语义留一点吸附。
const double logicalPickTolerance = 14;

/// 真机验收：以 --dart-define=GS3D_SURFACE_SMOKE=true 构建，启动后把引擎
/// 句柄交给平台层，用 ImageReader 附加真实 Surface 并 present 若干帧。
const bool kSurfaceSmoke = bool.fromEnvironment('GS3D_SURFACE_SMOKE');

/// 基准专用：启动后向前推进若干次相机缩放（正值放大），
/// 用于在没有双指手势的自动化通道里进入细尺度 tile 区间。
const int kBenchZoomSteps = int.fromEnvironment('GS3D_BENCH_ZOOM');

/// 零拷贝呈现通路的遥测刷新周期（单位：tick）。
/// present 模式下不再逐帧回读像素，HUD 的 fps/绘制点数/LOD 摘要改为周期性
/// 从引擎诊断读取（每 30 tick ≈ 0.5s@60Hz，一次 FFI JSON 往返）。
const int kPresentTelemetryTicks = 30;

/// 唯一视口状态中枢；拥有引擎、帧和控制动作，Widget 不直接执行 FFI。
///
/// 本类是 [ViewportController] 的生产实现：`widgets/`、`layouts/` 只通过
/// 该抽象接口使用它，命令面与 C++ 侧 `ActionRegistry` 保持同名。
class GeoScatter3dService extends ChangeNotifier implements ViewportController {
  GeoScatter3dService({
    Gs3dEngine? engine,
    WorkbenchDocuments? documents,
    Future<Gs3dEngine> Function()? createEngine,
    PresentSurfaceBinder? presentBinder,
  }) : _documents = documents ?? WorkbenchDocuments(),
       _engine = engine,
       _ownsEngine = engine == null,
       _presentBinder = presentBinder ?? defaultPresentSurfaceBinder(),
       _createEngine =
           createEngine ??
           (() => Gs3dEngine.createForPlatform(width: 800, height: 600));

  final Future<Gs3dEngine> Function() _createEngine;
  final PresentSurfaceBinder _presentBinder;
  final bool _ownsEngine;
  Gs3dEngine? _engine;
  bool _disposed = false;
  bool _started = false;
  Timer? _controlTimer;
  bool _ready = false;
  bool _rendering = false;
  bool _paused = false;
  ui.Size? _pendingSize;

  /// 与 [_pendingSize] 一起提交的纹理像素倍率（见 [presentPixelRatioFor]）。
  double _pendingPixelRatio = 1.0;
  ui.Image? _frame;
  String? _error;
  int _pointCount = 0;
  int _sourcePointCount = 0;
  String _lodSummary = '';
  String _debugStats = '';
  Map<String, Object?> _diagnostics = const {};

  /// 数据集名称：只有 native 的 state 里带回来的 path 才算"知道名字"。
  String? _datasetPath;
  int _frameNumber = 0;
  int _lastSequence = 0;
  int _sceneVersion = 0;
  int? _textureId;
  /// 纹理走的是 Windows 零拷贝（引擎写共享纹理 + 平台标记新帧）。
  bool _zeroCopyExternal = false;
  int _presentWidth = 0;
  int _presentHeight = 0;

  /// 已经尝试过零拷贝接管的纹理尺寸（**物理像素**）；尺寸变化（旋转/分屏/
  /// 显示缩放）时再给一次机会。
  (int, int)? _presentAttemptedExtent;

  /// 平台 → Dart 的 Surface 失效/恢复订阅（清单第 1 项）。
  StreamSubscription<PresentSurfaceEvent>? _surfaceEvents;

  /// `attach` 已发出但还没返回（清单第 2 项）：此时 `shutdown` 不能提前释放引擎，
  /// 否则平台层继续用已释放的句柄，而新建出的纹理也没人解绑。
  bool _attachInFlight = false;

  /// 连续 resize 失败次数。失败不能当作已完成（清单第 3 项）：
  /// 尺寸不提交，同尺寸才能重试；连失败到上限才退回升照通路。
  int _resizeFailures = 0;
  static const int kMaxResizeFailures = 3;

  /// 最近一次上报的像素汇率（`_pendingPixelRatio` 会被出帧消费掉，
  /// 而 Surface 恢复时需要按当前尺寸重新建纹理，必须另存一份）。
  double _lastPixelRatio = 1.0;

  /// 已下发给引擎的「渲染像素 / 逻辑像素」汇率（避免每帧重复跨 FFI）。
  double _viewScale = 1.0;
  String? _gpuName;

  /// 帧率/耗时遥测；计时语义全在 FrameTelemetry，本类只转发读数。
  bool _bootLoadedSample = false;
  ui.Size? _viewportLogical;
  PointPick? _pickedPoint;
  ui.Offset? _pickMarker;

  /// 命中序号：同一个屏幕位置重复命中也要能让标记**重播**（清单第 6 项）。
  ///
  /// key 只编坐标时，原位第二次点命中拿到同一个元素，
  /// `TweenAnimationBuilder` 不会重新开始，用户看不到“我刚才点到了”的反馈。
  int _pickMarkerSerial = 0;
  RegionStats? _regionStats;
  final FrameTelemetry _telemetry = FrameTelemetry(
    presentRefreshTicks: kPresentTelemetryTicks,
  );

  @override
  ui.Image? get frame => _frame;
  @override
  String? get error => _error;
  final WorkbenchDocuments _documents;
  String? _retainedImport;
  String? _activeOperation;

  @override
  String? get activeOperation => _activeOperation;

  @override
  bool get ready =>
      _ready && !_disposed && _error == null && _activeOperation == null;

  Future<void> _releaseImport(String? path) async {
    if (path == null) return;
    try {
      await _documents.release(path);
    } catch (error) {
      debugPrint('清理导入缓存失败 $error');
    }
  }

  Future<ActionOutcome?> _withOperation(
    String title,
    Future<ActionOutcome?> Function(Gs3dEngine engine) run,
  ) async {
    if (!ready) return const ActionOutcome.unavailable('请等待当前操作完成');
    _activeOperation = title;
    notifyListeners();
    try {
      return await run(_engine!);
    } on PlatformException catch (error) {
      return ActionOutcome(ok: false, message: error.message ?? '系统文档服务不可用');
    } catch (error) {
      return ActionOutcome(ok: false, message: error.toString());
    } finally {
      _activeOperation = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  Future<ActionOutcome?> openDocument({bool folder = false}) => _withOperation(
    folder ? '选择数据包' : '选择点云文件',
    (engine) async {
      final path = await _documents.pick(folder: folder);
      if (path == null) return null;
      bool retained = false;
      try {
        if (_disposed) return null;
        _activeOperation = '正在读取点云';
        notifyListeners();
        final result = ActionOutcome.fromEnvelope(
          await engine.executeBackgroundAction('dataset.load', {'path': path}),
        );
        if (_disposed || !result.ok) return result;
        final previous = _retainedImport;
        _retainedImport = path;
        retained = true;
        _datasetPath = path;
        _replaceScene(engine);
        if (previous != path) await _releaseImport(previous);
        return result;
      } finally {
        if (!retained) await _releaseImport(path);
      }
    },
  );

  @override
  Future<ActionOutcome?> exportDocument(String format) {
    final label = datasetLabel;
    return _withOperation(
      '导出 ${format.toUpperCase()}',
      (engine) => _documents.export(format, label, (path) async {
        if (_disposed) return const ActionOutcome.unavailable('工作台已关闭');
        return ActionOutcome.fromEnvelope(
          await engine.executeBackgroundAction('dataset.export', {
            'format': format,
            'path': path,
          }),
        );
      }),
    );
  }

  @override
  Future<ActionOutcome?> exportAnalysis() =>
      _withOperation('导出分析 CSV', (_) async {
        final contents = analysisCsv(_pickedPoint, _regionStats);
        if (contents == null) {
          return const ActionOutcome(ok: false, message: '请先拾取一点或统计一个区域');
        }
        return _documents.exportAnalysis(
          datasetLabel,
          contents,
          sourcePath: _datasetPath,
        );
      });

  void _replaceScene(Gs3dEngine engine) {
    _sceneVersion++;
    _pickMarker = null;
    _pickedPoint = null;
    _regionStats = null;
    _refreshDiagnosticsSnapshot(engine);
    _lastSequence = engine.frameSequence;
    final previous = _frame;
    _frame = null;
    previous?.dispose();
    if (_sourcePointCount > 0) engine.requestFrame();
  }

  @override
  int get pointCount => _pointCount;

  /// 数据集总量（源点）；无 LOD 时等于 [pointCount]。
  @override
  int get sourcePointCount => _sourcePointCount;

  @override
  int get sceneVersion => _sceneVersion;

  /// LOD 摘要（源点数远大于绘制量时才非空），用于 HUD 展示缩放后的规模。
  @override
  String get lodSummary => _lodSummary;

  /// 调试用内核选取状态（tile/LOD 合成），`GS3D_DEBUG_CONTROLS` 打开时展示。
  /// 格式：`cover=0 below=1243 tile=357/357 clip=1 lod=2/3`
  @override
  String get debugStats => _debugStats;

  @override
  PointPick? get pickedPoint => _pickedPoint;

  @override
  RegionStats? get regionStats => _regionStats;

  /// 逻辑像素 → 引擎视口像素的比例。
  ///
  /// 零拷贝通路下引擎视口是**物理像素**（交换链尺寸），RGBA 回读通路下是
  /// **逻辑像素**（`_applyViewport(engine, logical, 1.0)`）。原生 `pick_point`
  /// 直接拿 `config_.width/height` 做屏幕投影比较，所以这个比例只能在这里算
  /// 一次；widget 侧再乘一次 dpr 就会出现"150% 缩放时要点在偏移位置才命中"。
  double get _viewportPixelScale {
    final logical = _viewportLogical;
    if (logical == null || logical.width < 1) return 1.0;
    if (_textureId == null) return 1.0;
    return _presentWidth / logical.width;
  }

  @override
  void pickAt(ui.Offset logicalPosition, {required double pixelRatio}) {
    if (!ready) {
      _pickedPoint = null;
      _pickMarker = null;
      notifyListeners();
      return;
    }
    final scale = _viewportPixelScale;
    final tolerance = logicalPickTolerance * scale;
    final outcome = _safeInvoke('pick.point', <String, Object?>{
      'x': logicalPosition.dx * scale,
      'y': logicalPosition.dy * scale,
      'tolerance': tolerance,
    });
    setStateLike(() {
      if (outcome == null) {
        _pickedPoint = null;
        _pickMarker = null;
      } else if (outcome.ok) {
        // 未命中是正常结果：hit=false、point=null，不能当错误显示。
        _pickedPoint = PointPick.fromState(outcome.state);
        // 标记只跟随命中；位置保持逻辑像素，widget 侧不再换算。
        final hit = _pickedPoint!.hit;
        _pickMarker = hit ? logicalPosition : null;
        // 每次命中都是一个新事件（哪怕坐标完全相同）→ 序号单调前进，
        // widget 侧的 key 因此变化，动画才会重播。
        if (hit) _pickMarkerSerial++;
      } else {
        _pickMarker = null;
        _pickedPoint = PointPick.failed(
          outcome.message ?? outcome.code ?? '拾取失败',
        );
      }
    });
  }

  @override
  void clearPick() => setStateLike(() {
    _pickedPoint = null;
    _pickMarker = null;
  });

  @override
  ui.Offset? get pickMarker => _pickMarker;

  @override
  int get pickMarkerSerial => _pickMarkerSerial;

  /// 让**屏幕坐标系的拾取标记**失效（保留面板里的坐标读数）。
  ///
  /// 标记是“当时那次命中在屏幕上的位置”：相机一动、数据集一换，那个屏幕位置
  /// 就不再指向命中的点，继续画就是冒充当前命中点（清单第 6 项）。
  /// 而世界坐标读数仍然有效，所以不能误用 [clearPick] 把两者一起抹掉。
  @override
  void invalidatePickMarker() {
    if (_pickMarker == null) return; // 没标记就不制造无意义的重建
    setStateLike(() {
      _pickMarker = null;
    });
  }

  @override
  Future<void> measureRegion({
    required double minX,
    required double maxX,
    required double minY,
    required double maxY,
  }) async {
    if (_disposed || _activeOperation != null) return;
    if (!ready) {
      setStateLike(() => _regionStats = const RegionStats.failed('引擎尚未就绪'));
      return;
    }
    final params = {'min_x': minX, 'max_x': maxX, 'min_y': minY, 'max_y': maxY};
    if (params.values.any((value) => !value.isFinite)) {
      setStateLike(() => _regionStats = const RegionStats.failed('范围必须为有限数字'));
      return;
    }
    // 原生按块统计源点，等待期间让界面线程继续处理动画与生命周期事件。
    final outcome = await _withOperation('正在统计区域', (engine) async {
      return ActionOutcome.fromEnvelope(
        await engine.executeBackgroundAction('measure.region_stats', params),
      );
    });
    if (_disposed || outcome == null) return;
    setStateLike(() {
      _regionStats = outcome.ok
          ? RegionStats.fromState(outcome.state)
          : RegionStats.failed(outcome.message ?? outcome.code ?? '统计失败');
    });
  }

  /// 统一的"调用 + 安全处理未注册/异常"，返回值可能是 null（引擎不可用）。
  ActionOutcome? _safeInvoke(String action, Map<String, Object?> params) {
    try {
      return invoke(action, params);
    } on Object {
      return null;
    }
  }

  void setStateLike(void Function() mutate) {
    mutate();
    notifyListeners();
  }

  /// 引擎诊断快照（缓存值），结构对齐 `diagnostics.get`。
  @override
  Map<String, Object?> get diagnostics => _diagnostics;
  @override
  int get frameNumber => _frameNumber;
  @override
  double get fps => _telemetry.fps;
  @override
  double get frameTimeMs => _telemetry.frameTimeMs;

  /// 原生渲染线程的帧耗时（毫秒）；与 UI 端解码/绘制解耦。
  @override
  double get renderTimeMs => _telemetry.renderTimeMs;
  @override
  String? get gpuName => _gpuName;

  /// Flutter 纹理 id；null 表示没有零拷贝通路（视图层回退到 RawImage）。
  /// 注意 0 是合法纹理 id，不可用 0 当哨兵值。
  @override
  int? get textureId => _textureId;

  /// 是否已接管为零拷贝呈现（引擎直接 present 到 Flutter 纹理）。
  bool get zeroCopyPresent => _textureId != null;

  /// 当前取帧通路的展示名（HUD/诊断用）。
  @override
  String get renderPath => _textureId != null ? '零拷贝纹理' : 'RGBA 回读';
  @override
  String get status => _error != null ? '引擎失败' : (_ready ? '就绪' : '正在初始化...');

  /// 概览卡/面包屑用的数据集名。
  ///
  /// 身份以**原生一致性快照**（`dataset_kind` + `dataset_name`）为准，不再拿
  /// “本 UI 亲自装载过的那个路径”当真相：那个缓存只在 Dart 自己的 `invoke`
  /// 里更新，外部进程（TCP / MCP）换个数据集后画面已经变了、标签还停在旧名
  /// （清单第 5 项）。认不出米就如实说“未知”，宁可少说不可说谎。
  @override
  String get datasetLabel {
    if (!_ready || _disposed || _error != null) {
      return _error != null ? '引擎不可用' : '正在初始化…';
    }
    // 只读缓存的快照：`build()` 里绝不碰 FFI（R1）。
    final snapshot = diagnostics;
    // C-ABI 快照历史上只发 `ready`，动作快照发 `has_dataset`；两个都认。
    final hasData = snapshot['has_dataset'] ?? snapshot['ready'];
    if (hasData == false) return '未加载';

    final kind = snapshot['dataset_kind'];
    final name = snapshot['dataset_name'];
    if (kind == 'file' && name is String && name.isNotEmpty) return name;
    if (kind == 'sample') return '内置示例';
    if (kind == 'synthetic') return '合成数据（无文件）';
    if (kind is String && kind.isNotEmpty) return '外部加载（名称未知）';

    // 快照里没有身份键 = 引了个旧 DLL（没有 dataset_* 字段）。
    // 此时只能退回到“只有本 UI 亲自装载过才敢报文件名”，
    // 外部加载一律显示未知——这是降级，不是正常路径。
    final path = _datasetPath;
    if (path != null) return baseName(path);
    // 视口里确实有点云，但不是本 UI 装载的（TCP / MCP 加载），如实说明。
    return kBenchDatasetPath.isNotEmpty
        ? baseName(kBenchDatasetPath)
        : (_bootLoadedSample ? '内置示例' : '外部加载（名称未知）');
  }

  @override
  Future<void> initialize({bool loadSample = true}) async {
    if (_disposed || (_started && _error == null)) return;
    final retry = _error != null;
    _started = true;
    _error = null;
    if (retry) notifyListeners();
    try {
      if (_ready && _engine != null) {
        // 渲染失败后重试当前场景，不重载示例或清除用户数据。
        _pendingSize = _viewportLogical;
        _engine!.requestFrame();
        return;
      }
      final engine = _engine ?? await _createEngine();
      if (_disposed) {
        if (_ownsEngine) engine.dispose();
        return;
      }
      _engine = engine;
      // 桌面自动化只在显式开启控制面时轮询，常规运行不需要额外的定时器。
      if (Platform.isWindows &&
          Platform.environment.containsKey('GS3D_CONTROL_PORT')) {
        _controlTimer ??= Timer.periodic(const Duration(milliseconds: 100), (
          timer,
        ) async {
          if (!engine.controlQuitRequested || _activeOperation != null) return;
          timer.cancel();
          shutdown();
          await ServicesBinding.instance.exitApplication(
            ui.AppExitType.required,
          );
        });
      }
      final background = backgroundPresets.first;
      engine.setBackground(background.r, background.g, background.b);
      // 地形色带由低处的青蓝过渡到山顶的暖白。
      engine.setColormap(9);
      engine.setPointSize(2.0);
      final size = _pendingSize;
      final pixelRatio = _pendingPixelRatio;
      _pendingSize = null;
      final logical = size == null ? null : _logicalExtentOf(size);
      if (logical != null) {
        engine.resize(logical.$1, logical.$2);
      }
      if (kBenchDatasetPath.isNotEmpty) {
        // 真机/桌面基准：加载真实 bundle（可能带 LOD + tile sidecar）。
        _datasetPath = kBenchDatasetPath;
        final rc = engine.loadDataset(kBenchDatasetPath);
        if (rc != 0) {
          throw StateError('数据集加载失败 ($rc): ${engine.lastError}');
        }
      } else if (kBenchPointCount > 0) {
        // 压力测试：合成地形代替内置样例，避免依赖真机上的数据集文件。
        final rc = engine.loadSynthetic(kBenchPointCount);
        if (rc != 0) {
          throw StateError('合成基准数据加载失败: ${engine.lastError}');
        }
      } else if (loadSample) {
        _bootLoadedSample = true;
        if (engine.loadSample() != 0) {
          _bootLoadedSample = false;
          throw StateError('样例点云加载失败: ${engine.lastError}');
        }
      }
      _refreshDiagnosticsSnapshot(engine);
      for (var step = 0; step < kBenchZoomSteps; step++) {
        engine.cameraInput(scrollY: 3.0);
      }
      _ready = true;
      _telemetry.start();
      // 必须订阅平台侧的 Surface 失效/恢复：不订阅就等于 Dart 永远以为纹理可用。
      _subscribeSurfaceEvents();
      if (kSurfaceSmoke) {
        unawaited(_runSurfaceSmokeTest(engine));
      }
      // 首帧由渲染线程异步产生；UI 线程不再阻塞在 Vulkan 提交上。
      engine.requestFrame();
      notifyListeners();
      // 已知视口尺寸时立即尝试接管零拷贝通路；否则等首个 tick 拿到尺寸再试。
      if (logical != null) {
        unawaited(
          _tryAttachPresent(
            engine,
            logical: logical,
            physical: _physicalExtentOf(size!, pixelRatio),
            pixelRatio: pixelRatio,
          ),
        );
      }
    } catch (error) {
      _fail(error);
    }
  }

  /// 订阅平台的 Surface 生命周期事件（清单第 1 项）。
  ///
  /// 桌面/测试平台的流是空的，订阅无害；拿不到流（旧实现/平台异常）时
  /// 必须退回升照通路而不是继续假装零拷贝可用——那正是本项要修的错。
  void _subscribeSurfaceEvents() {
    if (_surfaceEvents != null) return;
    try {
      _surfaceEvents = _presentBinder.surfaceEvents.listen(
        _onSurfaceEvent,
        onError: (Object error, StackTrace _) {
          debugPrint('[GS3D] Surface 事件流异常，退回升照通路: $error');
          final engine = _engine;
          if (engine != null) _dropTextureAfterPlatformLoss(engine);
        },
      );
    } catch (error) {
      debugPrint('[GS3D] 平台 Surface 事件不可用，保持回读: $error');
    }
  }

  void _onSurfaceEvent(PresentSurfaceEvent event) {
    if (_disposed) return;
    final engine = _engine;
    if (engine == null) return;
    switch (event.signal) {
      case PresentSurfaceSignal.lost:
        // 平台已经自己解绑了：这里只能本地失效，**不得**再调 binder.detach
        // （那会对一个已经不存在的纹理重复释放）。
        _dropTextureAfterPlatformLoss(engine);
        debugPrint('[GS3D] Surface 暂时失效，已退回 RGBA 回读');
      case PresentSurfaceSignal.restored:
        _restoreSurface(engine, event.textureId);
    }
    notifyListeners();
  }

  /// Surface 重建后的接管。
  ///
  /// 平台带了纹理 id → **认领**它（平台已经把引擎重挂到同一个 producer 上了）；
  /// 没带 id 才自己重新 attach。不这么做就会出现“一次恢复、两次 native attach、
  /// 两个 SurfaceProducer”的真机行为（实测 3 次切换 = 6 次 attach）。
  void _restoreSurface(Gs3dEngine engine, int? platformTextureId) {
    _presentAttemptedExtent = null;
    _resizeFailures = 0;
    if (platformTextureId != null) {
      if (_textureId == platformTextureId) return; // 已经是它，什么都不用做
      _textureId = platformTextureId;
      _telemetry.resetPresentTicks();
      engine.requestFrame();
      debugPrint('[GS3D] 认领平台重建后的纹理: texture=$platformTextureId');
      return;
    }
    final logical = _viewportLogical;
    if (logical != null && _textureId == null) {
      final ratio = _lastPixelRatio;
      unawaited(
        _tryAttachPresent(
          engine,
          logical: _logicalExtentOf(logical),
          physical: _physicalExtentOf(logical, ratio),
          pixelRatio: ratio,
        ),
      );
    }
  }

  /// 纹理在平台侧已经没了：本地一律当它不存在，并把引擎视口退回逻辑像素。
  void _dropTextureAfterPlatformLoss(Gs3dEngine engine) {
    final hadTexture = _textureId != null;
    _textureId = null;
    _zeroCopyExternal = false;
    _presentWidth = 0;
    _presentHeight = 0;
    _presentAttemptedExtent = null;
    if (hadTexture) {
      final logical = _viewportLogical;
      if (logical != null) {
        final (lw, lh) = _logicalExtentOf(logical);
        _applyViewport(engine, (lw, lh), 1.0);
      }
      engine.requestFrame();
    }
  }

  /// 尝试把引擎接管到 Flutter 纹理通路（零拷贝 present）。
  ///
  /// [logical] 是回读通路使用的逻辑像素尺寸，[physical] 是纹理/交换链的物理像素
  /// 尺寸（两者等比例，只差 dpr 倍率）：零拷贝通路必须按物理像素建纹理，否则
  /// 合成器会把逻辑尺寸的纹理放大到屏幕（Tab S7 上 1204×704 → 2560×1600，点阵发软，
  /// 且失去全屏硬件叠加直通：真机同位姿 13.9 ms → 8.3 ms）。
  ///
  /// 接管失败时必须把引擎视口与像素汇率都回退到逻辑像素：否则会留下
  /// 「引擎按物理像素渲染、UI 按逻辑像素回读」的错配（内存与填充率无谓×4.5）。
  ///
  /// 不可用时只记录一次并保持回读路径——不能静默地假装纹理通路可用。
  Future<void> _tryAttachPresent(
    Gs3dEngine engine, {
    required (int, int) logical,
    required (int, int) physical,
    required double pixelRatio,
  }) async {
    if (_disposed) return;
    final (width, height) = physical;
    if (width < 1 || height < 1) return;
    // 同一尺寸只试一次（避免每帧重复往返平台层）；尺寸变化时允许重试。
    if (_presentAttemptedExtent == physical) return;
    _presentAttemptedExtent = physical;
    // 纹理像素与回读像素一致（dpr=1）时无需切换，避免多余的原生调用。
    final switchViewport = physical != logical;
    if (switchViewport) _applyViewport(engine, physical, pixelRatio);
    try {
      _attachInFlight = true;
      /*
       * Windows 零拷贝：先让引擎建可导出图像并取 NT 共享句柄，再把它交给平台
       * 注册成 Flutter 纹理。Android 走原来的 SurfaceProducer 路径（不传句柄）。
       *
       * 拿不到句柄就返回 null，服务层保持回读通路——这是可选优化，不是必须。
       */
      int? sharedHandle;
      if (_presentBinder is WindowsPresentSurfaceBinder) {
        try {
          engine.enableExternalPresent();
          final info = engine.externalPresentInfo();
          final raw = info['shared_handle'];
          if (raw is num && raw != 0) sharedHandle = raw.toInt();
        } catch (error) {
          debugPrint('[GS3D] 零拷贝纹理建立失败，保持 RGBA 回读: $error');
          return;
        }
      }
      final id = await _presentBinder.attach(
        engineHandle: engine.nativeHandle,
        width: width,
        height: height,
        dxgiSharedHandle: sharedHandle,
      );
      _attachInFlight = false;
      if (_disposed || id == null) {
        // 清单第 2 项：关闭发生在 await 期间，但平台**真的**建出了纹理。
        // 必须先把纹理解绑，再释放引擎（nativeClearSurface 需要有效句柄）。
        if (_disposed && id != null) {
          try {
            await _presentBinder.detach(textureId: id);
          } catch (error) {
            debugPrint('[GS3D] 在途 attach 完成后解绑失败: $error');
          }
        }
        if (_disposed) {
          if (_ownsEngine) engine.dispose();
          return;
        }
        if (switchViewport) {
          _applyViewport(engine, logical, 1.0);
        }
        return;
      }
      _textureId = id;
      _presentWidth = width;
      _presentHeight = height;
      /*
       * 记录这条纹理走的是哪条通路：Windows 零拷贝由**引擎**出帧并写进共享
       * 纹理，每帧必须由平台标记新帧；Android 是引擎自己 present 到
       * SurfaceProducer，不需要标记。
       */
      _zeroCopyExternal = sharedHandle != null;
      _resizeFailures = 0;
      _telemetry.resetPresentTicks();
      debugPrint('[GS3D] 零拷贝呈现已接管: texture=$id ${width}x$height');
      notifyListeners();
    } catch (error) {
      _attachInFlight = false;
      if (_disposed) {
        // 没建成纹理就没有需要解绑的东西；引擎可以直接释放。
        if (_ownsEngine) engine.dispose();
        return;
      }
      if (switchViewport) {
        _applyViewport(engine, logical, 1.0);
      }
      debugPrint('[GS3D] 零拷贝纹理不可用，保持 RGBA 回读: $error');
    }
  }

  /// 引擎视口 = 尺寸 + 「渲染像素 / 逻辑像素」汇率，两者必须一起改。
  ///
  /// 内核的像素门槛（瓦片最小投影尺寸 / 底图目标点距 / 自动点预算）按逻辑像素
  /// 标定（见 native `Config::view_scale`）：物理像素交换链不告知汇率的话，视口
  /// 高度 ×dpr 会让投影像素整体放大，选取的瓦片翻几倍 → 撞上预算上限 →
  /// 「全有或全无」把整层瓦片剔掉（真机 10M fov=1.4° 实测整屏空白）。
  ///
  /// 汇率变化时才跨 FFI（这个函数在每次拿到新尺寸时都会调用）。
  void _applyViewport(Gs3dEngine engine, (int, int) extent, double viewScale) {
    engine.resize(extent.$1, extent.$2);
    if (_viewScale == viewScale) return;
    _viewScale = viewScale;
    engine.setViewScale(viewScale);
  }

  /// 平台层烟囱测试：ImageReader Surface → 引擎 present → 回读像素。
  Future<void> _runSurfaceSmokeTest(Gs3dEngine engine) async {
    try {
      final channel = const MethodChannel(
        'com.geoscatter3d.ui_flutter/documents',
      );
      final result = await channel.invokeMethod<Map<Object?, Object?>>(
        'surfaceSmokeTest',
        {'engineHandle': engine.nativeHandle, 'frames': 60},
      );
      debugPrint('[SURFACE_SMOKE] result=$result');
    } catch (error) {
      debugPrint('[SURFACE_SMOKE] failed: $error');
    }
  }

  /// 调试行：把内核的选取状态压成一行可断言文本（Maestro 靠它判断
  /// 「瓦片该不该出现」与「底图为什么变密」）。
  String _formatDebugStats(Map? lod) {
    if (lod == null) return '';
    int intOf(String key) => _readCount(lod[key]) ?? 0;
    int boolOf(String key) => (lod[key] == true) ? 1 : 0;
    return 'cover=${boolOf('tile_cover_view')}'
        ' below=${intOf('tile_below_threshold')}'
        ' clip=${boolOf('tile_clip_active')}'
        ' fully=${boolOf('tiles_fully_resident')}'
        ' skipcov=${boolOf('tile_skipped_by_coverage')}'
        ' tile=${intOf('tile_resident')}/${intOf('tile_needed')}'
        ' lod=${intOf('level_index') + 1}/${intOf('level_count')}'
        ' drawn=$_pointCount';
  }

  static num? _readMetric(Object? value) =>
      value is num && value.isFinite && value >= 0 ? value : null;

  static int? _readCount(Object? value) {
    final metric = _readMetric(value);
    if (metric == null) return null;
    final count = metric.toInt();
    return count == metric ? count : null;
  }

  /// 两个点数 getter 与诊断都同步等待渲染线程。优先用同一份快照，
  /// 旧引擎缺失或损坏的字段才单独回读，合法的 0 表示空场景或尚未绘制。
  void _refreshDiagnosticsSnapshot(Gs3dEngine engine, {bool present = false}) {
    final snapshot = engine.diagnostics;
    final rawLod = snapshot['lod'];
    final lod = rawLod is Map ? rawLod : null;
    _sourcePointCount =
        _readCount(lod?['source_points']) ?? engine.sourcePointCount;
    _pointCount = _readCount(lod?['drawn_points']) ?? engine.drawnPointCount;
    _applyLodSummary(lod);
    _debugStats = _formatDebugStats(lod);
    if (snapshot.isEmpty) return;
    final gpu = snapshot['gpu'];
    final name = gpu is Map ? gpu['name'] : null;
    if (name is String && name.trim().isNotEmpty) _gpuName = name;
    _adoptDiagnostics(snapshot);
    // RGBA 回读以本地出帧节拍为准，只有纹理通路使用引擎帧率。
    if (present) _applyPresentTiming(snapshot);
  }

  /// 采纳一份新的诊断快照；**数据集身份变了**就让屏幕上的拾取标记失效。
  ///
  /// 身份取自原生（dataset_kind / dataset_name / has_dataset），因此外部进程
  /// （TCP/MCP）换数据也能触发；不需要按动作名分支（R2）。
  void _adoptDiagnostics(Map<String, dynamic> next) {
    final previous = _diagnostics;
    _diagnostics = Map<String, Object?>.of(next);
    if (_datasetIdentityDiffers(previous, next)) {
      _pickedPoint = null;
      _regionStats = null;
      _pickMarker = null;
    }
  }

  static bool _datasetIdentityDiffers(Map previous, Map next) {
    // 旧快照根本没带身份键（引的是旧 DLL）时不能把“没键”当成“换了数据”。
    if (next['dataset_kind'] == null && next['dataset_name'] == null) {
      return false;
    }
    bool has(Map m) => (m['has_dataset'] ?? m['ready']) == true;
    return previous['dataset_kind'] != next['dataset_kind'] ||
        previous['dataset_name'] != next['dataset_name'] ||
        has(previous) != has(next);
  }

  void _applyPresentTiming(Map<String, dynamic> diagnostics) {
    final viewport = diagnostics['viewport'];
    final rendered = viewport is Map
        ? _readCount(viewport['frames_rendered'])
        : null;
    _telemetry.applyEngineDiagnostics(
      fps: _readMetric(diagnostics['fps'])?.toDouble(),
      nativeFrameTimeMs: _readMetric(diagnostics['frame_time_ms'])?.toDouble(),
      // 纹理直呈时 RGBA 回读序号不再增长，仅兼容旧引擎时使用。
      frameSequence: rendered ?? _readCount(diagnostics['frame_sequence']),
    );
  }

  void _applyLodSummary(Map? lod) {
    if (lod == null) {
      _lodSummary = '';
      return;
    }
    final source = _sourcePointCount;
    final drawn = _pointCount;
    final tilePoints = _readCount(lod['tile_drawn_points']) ?? 0;
    final tilesResident = _readCount(lod['tile_resident']) ?? 0;
    final tilesNeeded = _readCount(lod['tile_needed']) ?? 0;
    final level = _readCount(lod['level_index']) ?? 0;
    final levels = _readCount(lod['level_count']) ?? 1;

    // 细尺度 tile 生效时：显示“全精度瓦片点数 + 驻留/需求”。
    if (tilesNeeded > 0) {
      final loadCost = _formatLoadCost(lod);
      _lodSummary =
          'tile ${formatPointCount(tilePoints)} 点'
          ' · 驻留 $tilesResident/$tilesNeeded'
          ' · LOD ${level + 1}/$levels'
          '$loadCost';
      return;
    }
    if (levels <= 1 || source <= drawn) {
      _lodSummary = '';
      return;
    }
    final loadSuffix = _formatLoadCost(lod);
    _lodSummary =
        '${formatPointCount(drawn)} / ${formatPointCount(source)} 点'
        ' · LOD ${level + 1}/$levels$loadSuffix';
  }

  /// 建链 + 上传耗时（大数据的加载成本）；小数据不展示。
  static String _formatLoadCost(Map lod) {
    final buildMs = _readMetric(lod['build_ms']) ?? 0;
    final uploadMs = _readMetric(lod['upload_ms']) ?? 0;
    final totalMs = buildMs + uploadMs;
    if (totalMs < 300) return '';
    return ' · 加载 ${(totalMs / 1000).toStringAsFixed(1)}s';
  }

  /// 中文数量级压缩（HUD 宽度有限）：1000 万 / 1.2 亿。
  @visibleForTesting
  static String formatPointCount(int value) {
    if (value >= 100000000) {
      return '${(value / 100000000).toStringAsFixed(1)} 亿';
    }
    if (value >= 10000) {
      final scaled = value / 10000;
      return '${scaled.toStringAsFixed(scaled >= 100 ? 0 : 1)} 万';
    }
    return '$value';
  }

  void _fail(Object error) {
    if (_disposed) return;
    _error = error.toString();
    notifyListeners();
  }

  /// build 仅提交几何信息；原生 resize 合并到下一次渲染，避免同步 FFI。
  ///
  /// [pixelRatio] 是设备 dpr（`MediaQuery.devicePixelRatioOf`）：零拷贝通路的纹理
  /// 按 `逻辑尺寸 × dpr` 建，与物理屏幕 1:1；回读通路仍按逻辑像素渲染。
  @override
  void requestSize(ui.Size size, {double pixelRatio = 1.0}) {
    if (_viewportLogical == size &&
        _lastPixelRatio == presentPixelRatioFor(pixelRatio)) {
      return;
    }
    if (!_disposed &&
        size.width.isFinite &&
        size.height.isFinite &&
        size.width >= 1 &&
        size.height >= 1) {
      // 这里可由 LayoutBuilder 调用，延后通知，避免在布局中同步触发重建。
      if (_pickMarker != null) {
        _pickMarker = null;
        _notifyStateChanged();
      }
      _pendingSize = size;
      _pendingPixelRatio = presentPixelRatioFor(pixelRatio);
      _lastPixelRatio = _pendingPixelRatio;
      // `_pendingSize` 会在出帧时被消费掉，而拾取换算需要"当前视口到底是多大"，
      // 所以另存一份不消费的最新值。
      _viewportLogical = size;
    }
  }

  /// 逻辑视口尺寸 → 整数像素尺寸（至少 1×1）。
  static (int, int) _logicalExtentOf(ui.Size size) =>
      (math.max(1, size.width.toInt()), math.max(1, size.height.toInt()));

  /// 逻辑视口尺寸 → 纹理/交换链的物理像素尺寸。
  static (int, int) _physicalExtentOf(ui.Size size, double pixelRatio) {
    final ratio = pixelRatio.isFinite && pixelRatio > 0 ? pixelRatio : 1.0;
    return (
      math.max(1, (size.width * ratio).round()),
      math.max(1, (size.height * ratio).round()),
    );
  }

  @override
  void setPaused(bool paused) {
    _paused = paused;
    // 暂停时停表丢弃窗口：否则恢复后的首帧会把整段后台时间算进 fps 分母。
    if (paused) {
      _telemetry.pause();
    } else {
      _telemetry.resume();
    }
  }

  /// 每帧 ticker：零拷贝通路下只推帧 + 周期刷遥测；否则走序号驱动的回读。
  ///
  /// 旧实现把整个 Vulkan 提交 + 回读（~20ms）按死在 UI isolate 上，
  /// 手势与动画都要等它；回读路径仍只做一次 memcpy + 解码，
  /// present 路径则完全不做像素回读。
  @override
  Future<void> renderNextFrame() async {
    if (!ready || _rendering || _paused) return;
    _rendering = true;
    try {
      final size = _pendingSize;
      final pixelRatio = _pendingPixelRatio;
      _pendingSize = null;

      // ① 零拷贝通路：引擎直接 present 到 Flutter 纹理，不碰像素。
      //    此时 frameSequence 不再递增（present 模式不发布回读帧），
      //    若沿用序号驱动会导致本函数永不取帧、HUD 僵死。
      final textureId = _textureId;
      if (textureId != null) {
        if (size != null) {
          final (width, height) = _physicalExtentOf(size, pixelRatio);
          await _resizePresentSurface(width, height, pixelRatio);
          if (!ready || _paused) return;
        }
        // 同一渲染队列按序执行。先读已完成帧，避免同步诊断等待刚入队的 present。
        final refresh = _telemetry.onPresentTick();
        if (refresh) _refreshDiagnosticsSnapshot(_engine!, present: true);
        if (_zeroCopyExternal) {
          /*
           * Windows 零拷贝：引擎出帧并直接写进共享纹理，然后必须由平台标记
           * 新帧，否则合成器一直显示第一帧。失败即退回回读通路，不能崩。
           */
          try {
            if (_engine!.renderFrameExternal()) {
              _presentBinder.markFrame(textureId);
            }
          } catch (error) {
            debugPrint('[GS3D] 零拷贝出帧失败，退回 RGBA 回读: $error');
            _zeroCopyExternal = false;
            _fallbackToReadback(_engine!, '零拷贝出帧失败: $error');
            return;
          }
        } else {
          _engine!.requestFrame();
        }
        if (refresh) {
          _frameNumber++;
          notifyListeners();
        }
        return;
      }

      if (size != null) {
        final logical = _logicalExtentOf(size);
        _applyViewport(_engine!, logical, 1.0);
        // 拿到真实视口尺寸后才尝试接管纹理通路（成功后下一 tick 走 ①）。
        if (_textureId == null) {
          await _tryAttachPresent(
            _engine!,
            logical: logical,
            physical: _physicalExtentOf(size, pixelRatio),
            pixelRatio: pixelRatio,
          );
          if (!ready || _paused) return;
          if (_textureId != null) {
            _engine!.requestFrame();
            return;
          }
          // 到这里说明未接管：[_tryAttachPresent] 已把引擎视口回退到逻辑像素
          // （换进物理像素再失败时会留下“引擎物理、UI 逻辑”的 4.5× 错配）。
        }
      }

      /*
       * 回读通路改成**同帧出帧**。
       *
       * 旧实现是「本 tick 只 requestFrame()，下个 tick 才 readFrame()」：
       * 请求投递到渲染线程后，本帧拿不到像素，必须等下一个垂直同步。于是
       * 指针事件 → 画面之间恒定多出 16.7 ms（60 Hz），拖动时模型总比光标
       * 慢一拍——这正是「感觉不到流畅」里最直观的那部分。
       *
       * 现在同一 tick 内同步画完再读：少一个垂直同步，UI 线程只多阻塞一次
       * 绘制（1196×591 实测 1.4 ms）。静止时 renderFrameSync() 返回 false，
       * 一个像素都不画，停表逻辑（B2b）不受影响。
       */
      /*
       * 同步画一帧，但**仍然按帧序号判断有没有新帧**。
       *
       * 为什么不能只看 renderFrameSync 的返回值：换场景/改参数时服务会
       * `requestFrame()` 紧急预约一帧（见 _replaceScene），那帧可能已经由
       * 异步通路发布；此时同步出帧按「场景版本未变」跳过，但帧是新的。
       * 只看返回值就会把这一帧永久丢掉——画面停在旧内容上。
       */
      _engine!.renderFrameSync();
      final sequence = _engine!.frameSequence;
      if (sequence == _lastSequence) {
        return;  // 画面确实无变化
      }

      final version = _sceneVersion;
      final next = await _engine!.readFrame();
      // 解码让出事件循环时用户可能已经切换数据集。
      if (_disposed || version != _sceneVersion) {
        next?.dispose();
        return;
      }
      if (next == null) return;

      _lastSequence = sequence;
      final previous = _frame;
      _frame = next;
      // 帧间隔反映渲染线程的真实出帧节拍（含 GPU 提交与回读）。
      _telemetry.onFramePublished(nativeRenderMs: _engine!.lastRenderMs);
      _frameNumber++;
      // LOD 层随视口/预算变化：每 30 帧刷新一次规模读数（避免每帧 JSON 开销）。
      if (previous == null || _frameNumber % 30 == 0) {
        _refreshDiagnosticsSnapshot(_engine!);
      }
      // 每帧刷新界面读数。曾试过把它拆成"帧通道 + 节流状态通道"（F3），
      // 8 轮配对交错实测交互态只有 +3.6%（门槛 ≥5%），静止态的收益又已由
      // 停表（B2b）拿到，因此回滚；而且那次拆分还引入过"动作不刷新界面"的回归。
      notifyListeners();
      previous?.dispose();
      // 不再预约下一帧：下一个 tick 会自己同步出帧。预约反而会多画一帧、
      // 把这一帧刚省下的延迟又还回去。
    } catch (error) {
      _fail(error);
    } finally {
      _rendering = false;
    }
  }

  /// 视口尺寸变化（旋转/分屏）：纹理 Surface 与交换链需要一起改。
  ///
  /// 入参是**物理像素**尺寸（见 [PresentSurfaceBinder.attach]）与对应的像素汇率：
  /// 引擎的相机 aspect 与瓦片/LOD 的像素门槛都以纹理像素为基准，两者必须同坐标系。
  Future<void> _resizePresentSurface(
    int width,
    int height,
    double pixelRatio,
  ) async {
    if (width < 1 || height < 1) return;
    final engine = _engine;
    final textureId = _textureId;
    if (engine == null || textureId == null) return;
    final unchanged = width == _presentWidth && height == _presentHeight;
    // 汇率变了（显示缩放）即使尺寸没变也要下发一次。
    if (unchanged && _viewScale == pixelRatio) return;
    // 上一个**已被平台确认**的状态，失败时退回它。
    final previousExtent = (_presentWidth, _presentHeight);
    final previousScale = _viewScale;
    try {
      // 引擎侧只需同步相机宽高比、像素汇率与离屏尺寸；交换链由平台层重建。
      _applyViewport(engine, (width, height), pixelRatio);
      if (unchanged) {
        // 只是汇率变了：不需要重建交换链，成功即提交。
        _presentWidth = width;
        _presentHeight = height;
        _resizeFailures = 0;
        return;
      }
      await _presentBinder.resize(
        textureId: textureId,
        width: width,
        height: height,
      );
      if (_disposed || textureId != _textureId) return;
      // 清单第 3 项：只有平台真的重建成功才提交尺寸。
      // 旧写法在 await **之前**就写了 _presentWidth/_presentHeight，于是失败后
      // 同尺寸请求命中 unchanged 提前返回，画面永久停在旧尺寸且永不重试。
      _presentWidth = width;
      _presentHeight = height;
      _resizeFailures = 0;
    } catch (error) {
      if (_disposed || textureId != _textureId) return;
      _resizeFailures++;
      // 失败：尺寸与引擎视口一起退回上一个确认态，同尺寸才能重试。
      _applyViewport(engine, previousExtent, previousScale);
      debugPrint(
        '[GS3D] 纹理尺寸更新失败($_resizeFailures/$kMaxResizeFailures): $error',
      );
      if (_resizeFailures >= kMaxResizeFailures) {
        // 反复重建不成：正经退回 RGBA 回读，不抱着坑的 Surface 假装零拷贝。
        _fallbackToReadback(engine, '连续 $_resizeFailures 次 resize 失败');
        _resizeFailures = 0;
        notifyListeners();
      } else {
        // 布局不变时 Flutter 不一定重建；下一帧主动重试，同时保留更新的转屏请求。
        _pendingSize ??= _viewportLogical;
      }
    }
  }

  /// 主动放弃零拷贝通路，回到 RGBA 回读。
  ///
  /// 与“平台报告失效”的区别在于要不要调 [PresentSurfaceBinder.detach]：
  /// 失效时纹理已经被合成器收走，再 detach 就是重复释放；
  /// 而这里纹理**还在**，必须让平台层正常解绑（它同时会 nativeClearSurface）。
  void _fallbackToReadback(Gs3dEngine engine, String reason) {
    final textureId = _textureId;
    _dropTextureAfterPlatformLoss(engine);
    if (textureId != null) {
      unawaited(
        _presentBinder.detach(textureId: textureId).catchError((Object error) {
          debugPrint('[GS3D] 退回回读时解绑纹理失败: $error');
        }),
      );
    }
    debugPrint('[GS3D] 已退回 RGBA 回读: $reason');
  }

  /// 执行一个原子动作并返回统一结果（**不抛异常**）。
  ///
  /// 动作表与参数校验的唯一真相在 C++ `ActionRegistry`（见
  /// `docs/architecture-target.md`）：本方法只做三件事，不含任何动作语义：
  /// 1. 引擎不可用 -> `engine_unavailable`（明确失败，不静默成功）；
  /// 2. 拦住非有限数值（NaN/Inf 不许穿过 ABI，数组元素也查）；
  /// 3. 把 native 信封原样转成 [ActionOutcome]，`state` 即回读后的权威值。
  @override
  ActionOutcome invoke(
    String action, [
    Map<String, Object?> params = const {},
  ]) {
    if (!ready) {
      return const ActionOutcome.unavailable('引擎尚未就绪');
    }
    final bad = _firstNonFinite(params);
    if (bad != null) {
      return ActionOutcome(
        ok: false,
        code: 'invalid_params',
        message: '参数 $bad 必须是有限值',
      );
    }
    final outcome = ActionOutcome.fromEnvelope(
      _engine!.executeAction(action, params),
    );
    // 工具栏复位、切换正交方向和调整几何也会使原屏幕位置失效。
    // 原始世界坐标仍在分析面板中保留，纯配色变更不移动标记。
    if (outcome.ok &&
        (action.startsWith('camera.') ||
            const {
              'render.set_height_source',
              'render.set_height_exaggeration',
              'render.set_value_clip',
              'render.set_view_scale',
            }.contains(action))) {
      _pickMarker = null;
    }
    if (outcome.ok && action.startsWith('render.')) {
      _refreshDiagnosticsSnapshot(_engine!);
    }
    // 只看 native 回读的 state：目前只有 dataset.load 的 state 带 path，
    // 因此"知道名字"当且仅当引擎亲自告诉过我们路径。不按动作名分支，
    // 卸载后 has_dataset 变 false，[datasetLabel] 自然回到"未加载"。
    final path = outcome.state['path'];
    if (outcome.ok &&
        path is String &&
        path.isNotEmpty &&
        action == 'dataset.load') {
      _datasetPath = path;
    }
    if (outcome.ok &&
        const {
          'dataset.load',
          'dataset.unload',
          'dataset.load_sample',
          'dataset.load_synthetic',
        }.contains(action)) {
      _replaceScene(_engine!);
      if (action != 'dataset.load') {
        _datasetPath = null;
        unawaited(_releaseImport(_retainedImport));
        _retainedImport = null;
      }
    }
    // 动作可能改了引擎状态（点大小、色表、数据集、相机、瓦片缓存…），界面必须刷新。
    //
    // 为什么不能"等下一帧顺带刷新"：静止跳帧（B2/B2b）之后画面不动时**不再出帧**，
    // 而 F3 也把帧通知从状态通道摘掉了 —— 于是"点一下没反应，过一会儿才跳"，
    // 这就是用户说的界面逻辑混乱。帧节流只管**帧派生读数**（fps/帧耗时/绘制点数），
    // 不管动作驱动的状态。
    //
    // 也不按动作名分支（R2：动作语义只有一份真相，且在 C++）：任何 invoke 都通知，
    // 只读动作多通知一次的代价由合并兜住。
    _notifyStateChanged();
    return outcome;
  }

  bool _stateNotifyScheduled = false;

  /// 把同一个事件循环内的多次动作合并成一次通知。
  ///
  /// 拖拽/滚轮会连发多次 `camera.input`；逐次通知等于把 F3 省掉的面板重建还回来。
  /// 合并后上限是"每一帧一次"，且只在真的有动作时发生。
  void _notifyStateChanged() {
    if (_disposed || _stateNotifyScheduled) return;
    _stateNotifyScheduled = true;
    scheduleMicrotask(() {
      _stateNotifyScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  /// [invoke] 的抛异常便捷壳：手势/滚轮这类不消费回包的调用用它。
  ///
  /// 只做 `code` -> Dart 异常类型的映射，不靠错误文本匹配；语义仍来自 C++。
  @override
  void executeAction(String action, [Map<String, Object?> params = const {}]) {
    if (!ready) throw StateError('引擎尚未就绪');
    // 手势位移是逻辑像素，相机按实际视口高度计算角度和距离。缩放量没有单位。
    final scale = _viewportPixelScale;
    if (action == 'camera.input' && scale != 1) {
      params = Map.of(params);
      for (final key in const ['rotDx', 'rotDy', 'panDx', 'panDy']) {
        final delta = params[key];
        if (delta is num) params[key] = delta * scale;
      }
    }
    final outcome = invoke(action, params);
    if (outcome.ok) return;
    final message = outcome.message ?? '动作被拒绝: $action';
    switch (outcome.code) {
      case 'unknown_action':
        throw UnsupportedError(message);
      case 'invalid_params':
        throw ArgumentError(message);
      default:
        throw StateError(message);
    }
  }

  /// 从路径里取文件名，**同时**支持 `\`（Windows）与 `/`（POSIX）。
  ///
  /// 这里曾经写成 `path.replaceAll(r'', '/')`：空模式在**每两个字符之间**都匹配，
  /// 于是 `C:\data\demo.gs3d` 变成 `/C/:/\/d/a/t/a/...`，插完必然以 `/` 结尾，
  /// `lastIndexOf('/')` 落在末尾 → 名字是空串 → 旧代码回退返回**整条原始路径**，
  /// 数据集标签因此永远显示完整路径（清单第 4 项）。
  ///
  /// 作者本意几乎肯定是 `r'\'`——但 `r'\'` 在 Dart 里是**未终止的字符串**（编译不过），
  /// 于是很可能是被“改成能编译”的 `r''`，把编译错误换成了静默语义错误。
  /// 分隔符一律用字符类 `[\\/]` 表达，不要再靠 raw 字符串里的反斜杠。
  @visibleForTesting
  static String baseName(String path) {
    final index = path.lastIndexOf(_pathSeparatorPattern);
    if (index < 0) return path; // 没有分隔符：本身就是名字（包含空串）
    final name = path.substring(index + 1);
    if (name.isNotEmpty) return name;
    // 尾部分隔符（`C:\data\subdir\`）：退回上一段，取目录名而不是显示整条路径。
    final parent = path.substring(0, index);
    return parent.isEmpty ? path : baseName(parent);
  }

  /// Windows 与 POSIX 两种分隔符（见 [baseName]）。
  static final RegExp _pathSeparatorPattern = RegExp(r'[\\/]');

  /// 递归找第一个非有限数值（数组参数如 `camera.look_at.position` 也要拦住）。
  static String? _firstNonFinite(Map<String, Object?> params) {
    String? walk(Object? value, String path) {
      if (value is num) {
        return value is double && !value.isFinite ? path : null;
      }
      if (value is List) {
        for (var index = 0; index < value.length; index++) {
          final bad = walk(value[index], '$path[$index]');
          if (bad != null) return bad;
        }
        return null;
      }
      if (value is Map) {
        for (final entry in value.entries) {
          final bad = walk(entry.value, '$path.${entry.key}');
          if (bad != null) return bad;
        }
      }
      return null;
    }

    for (final entry in params.entries) {
      final bad = walk(entry.value, entry.key);
      if (bad != null) return bad;
    }
    return null;
  }

  @override
  void shutdown() {
    if (_disposed) return;
    _disposed = true;
    _controlTimer?.cancel();
    unawaited(_releaseImport(_retainedImport));
    _retainedImport = null;
    _telemetry.stop();
    final engine = _engine;
    _engine = null;
    _frame?.dispose();
    _frame = null;
    final textureId = _textureId;
    _textureId = null;
    _zeroCopyExternal = false;
    unawaited(_surfaceEvents?.cancel());
    _surfaceEvents = null;
    if (_attachInFlight) {
      // 在途 attach 的收尾交给它的 continuation：先解绑平台刚建出的纹理，
      // 再释放引擎（清单第 2 项）。现在释放就是让平台继续用已释放的句柄。
      // 代价：平台 future 永不返回时引擎会泄漏——比 use-after-free 可接受，
      // 写下是为了不要让人以为这里少写了逻辑。
      return;
    }
    // 必须在释放引擎之前解除纹理通路：nativeClearSurface 需要有效句柄。
    unawaited(_releasePresent(engine, textureId));
  }

  Future<void> _releasePresent(Gs3dEngine? engine, int? textureId) async {
    if (textureId != null) {
      try {
        await _presentBinder.detach(textureId: textureId);
      } catch (error) {
        debugPrint('[GS3D] 释放零拷贝纹理失败: $error');
      }
    }
    if (_ownsEngine) engine?.dispose();
  }

  @override
  void dispose() {
    shutdown();
    super.dispose();
  }
}
