import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 色表（colormap）的**前端固定索引-名称-色条**表。
///
/// 为什么需要它：`render.set_colormap_index` 只接受索引，native 没有
/// `colormap.list` 之类的枚举动作（限制记录在 `docs/frontend-design-system.md`
/// §8-3）。界面上要给用户看得懂的名字与色条，只能在 Dart 侧维护一份固定映射。
///
/// 为了不变成"第二份真相"，色条**不是手挑的颜色**：每个索引的锚点逐条抄自
/// Vulkan 片元着色器 `native/assets/shaders/point.frag` 里同名的
/// `colormap_*()` 函数（离散 256 级的那张按 LUT 等距采样 8 点）。
/// `test/colormap_table_test.dart` 会在测试时重新解析该着色器并逐条对账：
/// 原生改了 LUT 而这里没改，测试立刻红。
@immutable
class AppColormap {
  const AppColormap({
    required this.index,
    required this.name,
    required this.anchors,
    this.note,
  });

  /// native `flags` 里的 colormap_index（0..8）。
  final int index;

  /// 界面显示名（与着色器注释里的名字一致）。
  final String name;

  /// 等间距的色锚点（着色器都是"锚点 + 线性插值"，所以 Flutter 侧不写 stops
  /// 就是同一份曲线）。
  final List<int> anchors;

  /// 备注（例如离散 LUT 的来源）。
  final String? note;

  /// 8 位 RGB（`0xRRGGBB`）转 Color，不透明。
  List<Color> get colors => <Color>[
    for (final value in anchors) Color(0xFF000000 | value),
  ];

  LinearGradient get ramp => LinearGradient(colors: colors);
}

/// 九张色表的固定映射；索引顺序即 native 语义，不许重排。
class AppColormaps {
  const AppColormaps._();

  static const List<AppColormap> all = <AppColormap>[
    AppColormap(
      index: 0,
      name: 'Geo',
      note: '发散：深蓝-浅白-深红，适合正负异常',
      anchors: <int>[0x0D2957, 0x337DB8, 0xF0EDE0, 0xC44533, 0x6E0D14],
    ),
    AppColormap(
      index: 1,
      name: 'Viridis',
      note: '感知均匀',
      anchors: <int>[
        0x440154,
        0x482475,
        0x20687E,
        0x369E62,
        0xADCA23,
        0xFEE825,
      ],
    ),
    AppColormap(
      index: 2,
      name: 'Jet',
      note: '经典彩虹',
      anchors: <int>[0x000080, 0x0080FF, 0x00FFFF, 0xFFFF00, 0xFF0000],
    ),
    AppColormap(
      index: 3,
      name: 'Gray',
      note: '灰度',
      anchors: <int>[0x000000, 0xFFFFFF],
    ),
    AppColormap(
      index: 4,
      name: 'Thermal',
      note: '黑-红-黄-白',
      anchors: <int>[0x000000, 0x990000, 0xFF4D00, 0xFFE600, 0xFFFFFF],
    ),
    AppColormap(
      index: 5,
      name: 'Coolwarm',
      note: '蓝-白-红发散',
      anchors: <int>[0x3A4DBF, 0x8C99FF, 0xF2F2F2, 0xFF8C66, 0xB30526],
    ),
    AppColormap(
      index: 6,
      name: 'Turbo',
      note: '默认高对比连续色表',
      anchors: <int>[
        0x30123B,
        0x485AF6,
        0x2392FF,
        0x12C1C1,
        0x4DDE6B,
        0xDDE21B,
        0xFBA809,
        0x7A0403,
      ],
    ),
    AppColormap(
      index: 7,
      name: 'Plasma',
      note: '感知均匀',
      anchors: <int>[
        0x0D0887,
        0x5E04A1,
        0xAC1279,
        0xE55027,
        0xFC9E12,
        0xF0F921,
      ],
    ),
    AppColormap(
      index: 8,
      name: 'Rainbow256',
      note: '256 级离散 Jet LUT（档间不插值）',
      // kRainbow256 在 LUT 索引 0/36/73/109/146/182/219/255 处的等距采样。
      anchors: <int>[
        0x000080,
        0x0010FF,
        0x00A5FF,
        0x35FFCA,
        0xCAFF35,
        0xFFA500,
        0xFF1000,
        0x800000,
      ],
    ),
  ];

  /// native 允许的最大索引（越界必须被原生拒绝，不做前端夹取）。
  static int get maxIndex => all.length - 1;

  static AppColormap byIndex(int index) => all[index.clamp(0, maxIndex)];

  /// 界面文案：`索引 n`。
  static String indexLabel(int index) => '索引 $index';
}
