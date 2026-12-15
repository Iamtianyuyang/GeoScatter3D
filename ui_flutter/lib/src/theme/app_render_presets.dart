/// 场景渲染预设（呈现层常量，**不是主题色**）。
///
/// 为什么单独放 `theme/` 而不是写在 widget 里：`widgets/` 与 `layouts/` 不允许出现
/// `Color(0x…)` 字面量（AGENTS 设计令牌红线 / §11 自查）。这几个值是**送进引擎的
/// 场景背景**（归一化 RGBA，`render.set_background` 的参数），与深浅主题无关，
/// 所以不进 `AppTokens` 的色板，而集中在这里，界面只按名字引用。
library;

import 'package:flutter/foundation.dart';

/// 一个背景预设：显示名 + 归一化 RGBA 分量（与 `render.set_background` 一致）。
@immutable
class RenderBackgroundPreset {
  const RenderBackgroundPreset(this.name, this.r, this.g, this.b);

  final String name;
  final double r;
  final double g;
  final double b;

  double get a => 1.0;
}

/// 顺序即界面色片从左到右的顺序。首项与浅色工作台的视口逐通道相同。
const List<RenderBackgroundPreset> backgroundPresets = <RenderBackgroundPreset>[
  RenderBackgroundPreset('雾白', 241 / 255, 243 / 255, 247 / 255),
  RenderBackgroundPreset('石墨', 24 / 255, 28 / 255, 31 / 255),
  RenderBackgroundPreset('深场', 0.031, 0.071, 0.122),
  RenderBackgroundPreset('中性', 0.100, 0.110, 0.130),
  RenderBackgroundPreset('纯黑', 0.000, 0.000, 0.000),
];
