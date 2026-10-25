import '../ffi/geoscatter3d_service.dart';
import 'viewport_controller.dart';

/// 呈现层唯一的跨界适配文件。
///
/// 只有本文件与 `lib/main.dart`（组合根）允许把 `ffi/` 的具体实现带进
/// `presentation/`。其余 `widgets/`、`layouts/` 只能看到
/// [ViewportController]，由 `scripts/check_engineering_guardrails.py`
/// 强制（规则 `flutter-ui-boundary`）。
ViewportController createViewportController() => GeoScatter3dService();
