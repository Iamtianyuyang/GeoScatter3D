# GeoScatter3D 多端工作台

## 第一次使用

- **Windows x64** 请完整解压 ZIP，运行顶层的 `GeoScatter3D-Workbench.exe`。保留旁边的 DLL、data 和 assets 目录。电脑需要支持 Vulkan 的显卡及驱动。需要多个独立视图、停靠面板或预处理工具时，可运行同包的 `classic/GeoScatter3D.exe`。多视图和数据包转换步骤见 `classic/README.md`。
- **Android 手机、平板** 请在支持 Vulkan 1.1 的 Android 10 及以上设备安装预览 APK。包内含 ARM64 和 x86-64，应用标识为 `com.geoscatter3d.ui_flutter.preview`。这是用本机调试密钥签署的优化版，供本地试用。正式发布另用发行密钥和独立标识。
- 首次进入会显示模拟河谷。先轻点山坡查看读数，再到「显示」切换着色字段和色表。任何时候都可以在「数据」里重新载入示例。Windows 包还提供 `classic/examples/sample-points.csv` 和 `classic/data/sample-points.gs3d.bundle`，可用于测试文件流程。

## 工作台布局

首次启动使用浅色界面、雾白画布和地形色带。顶栏显示文件名与点数。点击文件名打开「数据与导出」，可查看完整的长文件名。

顶栏的月亮按钮切换到深色界面，太阳按钮切回浅色。切换时会保留画布背景和着色参数。想用深色画布，可在「显示」展开「数值筛选与背景色」，选择「石墨」。

- **电脑与宽屏平板** 左侧依次是数据、显示和分析。左下角可复位相机或切换标准视角。右上角的波形图标打开性能诊断。检查区和诊断区共用右侧位置。
- **竖屏手机与窄屏窗口** 屏幕下方的三个按钮切换工作区。导航栏上方提供复位、标准视角、诊断和色标显隐。面板展开时，画面会自动对中。空间不足时，方向标和色标暂时收起，色标按钮变灰，调色面板直接显示最小值和最大值。收起面板可恢复之前的色标选择。点选读数右边的关闭按钮，可清除选点并恢复方向标。手机横放时会尽量改用侧栏，短屏可上下滑动工具栏。

## 从打开到导出

1. 点顶部的文件夹或「数据 → 打开数据」，选择 CSV、DAT 或 GS3D 文件。需要 LOD 和瓦片时选「打开数据包」，授权包含 `source.gs3d` 的目录。确认工作台显示的文件名和源点数。取消选择、格式校验失败时，当前场景会保留。
2. 在「显示」选择高程 Z 或属性值，再点色带，从十种色表中选择。默认「地形」用青蓝表示低值、暖白表示高值。图例显示整份数据的色阶。展开「数值筛选与背景色」可按当前着色字段输入筛选上下界。切换字段会解除原筛选。点大小、形状、背景和高程夸张只改变画面。
3. 点视口中的散点。轻点读数打开「分析」核对 X、Y、Z、属性值，长按或拖选文字即可复制。没有命中时可放大后再点。区域统计接受原始数据的 X、Y 范围，含四条边界。手机竖屏时点「设置统计范围」。初始值覆盖整份数据，点「统计该区域」查看点数、均值、最小值、最大值和分布。重新打开面板会恢复上一次统计范围，切换文件会重置范围。统计取范围内全部源点的属性值。
4. 需要保存读数时，在「分析」底部选择「导出分析 CSV」。每份报告最多两行记录，含当前命中点的原始坐标和属性值（point）、上次成功统计的边界、点数、极值、均值、标准差和各档点数（region）。只编辑边界不会自动重新统计。空区域的均值和极值留空。
5. 在「数据」选择「导出 CSV」或「导出 PLY」，指定新文件名。输出覆盖**全部源点**，不受显示筛选、视角、抽稀级别或区域统计影响。CSV 可以用工作台再次打开。PLY 为 ASCII 点集，含双精度 X/Y/Z 和单精度 value。当前版本只导入 CSV、DAT 及 GS3D，PLY 用于交给其他工具。

| 操作 | Windows | Android 手机或平板 |
|---|---|---|
| 查看一点 | 左键单击 | 轻点 |
| 旋转 | 左键拖动 | 单指拖动 |
| 平移 | 右键或中键拖动 | 双指同向拖动 |
| 缩放 | 滚轮 | 双指捏合或张开 |
| 标准视角和复位 | 点坐标轴或复位按钮 | 点坐标轴或复位按钮 |
| 切换工具 | Ctrl+1 数据、Ctrl+2 显示、Ctrl+3 分析 | 窄屏用底部工具栏，宽屏用侧栏 |
| 打开和关闭 | Ctrl+O 打开，Esc 收起当前面板 | 顶部文件夹打开，系统返回键先收起面板 |

## 数据准备与存储

建议使用 UTF-8 表头和小数点，CSV 可带 BOM。DAT 需要是带表头的分隔文本。可先用下面的内容保存一个 CSV。

```csv
x,y,z,value
12345678.125,5432100.25,121.5,14
12345679.125,5432100.25,122.0,18
12345678.125,5432101.25,122.5,22
```

- 识别 X、Y，高程字段支持 elevation、Z、height，属性字段支持 fold、value、field_statics。列名不区分大小写。只有 X、Y、Z 时用 Z 作为属性。其他业务列不会随这四列导出，请保留源文件。非有限数值和无效数据行会导致导入失败。
- GS3D v2 使用显式小端格式。目录数据包的可选文件为 `lod.gs3dlod` 和成对的 `tiles.gs3dtiles`、`tiles.gs3dtiles.index`。遇到旧版 LOD、文件截断、索引损坏或瓦片缺失，请从原数据重建。导出时引擎将双精度原点加回局部浮点坐标，不做坐标系转换。请在测绘用途前核对精度。
- 处理在本机完成。Android 使用系统文档选择器，只读取用户所选文件或数据包内的已知文件。导入和保存都需要临时副本的空间。换数据、卸载场景或退出时会清理应用私有缓存。异常中断后，下一次导入或导出会回收旧会话。系统文件提供方可包含用户自行选择的云盘。
- 工作台会保留源点用于拾取、统计和导出。降低点数预算能减轻 GPU 绘制负担，不能等量降低源数据的内存开销。手机打开大文件前应留足空间和内存。若设备无法创建 Vulkan 引擎，请检查显卡驱动或设备支持情况。切回前台后可用「重试」恢复显示。

## 核验下载文件

在 PowerShell 中运行下方命令，将输出的 SHA-256 与同目录的 `SHA256SUMS.txt` 逐项比对。分发 Android 安装包时请保留预览版标记。

```powershell
Get-FileHash .\GeoScatter3D-Windows-x64.zip, .\GeoScatter3D-Android-preview.apk -Algorithm SHA256
```

## 源码构建与检查

以下命令面向仓库根目录的 PowerShell 7。需要 CMake、Ninja、Visual Studio C++ 桌面工具、vcpkg、Vulkan SDK、Flutter 和 Python 3.11 以上。Android 构建还需 Android SDK、NDK、JDK 和相应 Gradle 依赖。先按仓库 README 安装桌面依赖，设置 `VCPKG_ROOT` 和 `ANDROID_HOME`。`ANDROID_NDK_HOME` 可用于指定 NDK 版本。

```powershell
git submodule update --init --recursive
./scripts/build_workbench.ps1 -Platform All -AndroidPreview
./scripts/test_workbench.ps1
python scripts/package_workbench.py
python scripts/smoke_workbench.py --archive artifacts/GeoScatter3D-Windows-x64.zip --round-trip tmp/bench-bundle-1m
./scripts/test_workbench_android.ps1 -Layout All -Avd Pixel_8a -PreviewApk artifacts/GeoScatter3D-Android-preview.apk
```

只需要 Windows 时，先用 `-Platform Windows` 构建，运行 Windows 测试脚本，打包时传 `--windows-only`。Android 测试请提供已有的、可在主机 GPU 上运行 Vulkan 的测试模拟器名称。测试使用独立端口和只读会话，不安装到已连接的手机。它会检查预览包安装与启动入口，随后用带测试驱动的构建验证手机、平板及系统文档操作。正式 AAB 由 `scripts/build_android_release.ps1` 使用本机 `ui_flutter/android/key.properties` 生成。密钥、签名配置和构建产物不进入源码库。
