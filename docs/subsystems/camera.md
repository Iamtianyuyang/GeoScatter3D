# 相机与交互数学子系统

> 状态：已实现 | 源码：`native/include/camera/`、`native/src/camera/`

## 职责

- 提供轨道相机（位置/目标/上方向/透视）与视图/投影矩阵。
- 把鼠标/触摸手势映射为旋转、平移、滚轮缩放，并维护轨道枢轴。
- 把屏幕坐标转换为世界射线，支撑拾取与框选。
- 维护多视口相机同步组（可选联动）。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `Camera` | `native/include/camera/Camera.hpp` | 视图/投影矩阵、视口尺寸、位姿 |
| `CameraController` | `native/include/camera/CameraController.hpp` | 轨道旋转/平移/缩放、枢轴、限制 |
| `CameraHub` | `native/include/camera/CameraHub.hpp` | 同步组注册与 `propagate` |
| `MouseRay` | `native/include/camera/MouseRay.hpp` | 屏幕点 → 世界射线 |
| `BoxSelect` | `native/include/camera/BoxSelect.hpp` | 屏幕矩形 → 世界选区/反投影 |
| `ViewportCameraSystem` | `native/include/app/ViewportCameraSystem.hpp` | 应用层封装：把动作映射到相机 |

## 数据流

```text
Flutter 手势（逻辑像素）
   │ invoke('camera.input', {rotDx, rotDy, panDx, panDy, scrollY})
   ▼
EngineHost 渲染线程 → HeadlessRenderKernel → CameraController
   │
   ├─ Camera 更新（视图/投影）
   └─ CameraHub.propagate（联动组）
          │
          ▼
   PointPipeline / 拾取 / 框选使用同一相机状态
```

## 状态管理

- `Camera` 的位姿与视口尺寸由内核持有；UI 只读 `diagnostics.get` 快照。
- 轨道枢轴属于控制器状态（不在 `Camera` 上）；联动时通过
  `CameraHub::PivotMirror` 同步。
- 点选命中后可把枢轴切到命中点；相机一动，屏幕拾取标记失效，但世界坐标
  读数仍保留（由 Flutter 服务层区分）。
- 逻辑像素 → 引擎像素的换算只由服务层做一次；相机层不重复乘 dpr。

## 依赖关系

- 依赖：`core`（包围盒/点）。
- 被依赖：`render`（矩阵）、`ffi`（相机动作/拾取/框选）、`app`
  （`ViewportCameraSystem`）。
- 不依赖 Vulkan 类型，可纯数学单测。

## 已实现 / 计划

- 已实现：轨道相机、手势映射、枢轴、射线/框选、同步组、预设视角
  （`camera.gizmo_axis`）。
- 计划：无独立路线图项。

## 验证

- `ctest -R "ViewportCameraSystem|ViewportInteraction|ViewportPresentationState"`。
- 真机：`camera.gizmo_axis` / `camera.input` 已注册且 `bound=true`；
  `diagnostics.get` 回读 azimuth/elevation/distance/fov。
