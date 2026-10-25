/// 视口呈现层的编译期开关（纯配置，不依赖任何 FFI 类型）。
///
/// 放在 `presentation/` 而不是 `ffi/`：调试按钮属于呈现层决策，
/// `widgets/` 不应该为了读一个 bool 而依赖原生传输实现。
library;

/// 调试/自动化控制面：`--dart-define=GS3D_DEBUG_CONTROLS=true`。
///
/// 为什么需要它：视口的缩放/平移是 Flutter 的 `GestureDetector.onScaleUpdate`
/// （双指）与 `Listener.onPointerSignal`（鼠标滚轮）—— **外部自动化注入不进去**
/// （Maestro 只有 tap/swipe，`adb shell input` 没有 pinch，鼠标/触控板 roll 事件
/// 引擎也不消费）。于是真机排障时相机没法被脚本控制。打开这个开关后，视口右下角
/// 会出现带无障碍标签的相机按钮（放大/缩小/复位），并把内核的瓦片/LOD 选取状态
/// 以文本暴露出来，Maestro 就能通过 `tapOn: "放大"` + `assertVisible` 完整驱动与断言。
/// 默认关闭，生产 UI 不受影响。
const bool kDebugControls = bool.fromEnvironment('GS3D_DEBUG_CONTROLS');

/// 相机按钮每按一次推进的缩放量（与滚轮一步等价）。
const double kDebugZoomStep = 3.0;
