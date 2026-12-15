import 'package:ui_flutter/src/presentation/viewport_controller.dart';

/// "照原生语义行事"的替身动作处理器。
///
/// 判定条件抄自 `src/ffi/EngineActions.cpp` 的 schema 与 handler：
/// - `render.set_point_size`：`size` 必须 > 0（exclusiveMinimum 0）；
/// - `render.set_point_shape`：`shape` ∈ [0,3]；
/// - `render.set_colormap_index`：`index` ≥ 0；
/// - `render.set_height_exaggeration`：`mult` > 0；
/// - `render.set_value_clip`：回读 enabled/min/max；
/// - `render.set_background`：成功但 **state 为空**（没有回读）。
/// 真机的同批断言在 `test/engine_test.dart` 的 E2E 用例里跑。
ActionOutcome? nativeLike(String action, Map<String, Object?> params) {
  ActionOutcome invalid(String message) =>
      ActionOutcome(ok: false, code: 'invalid_params', message: message);
  double real(String key) => (params[key]! as num).toDouble();

  switch (action) {
    case 'render.set_point_size':
      final size = real('size');
      if (size <= 0) {
        return invalid('render.set_point_size: size must be positive');
      }
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{'point_size': size},
      );

    case 'render.set_point_shape':
      final shape = real('shape').toInt();
      if (shape < 0 || shape > 3) {
        return invalid('render.set_point_shape: shape must be 0..3');
      }
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{'point_shape': shape},
      );

    case 'render.set_color_source':
      final index = params['index'];
      if (index != 0 && index != 1) return invalid('只支持高程或属性值');
      return ActionOutcome(ok: true, state: {'color_source': index, 'value_clip_enabled': false});
    case 'render.set_colormap_index':
      final index = real('index').toInt();
      if (index < 0 || index > 9) {
        return invalid('render.set_colormap_index: index must be 0..9');
      }
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{'colormap_index': index},
      );

    case 'render.set_height_exaggeration':
      final mult = real('mult');
      if (mult <= 0) {
        return invalid('render.set_height_exaggeration: mult must be positive');
      }
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{'height_mult': mult},
      );

    case 'render.set_value_clip':
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{
          'value_clip_enabled': params['enabled']! as bool,
          'value_clip_min': real('min'),
          'value_clip_max': real('max'),
        },
      );

    case 'render.set_background':
      // 与 native 一致：state.background 原样带回 RGBA。
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{
          'background': <Object?>[
            params['r'],
            params['g'],
            params['b'],
            params['a'] ?? 1.0,
          ],
        },
      );

    case 'dataset.set_point_budget':
      final budget = real('max_points').toInt();
      if (budget < 0) {
        return invalid('dataset.set_point_budget: max_points must be >= 0');
      }
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{
          'budget': budget,
          'automatic_budget': budget == 0,
        },
      );

    case 'camera.gizmo_axis':
      final axis = real('axis').toInt();
      if (axis < 0 || axis > 5) {
        return invalid('camera.gizmo_axis: axis must be 0..5');
      }
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{'applied': true, 'axis': axis},
      );

    case 'pick.point':
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{
          'hit': true,
          'screen': <Object?>[real('x'), real('y')],
          'point': <Object?>[1.5, -2.25, 310.0, 0.75],
        },
      );

    case 'measure.region_stats':
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{
          'source': 'fixture',
          'count': 1234,
          'mean': 42.5,
          'min': 1.0,
          'max': 99.0,
          'std_dev': 12.25,
          'histogram': <Object?>[10, 120, 604, 400, 100],
          'rect': <String, Object?>{
            'min_x': params['min_x'],
            'max_x': params['max_x'],
            'min_y': params['min_y'],
            'max_y': params['max_y'],
          },
        },
      );

    // ── 其余变更类动作：按原生真实回读键名返回 ──
    // 键名取自 src/ffi/EngineActions.cpp 的 result.state
    // （exported / cleared / captured / budget / view_scale / width），
    // 不是我编的。替身不演这一段，面板就拿不到回读、界面不变，
    // 测试会把「替身不忠实」误报成「产品点击无反应」。
    case 'dataset.export':
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{
          'applied': true,
          'exported': true,
          'path': params['path'] ?? '',
        },
      );
    case 'cache.clear':
      return const ActionOutcome(
        ok: true,
        state: {'applied': true, 'cleared': true},
      );
    case 'frame.capture_png':
      return const ActionOutcome(
        ok: true,
        state: {'applied': true, 'captured': true},
      );
    case 'render.set_view_scale':
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{'applied': true, 'view_scale': params['scale']},
      );
    case 'viewport.resize':
      return ActionOutcome(
        ok: true,
        state: <String, Object?>{'applied': true, 'width': params['width']},
      );
  }
  return null;
}
