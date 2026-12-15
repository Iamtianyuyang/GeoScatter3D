# GeoScatter3D

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users

在 Windows 电脑、Android 手机与平板上使用本地点云的用户。

## Product Purpose

从本机打开数据，调整着色和视角，在三维视口中拾取点或分析区域，最后把结果保存到自己选择的位置。

## Operating Context

同一份点云可以在设备间以文件传递。桌面支持键鼠，移动端支持触控与系统文档选择器。处理过程在本机完成。

## Capabilities and Constraints

保留既有 Windows 桌面多视图模式。工作台沿用 C++20、Vulkan 和 GS3D v2，图形资源由引擎管理。工作台只显示当前数据集的读数，明确区分示例、用户数据、处理进度与失败。

## Evidence on Hand

样例在 `examples/sample-points.csv`，二进制规范见 `docs/spec/gs3d-format.md`。
