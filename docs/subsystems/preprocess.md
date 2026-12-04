# 预处理子系统（CSV/DAT → GS3D Bundle）

> 状态：已实现 | 源码：`native/include/preprocess/`、`native/src/preprocess/`、
> `native/src/preprocess_main.cpp`、`native/tools/gs3d_bench_bundle.cpp`

## 职责

- 把 CSV/DAT 文本转换为 GS3D v2 全量点文件，并生成 manifest、LOD sidecar
  与 Tile 数据/索引。
- 自动嗅探分隔符/表头，规划字节分块，支持多线程并行转换。
- 输出统计直方图与字段模式，供渲染色标与后续分析使用。
- 作为独立 CLI（`GeoScatter3DPreprocess`）和 C-ABI
  （`gs3d_engine_preprocess_csv` / `gs3d_ffi_preprocess_csv`）对外提供。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `CsvToGs3dConverter::convert` | `native/include/preprocess/CsvToGs3dConverter.hpp` | 单趟读取 → 质心原点变换 → 写 `.gs3d`，返回内存数据集 |
| `CsvSniffer` / `CsvChunkPlanner` | `native/include/data/` | 嗅探分隔符/列名，规划并行字节块 |
| `Gs3dLodWriter` | `native/include/preprocess/Gs3dLodWriter.hpp` | 写 LOD sidecar |
| `Gs3dTileWriter` | `native/include/preprocess/Gs3dTileWriter.hpp` | 写 Tile 数据与索引 |
| `StatisticsPass` | `native/include/preprocess/StatisticsPass.hpp` | 值域/直方图统计 |
| `GeoScatter3DPreprocess --config <toml>` | `native/src/preprocess_main.cpp` | 独立 CLI；读取 `[input]`、`[csv_convert]` 等配置 |

## 数据流

```text
CSV/DAT ──sniff/delimiter──▶ CsvStreamReader ──chunks──▶ 并行解析
                                                      │
                                     bbox/质心/值域统计 ◀┘
                                                      │
                         Gs3dFormat 写入 source.gs3d（点坐标减去质心原点）
                                                      │
                    manifest.toml + lod.gs3dlod? + tiles.gs3dtiles(+.index)
```

## 状态管理

- 转换过程以流式为主；并行路径先完成嗅探与分块，避免重复 I/O。
- 输出目录由配置决定（默认 `data/`，被 `.gitignore` 忽略）。
- 失败时返回负值/抛异常并保留错误信息；不生成半成品 manifest。
- 线程数、目标点数等参数来自 `[csv_convert]`；非法值在配置校验阶段拒绝。

## 依赖关系

- 依赖：`data`（格式/CSV 基础件）、`platform`（内存映射/CPU 信息）、
  `util`（线程池/日志）。
- 被依赖：CLI、C-ABI、测试（`FreshClonePreprocess`/`FreshCloneBundle`）、
  bench bundle 生成器。
- 不依赖 `render`/`ffi`；预处理可在无 GPU 环境运行。

## 已实现 / 计划

- 已实现：CSV/DAT 单趟与并行转换、LOD/Tile 写出、manifest、CLI、C-ABI。
- 计划：无独立路线图项；新增输入格式需同时补格式测试与文档。

## 验证

- `ctest -R "FreshClonePreprocess|FreshCloneBundle|LodBuilder"`。
- 2026-12-04 实测：
  `tmp/build-win/native/src/Release/GeoScatter3DPreprocess.exe --config config/sample-viewer.toml`
  → `written_points=25`、`tile_count=1`、exit 0。
