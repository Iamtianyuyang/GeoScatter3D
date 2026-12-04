# 数据格式与读取子系统

> 状态：已实现 | 源码：`native/include/data/`、`native/src/data/`
>
> 格式字节级规范见 [`../spec/gs3d-format.md`](../spec/gs3d-format.md)；本文只写
> 子系统职责、接口与数据流。

## 职责

- 定义并校验 GS3D v2 全量点格式（108 字节头 + 16 字节点）、LOD sidecar
  （`.gs3dlod`）与 Tile 数据/索引（`.gs3dtiles`、`.gs3dtiles.index`）。
- 提供全量/仅头/内存映射读取、Tile 按 stride 强校验、CSV/DAT 流式解析基础
  设施（嗅探、分隔符、分块规划）。
- 提供点云导出（CSV/PLY）与区域统计（与动作层共用同一实现）。
- 维护字段模式（`DataSchema`）与字节序工具。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `Gs3dFormat::read_header/write_header/read_points/write_points` | `native/include/data/Gs3dFormat.hpp` | 显式小端读写；v2 唯一可写版本，v1 仅兼容读取 |
| `Gs3dDatasetLoader::load/load_header_only` | `native/include/data/Gs3dDataset.hpp` | 全量加载 / 仅元数据 |
| `Gs3dLodDataset` / `Gs3dLodReader` | `native/include/data/Gs3dLodDataset.hpp`、`Gs3dLodReader.hpp` | LOD 层级读取；v1 显式拒绝 |
| `Gs3dTileDataset` / `Gs3dTileReader` | `native/include/data/Gs3dTileFormat.hpp`、`Gs3dTileReader.hpp` | Tile 读取，按 `point_stride` 强校验 |
| `Gs3dExporter` | `native/include/data/Gs3dExporter.hpp` | CSV / PLY 导出 |
| `compute_region_stats` | `native/include/data/RegionStats.hpp` | 点数/均值/极值/标准差/5 档直方图 |
| `CsvSniffer` / `Delimiter` / `CsvChunkPlanner` / `CsvStreamReader` | `native/include/data/` | 预处理输入侧基础件 |
| `DataSchema` | `native/include/data/DataSchema.hpp` | 字段名与统计结构 |

## 数据流

```text
bundle 目录
  ├─ source.gs3d            → Gs3dDataset（points / bbox / value range）
  ├─ lod.gs3dlod            → Gs3dLodDataset（层级点集）
  └─ tiles.gs3dtiles(+idx)  → Gs3dTileReader（按 tile id 读取）
                                   │
                    HeadlessRenderKernel 上传 GPU / 统计 / 导出
```

## 状态管理

- 数据集对象创建后**不可变**；读取失败抛异常或返回空，不静默置零。
- 内存映射文件句柄由 `platform::MemoryMappedFile` 持有，生命周期跟随读取器。
- Tile 读取按块校验 `point_stride`；损坏/手工拼装文件显式拒绝（红线 #5）。
- 区域统计有两条数据来源：有源文件时扫完整文件；样例/合成数据在内存点集上
  统计——两条路径共用同一 `compute_region_stats`，不产生第二份语义。

## 依赖关系

- 依赖：`core`（`PointData`/`TileData`/包围盒）、`platform`（内存映射）、
  `util`（日志/线程池）。
- 被依赖：`preprocess`、`render`（上传）、`ffi`（加载/导出/统计）、
  `app`（bundle/session）。
- **禁止** `data` 反向包含 `preprocess`（红线 #10，由依赖检查脚本强制）。

## 已实现 / 计划

- 已实现：GS3D v2 读写、LOD v2、Tile 流式读取、CSV/PLY 导出、区域统计、
  CSV 嗅探/分块基础件。
- 计划：无独立路线图项；格式变更必须同步 `docs/spec/gs3d-format.md` 与测试。

## 验证

- `ctest -R "Gs3d|RegionStats|TileStreaming"`（包含在 34 项门禁内）。
- 样例：`GeoScatter3DPreprocess --config config/sample-viewer.toml` 生成
  `source.gs3d` + `tiles.gs3dtiles(.index)`，25 点、1 tile（2026-12-04 实测）。
