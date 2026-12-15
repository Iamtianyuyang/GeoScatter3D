# GeoScatter3D 经典桌面版

需要同时查看多个角度、让两个视图同步旋转，或把数据预处理为可重复打开的数据包时，在 Windows 打开 `classic` 文件夹中的 `GeoScatter3D.exe`。如果要使用新版浅色工作台，请回到上一级目录运行 `GeoScatter3D-Workbench.exe`，操作步骤见[工作台手册](workbench.md)。

## 先用样例试一下

保留完整的解压目录。默认配置 `config/viewer.toml` 指向已生成的 `data/sample-points.gs3d.bundle`，从项目入口选择这个目录即可查看 25 个点。原始数据在[样例 CSV](../examples/sample-points.csv) 中。

1. 点击顶部的「+ 视图」或按 Ctrl+N 建立另一个视图。最多可同时打开四个视图。
2. 拖动视图标签可将它放在另一个区域或移到第二台显示器。每个视图默认有独立的相机。
3. 如果要比较同一视角下的不同着色效果，在需要同步的视图中分别开启「联动相机」，再拖动其中一个视图。

## 准备自己的数据包

先复制 `config/sample-viewer.toml` 并给副本取名。在副本里把 `csv_path` 改为本地数据文件，`bundle_dir` 改为新的可写目录。按表头核对 X、Y、高程和主属性字段。保留一份原始数据，避免重复使用已有项目的输出目录。

在 `classic` 目录打开 PowerShell。假设副本名为 `config/river.toml`，运行下方命令。

```powershell
.\GeoScatter3DPreprocess.exe --config .\config\river.toml
```

转换成功后，在新版工作台选择「数据 → 打开数据包」，选中包含 `source.gs3d` 的输出目录。需要转到 Android 时，请复制整个目录，保留分级与瓦片文件。
