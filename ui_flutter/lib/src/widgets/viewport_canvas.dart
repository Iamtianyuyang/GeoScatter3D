import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../presentation/viewport_controller.dart';
import '../presentation/viewport_debug_config.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'workbench_notice.dart';
import 'workbench_surface.dart';
import 'shell_chrome.dart';

/// 视口只投影服务状态并转发输入；不直接调度原生引擎。
///
/// 依赖面收紧到 [ViewportController]：本文件不再引用 `ffi/` 下的任何类型，
/// 也不负责创建/释放实现（所有权在组合根或 MainShell）。
class ViewportCanvas extends StatefulWidget {
  final ViewportController service;
  final bool autoLoadSample;
  final bool embedded;
  final EdgeInsets controlInsets;

  const ViewportCanvas({
    super.key,
    required this.service,
    this.autoLoadSample = true,
    this.embedded = false,
    this.controlInsets = EdgeInsets.zero,
  });

  @override
  State<ViewportCanvas> createState() => _ViewportCanvasState();
}

class _ViewportCanvasState extends State<ViewportCanvas>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final ViewportController _service;
  late final Ticker _ticker;
  double _lastScale = 1;
  int? _mousePanPointer;

  void _finishPointer(PointerEvent event) {
    if (event.pointer == _mousePanPointer) _mousePanPointer = null;
  }

  /*
   * 静止时停表（B2b）。实测：引擎已经不做任何事（B2 后 idle_fps=0）时，
   * 只要这个 Ticker 还活着，框架每个 vsync 都会调度一帧，整个进程仍占
   * ~30% 单核；把窗口最小化后降到 0.26% —— 说明那 30% 是“空转的帧调度”，
   * 不是引擎也不是 renderNextFrame 本身的工作量。
   *
   * 停机不等于没人拉帧：停表期间由心跳 Timer 继续拉，因此控制面（MCP / CLI）
   * 从外部改场景也能在心跳周期内被拉到，不会“外面改了画面不动”。
   */
  static const int _idleTicksToPause = 3;
  static const Duration _idleHeartbeat = Duration(milliseconds: 150);
  int _idleTicks = 0;
  int _lastFrameNumber = 0;
  Timer? _idlePumpTimer;

  /*
   * 相机输入的逐帧合并。
   *
   * 为什么需要它：Windows 上鼠标以 500–1000 Hz 上报，一次拖拽每秒会产生
   * 上千个 pointer 事件。每个事件都同步穿一次 FFI（JSON 编码 → 跨线程 invoke
   * → 解码 state），光这一项就能吃掉几个百分点的 UI 线程预算，而画面上本来
   * 一个 vsync 只可能显示一个增量。
   *
   * 合并**不增加延迟**：攒下来的量在下一个 tick 开头一次下发，而那一帧本来就是
   * 第一个可能显示它的帧。语义也完全等价——旋转/平移角度是线性可加的
   * （见 CameraController 的增量实现），滚轮是对数可加的。
   */
  double _pendingRotDx = 0.0;
  double _pendingRotDy = 0.0;
  double _pendingPanDx = 0.0;
  double _pendingPanDy = 0.0;
  double _pendingScroll = 0.0;
  bool _pendingRotate = false;
  bool _pendingPan = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service;
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_onTick)..start();
    // 服务通知既覆盖状态变更，也覆盖每帧发布（F3 回滚后回到单通道）；
    // 停表期间心跳拉到新帧时，正是这条通知把帧泵恢复成满速。
    _service.addListener(_resumePump);
    _lastFrameNumber = _service.frameNumber;
    // 已注入的引擎可能同步就绪。等待首次布局提交尺寸后再通知外层控件。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_service.initialize(loadSample: widget.autoLoadSample));
      }
    });
  }

  void _onTick(Duration elapsed) {
    // 先下发上一帧累积的相机输入，再出帧——否则这一帧画的还是旧相机。
    _flushCameraInput();
    _service.renderNextFrame();
    final advanced = _service.frameNumber != _lastFrameNumber;
    if (advanced) {
      _idleTicks = 0;
      _lastFrameNumber = _service.frameNumber;
      return;
    }
    /*
     * 只在“确实出过帧”之后才计静止。否则一个从不推进 frameNumber 的
     * 替身（测试里的 FakeViewport）会被当成“画面静止”，把帧泵停掉并起一个
     * 周期 Timer——测试环境里凭空多出常驻定时器，而且“从未出帧”与
     * “出完帧后静止”本来就是两回事。
     */
    if (_service.frameNumber <= 0) {
      return;
    }
    _idleTicks += 1;
    if (_idleTicks >= _idleTicksToPause) {
      _pausePump();
    }
  }

  void _pausePump() {
    if (_ticker.isActive) {
      _ticker.stop();
    }
    _idlePumpTimer ??= Timer.periodic(_idleHeartbeat, (_) {
      _flushCameraInput();
      _service.renderNextFrame();
      if (_service.frameNumber != _lastFrameNumber) {
        // 心跳真的拉到了新帧（典型：控制面从外部改了相机/参数）→ 回到满速。
        _resumePump();
      }
    });
  }

  void _resumePump() {
    _idleTicks = 0;
    _lastFrameNumber = _service.frameNumber;
    _idlePumpTimer?.cancel();
    _idlePumpTimer = null;
    if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _action(String action, [Map<String, double> values = const {}]) {
    // 输入先恢复满速帧泵：即使服务侧还没 ready，也不能因为并停表而漏掉这一动作的回读。
    _resumePump();
    if (!_service.ready || _service.diagnostics['has_dataset'] == false) return;
    try {
      _service.executeAction(action, values);
    } catch (error) {
      WorkbenchNotice(error.toString(), error: true).dispatch(context);
    }
  }

  /// 相机交互的统一入口：先让屏幕上的拾取标记失效，再下发手势。
  ///
  /// 标记记的是“当时那次命中的屏幕位置”，视角一变它就不再指向那个点
  /// （清单第 6 项）。做成入口而不是在每处手势里各调一次 invalidate：
  /// 后者靠人记得，新增一个相机入口就可能漏一个。
  void _cameraInput([Map<String, double> values = const {}]) {
    _service.invalidatePickMarker();
    _action('camera.input', values);
  }

  /// 累积一次相机输入，等本帧 tick 再统一下发（见 [_pendingRotDx] 的注释）。
  void _queueCameraInput({
    double rotDx = 0.0,
    double rotDy = 0.0,
    double panDx = 0.0,
    double panDy = 0.0,
    double scroll = 0.0,
  }) {
    if (!_service.ready) return;
    _resumePump();
    _service.invalidatePickMarker();
    _pendingRotDx += rotDx;
    _pendingRotDy += rotDy;
    _pendingPanDx += panDx;
    _pendingPanDy += panDy;
    _pendingScroll += scroll;
    if (rotDx != 0.0 || rotDy != 0.0) _pendingRotate = true;
    if (panDx != 0.0 || panDy != 0.0) _pendingPan = true;
  }

  /// 把累积的相机输入合并成**一次** `camera.input`。
  ///
  /// 原生侧旋转/平移是排他语义（rotate 与 pan 不能同时为真），所以两类手势
  /// 并存时按「谁先开始」只发一个：三指缩放期间同时拖动的场景极少，而发两次
  /// 会被原生拒绝（invalid_params），那才是真的丢输入。
  void _flushCameraInput() {
    if (!_pendingRotate && !_pendingPan && _pendingScroll == 0.0) return;
    final rotDx = _pendingRotDx;
    final rotDy = _pendingRotDy;
    final panDx = _pendingPanDx;
    final panDy = _pendingPanDy;
    final scroll = _pendingScroll;
    final rotate = _pendingRotate;
    final pan = _pendingPan;
    _pendingRotDx = 0.0;
    _pendingRotDy = 0.0;
    _pendingPanDx = 0.0;
    _pendingPanDy = 0.0;
    _pendingScroll = 0.0;
    _pendingRotate = false;
    _pendingPan = false;

    final values = <String, double>{};
    if (pan && !rotate) {
      values['panDx'] = panDx;
      values['panDy'] = panDy;
    } else if (rotate) {
      values['rotDx'] = rotDx;
      values['rotDy'] = rotDy;
    }
    if (scroll != 0.0) values['scrollY'] = scroll;
    _action('camera.input', values);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _service.setPaused(state != AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) {
      // 从后台回来：交换链/尺寸可能已变，必须重新满速拉帧。
      _resumePump();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idlePumpTimer?.cancel();
    _service.removeListener(_resumePump);
    _ticker.dispose();
    // 生命周期归持有者：本组件只停止自己的 Ticker 与观察者。
    super.dispose();
  }

  /// 零拷贝通路优先：有 Flutter 纹理时直接合成引擎交换链（无回读、无上传）；
  /// 否则回退到 RGBA 帧的 RawImage。
  Widget _buildFrameSurface() {
    if (_service.ready && _service.diagnostics['has_dataset'] == false) {
      if (widget.embedded) return const SizedBox.expand();
      final t = context.tokens;
      return Center(
        child: Text(
          '尚未打开点云',
          key: const ValueKey('empty_viewport'),
          textAlign: TextAlign.center,
          style: t.typography.body.copyWith(color: t.colors.textSecondary),
        ),
      );
    }
    final textureId = _service.textureId;
    if (textureId != null) {
      return Texture(
        key: const ValueKey('viewport_texture'),
        textureId: textureId,
        filterQuality: FilterQuality.none,
      );
    }
    if (_service.frame != null) {
      return _OwnedFrame(image: _service.frame!);
    }
    return Center(
      child: CircularProgressIndicator(
        color: context.tokens.colors.accent,
        strokeWidth: context.tokens.sizes.progressStroke,
      ),
    );
  }

  Widget _buildViewport(BuildContext context) {
    final tokens = context.tokens;
    if (_service.error != null) {
      return Container(
        key: const ValueKey('vulkan_engine_error'),
        color: tokens.colors.viewport,
        padding: EdgeInsets.all(tokens.spacing.xl),
        alignment: Alignment.center,
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.error_outline,
                  color: tokens.colors.error,
                  size: tokens.sizes.errorIcon,
                ),
                SizedBox(height: tokens.spacing.lg),
                Text(
                  '暂时无法显示点云',
                  style: tokens.typography.sectionTitle.copyWith(
                    color: tokens.colors.textPrimary,
                  ),
                ),
                SizedBox(height: tokens.spacing.sm),
                Text(
                  _service.error!,
                  textAlign: TextAlign.center,
                  style: tokens.typography.meta.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
                SizedBox(height: tokens.spacing.lg),
                FilledButton.icon(
                  key: const ValueKey('retry_viewport'),
                  onPressed: () =>
                      _service.initialize(loadSample: widget.autoLoadSample),
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // 只上报几何事实（逻辑尺寸 + 设备 dpr）；纹理像素密度策略在服务里决定。
        _service.requestSize(
          constraints.biggest,
          pixelRatio: MediaQuery.devicePixelRatioOf(context),
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            // 主视口画布
            Positioned.fill(
              child: Listener(
                // 缩放识别器也接收非主键。只在此记住鼠标模式，位移统一处理。
                onPointerDown: (event) {
                  const panButtons = kSecondaryMouseButton | kMiddleMouseButton;
                  if (event.kind == ui.PointerDeviceKind.mouse &&
                      (event.buttons & panButtons) != 0 &&
                      (event.buttons & kPrimaryMouseButton) == 0) {
                    _mousePanPointer = event.pointer;
                  }
                },
                onPointerUp: _finishPointer,
                onPointerCancel: _finishPointer,
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    _queueCameraInput(scroll: -event.scrollDelta.dy / 40);
                  }
                },
                child: GestureDetector(
                  key: const ValueKey('viewport_gestures'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    // 点选也是一次场景变更（拾取标记/面板数据），先恢复帧泵。
                    _resumePump();
                    // 点选 = 拾取；拖拽走 onScaleUpdate，不会被当成点选。
                    if (_service.diagnostics['has_dataset'] == false) return;
                    _service.pickAt(
                      details.localPosition,
                      pixelRatio: MediaQuery.devicePixelRatioOf(context),
                    );
                  },
                  onScaleStart: (_) => _lastScale = 1,
                  onScaleUpdate: (details) {
                    if (!details.scale.isFinite || details.scale <= 0) return;
                    if (_mousePanPointer != null) {
                      _queueCameraInput(
                        panDx: details.focalPointDelta.dx,
                        panDy: details.focalPointDelta.dy,
                      );
                    } else if (details.pointerCount == 1) {
                      _queueCameraInput(
                        rotDx: details.focalPointDelta.dx,
                        rotDy: details.focalPointDelta.dy,
                      );
                    } else {
                      _queueCameraInput(
                        panDx: details.focalPointDelta.dx,
                        panDy: details.focalPointDelta.dy,
                        scroll: math.log(
                              details.scale / _lastScale,
                            ) *
                            10,
                      );
                    }
                    _lastScale = details.scale;
                  },
                  child: Container(
                    color: context.tokens.colors.viewport,
                    child: _buildFrameSurface(),
                  ),
                ),
              ),
            ),

            _buildViewportControls(context),
            // 命中标记：只跟随命中，位置用服务给的逻辑坐标（widget 侧不再算 dpr）。
            _PickMarker(service: _service),
          ],
        );
      },
    );
  }

  /// 调试档（`--dart-define=GS3D_DEBUG_CONTROLS=true`）才渲染的视口浮层。
  ///
  /// 生产 UI 的相机操作在 `MainShell` 的视口浮层（复位 / 标准视角 / 诊断），
  /// 这里只留 Maestro/adb 需要的东西：注入不进 `onScaleUpdate` 的缩放，以及
  /// 内核瓦片/LOD 选取文本。上一版这里也放了一个"复位相机"，于是屏幕上出现
  /// 两个复位入口、且样式与主壳浮层不一致——已移除。
  Widget _buildViewportControls(BuildContext context) {
    if (!kDebugControls) return const SizedBox.shrink();
    final tokens = context.tokens;
    final canControl = _service.ready;

    Widget actionButton({
      required Key key,
      required String tooltip,
      required IconData icon,
      required VoidCallback? onPressed,
    }) {
      return ToolButton(
        key: key,
        icon: icon,
        tooltip: tooltip,
        onPressed: onPressed,
      );
    }

    return Align(
      alignment: Alignment.bottomRight,
      child: Padding(
        padding: EdgeInsets.only(
          left: tokens.spacing.lg + widget.controlInsets.left,
          top: tokens.spacing.lg + widget.controlInsets.top,
          right: tokens.spacing.lg + widget.controlInsets.right,
          bottom: tokens.spacing.lg + widget.controlInsets.bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: tokens.sizes.controlBarMaxWidth,
          ),
          child: WorkbenchSurface(
            key: const ValueKey('viewport_debug_bar'),
            borderRadius: tokens.radii.cardRadius,
            padding: EdgeInsets.all(tokens.sizes.fabPadding),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_service.debugStats.isNotEmpty) ...[
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: tokens.sizes.debugStatsMaxWidth,
                    ),
                    child: Text(
                      _service.debugStats,
                      key: const ValueKey('viewport_debug_stats'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.typography.meta.copyWith(
                        color: tokens.colors.textPrimary,
                      ),
                    ),
                  ),
                  SizedBox(width: tokens.spacing.md),
                ],
                actionButton(
                  key: const ValueKey('camera_zoom_out'),
                  tooltip: '缩小',
                  icon: Icons.remove_rounded,
                  onPressed: canControl
                      ? () => _cameraInput({'scrollY': -kDebugZoomStep})
                      : null,
                ),
                SizedBox(width: tokens.sizes.fabGap),
                actionButton(
                  key: const ValueKey('camera_zoom_in'),
                  tooltip: '放大',
                  icon: Icons.add_rounded,
                  onPressed: canControl
                      ? () => _cameraInput({'scrollY': kDebugZoomStep})
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // 视口是**唯一**需要每帧重建的地方：图像通道 + 状态通道都要听
    //（状态通道负责 ready / presentScale / 拾取标记等偶发变更）。
    listenable: _service,
    builder: (context, child) => _buildViewport(context),
  );
}

/// 显示引用单独持有，避免服务更换帧到下一次 Widget 重建之间引用失效。
class _OwnedFrame extends StatefulWidget {
  const _OwnedFrame({required this.image});
  final ui.Image image;
  @override
  State<_OwnedFrame> createState() => _OwnedFrameState();
}

class _OwnedFrameState extends State<_OwnedFrame> {
  late ui.Image _image;
  @override
  void initState() {
    super.initState();
    _image = widget.image.clone();
  }

  @override
  void didUpdateWidget(_OwnedFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.image, widget.image)) {
      final previous = _image;
      _image = widget.image.clone();
      previous.dispose();
    }
  }

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawImage(
    key: const ValueKey('viewport_frame'),
    image: _image,
    fit: BoxFit.fill,
  );
}

/// 拾取标记的不透明度曲线：前 35% 淡入，后 65% 淡出（设计稿 §4 的“短暂显现”）。
///
/// 抽成顶层纯函数是为了能逐点断言：旧实现直接把动画进度 `value` 当不透明度，
/// `value` 终点是 1，于是标记淡入后**永远停在 1.0**（清单第 6 项）。
/// 现在进、出两端都必须等于 0，峰值处必须满不透明。
@visibleForTesting
double pickMarkerOpacity(double progress) {
  const peak = 0.35;
  final t = progress.isFinite ? progress.clamp(0.0, 1.0) : 1.0;
  if (t <= 0.0) return 0.0;
  if (t >= 1.0) return 0.0;
  if (t < peak) return (t / peak).clamp(0.0, 1.0);
  return ((1 - t) / (1 - peak)).clamp(0.0, 1.0);
}

/// 拾取命中标记（稿 §4「点拾取命中：视口局部点标记短暂显现」150-220ms）。
///
/// 它只是 [ViewportController.pickMarker] 的投影：没有命中就没有任何东西，
/// 面板里的坐标与这里永远是同一次查询的结果。
class _PickMarker extends StatelessWidget {
  const _PickMarker({required this.service});

  final ViewportController service;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final marker = service.pickMarker;
    if (marker == null) return const SizedBox.shrink();
    final diameter = tokens.sizes.controlButtonSize * 0.6;

    return IgnorePointer(
      child: Stack(
        children: <Widget>[
          Positioned(
            left: marker.dx - diameter / 2,
            top: marker.dy - diameter / 2,
            child: RepaintBoundary(
              child: TweenAnimationBuilder<double>(
                // key 带**命中序号**：只编坐标时，原位重复命中拿到同一个 key、
                // 同一个元素，动画不会重播（清单第 6 项）。
                key: ValueKey(
                  'pick_marker_${service.pickMarkerSerial}'
                  '_${marker.dx.round()}_${marker.dy.round()}',
                ),
                tween: Tween<double>(begin: 0, end: 1),
                duration: resolveMotion(context, tokens.motion.flash),
                curve: tokens.motion.standard,
                builder: (context, value, child) => Opacity(
                  // 设稿 §4 要的是“短暂显现”（150-220ms 一闪）；
                  // 旧实现直接把 value 当不透明度 → 淡入到 1 后永久停留。
                  opacity: pickMarkerOpacity(value),
                  child: Transform.scale(
                    scale: 1.6 - 0.6 * value,
                    child: child,
                  ),
                ),
                child: Container(
                  width: diameter,
                  height: diameter,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: tokens.colors.accent,
                      width: tokens.sizes.hairline * 2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
