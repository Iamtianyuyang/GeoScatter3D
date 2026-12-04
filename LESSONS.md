# LESSONS · 已核实的经验与防复发措施

> 本文件只收录**经过实测或源码核对**的经验。每条必须带：日期、证据（命令/
> 文件/截图）、根因、防复发措施。推断、传闻、未复现的结论一律放进
> §四「待核实」，不得写成经验。
>
> 关联规则：[`AGENTS.md`](AGENTS.md)（红线与门禁）、
> [`docs/engineering.md`](docs/engineering.md)（操作细节）。

## 一、怎么新增一条经验

1. 先复现问题并保留证据（命令输出、截图、文件路径、提交号）；
2. 写清**根因**，而不是只写现象；
3. 给出**可执行的防复发措施**（测试、护栏、文档同步点、收尾清单）；
4. 如果暂时只有现象、没有根因，写到 §四，标明“待核实/未复现”；
5. 事实变化后更新或删除旧条目，不保留已被证伪的结论。

---

## 二、已核实经验

### L-2026-12-04-01 文档会随代码迁移腐烂，必须按“可核对路径”写
- **现象**：`ui_flutter/README.md` 仍在描述 `standard_workbench_layout.dart`、
  `panels/command_palette.dart` 等文件与“三套工作台布局”“62 个动作”，当前
  代码里都不存在；`README.md` 也沿用了这些说法。
- **证据**：`Get-ChildItem ui_flutter/lib/src -Directory` 只有 `ffi`、`layouts`、
  `presentation`、`theme`、`widgets`；`rg "CommandPalette|standard_workbench_layout"`
  在 `ui_flutter/lib` 无命中；动作数实测 25（`gs3d_mcp.exe --status` 的
  `action_count`）。
- **根因**：文档按“当时的实现”写成叙述，没有和代码路径绑定，也没有有效性
  分级；迁移后无人回头核对。
- **防复发**：文档只写可核对的相对源码路径与可执行命令；`docs/index.md`
  给每份文档标“当前有效/仅历史”；`AGENTS.md` §四规定改代码时同步哪些文档。

### L-2026-12-04-02 界面取证只能走应用自身渲染通道，且 inspector 的 id 是 `valueId`
- **现象**：Windows Debug 版真实运行后，用 Flutter inspector 的
  `ext.flutter.inspector.screenshot` 成功取得整窗 PNG（2560×1554），内容包括
  品牌顶栏、三域 rail、概览卡、点云视口、导航球与状态条；未使用任何 OS 截屏。
- **证据**：`docs/screenshots/windows-workbench.png`；取图脚本先调
  `ext.flutter.inspector.getRootWidget`，再调 `screenshot`。
- **根因/细节**：inspector 返回的根节点 JSON 用 `valueId`（如 `inspector-0`）
  标识对象，不是 `objectId`；第一次按 `objectId` 取会得到空值。该扩展只在
  Debug 断言下注册，Profile/Release 不可用。
- **防复发**：取证固定用 `AGENTS.md` R5 的两条通道；脚本按 `valueId` 取 id；
  截图必须人工核对内容后才能入库。

### L-2026-12-04-03 `CloseMainWindow` 不会删除控制面端点文件
- **现象**：正常关窗退出应用后，`ui_flutter/build/windows/x64/runner/Debug/tmp/gs3d-control.json`
  仍然存在；只有 `controlStop()` / 引擎销毁路径才删除它。
- **证据**：关窗后 `Get-ChildItem .../tmp` 仍列出该文件，手动 `Remove-Item`
  后才清空；`gs3d_mcp.exe --status` 对残留文件会报 `code: "stale_endpoint"`。
- **根因**：端点文件生命周期绑定引擎销毁，而 Flutter 关窗直接退进程。
- **防复发**：收尾清单固定包含“删端点文件”；脚本按 `code` 分派，不把残留
  当成“没开控制面”。

### L-2026-12-04-04 E2E 优先加载“已部署”的 DLL，改 ABI 后必须重新部署
- **现象**：`Gs3dBindings.openLibrary()` 的查找顺序是
  `exe 目录 → build/windows/x64/runner/Release → tmp/build-win/.../Release`；
  测试进程会用 Runner 目录里的旧 DLL，C-ABI 新增符号后报
  `lookupFunction` 找不到符号。
- **证据**：`ui_flutter/lib/src/ffi/gs3d_bindings.dart:350-372`。
- **根因**：部署副本优先于构建树副本，构建成功不等于部署更新。
- **防复发**：动作/ABI 变更后按 `AGENTS.md` §3.4 重新部署再跑 E2E；不要用
  `tmp/build-win` 里的 DLL 解释 E2E 结果。

### L-2026-12-04-05 用 Dart 读原生子进程 stdout 必须显式 UTF-8
- **现象**：`Process.run` 默认用系统代码页解码；本机
  `systemEncoding=system`（cp936），`gs3d_mcp.exe` 输出的中文被解成乱码，
  `containsChinese=false`。
- **证据**：临时脚本 `tmp/enc_probe.dart` 调用
  `Process.run(gs3d_mcp.exe, ['--status'])`，输出
  `绔偣鏂囦欢涓嶅瓨鍦ㄦ垨涓嶅彲璇?`；加 `stdoutEncoding: utf8` 后正常。
- **根因**：Windows 默认代码页与工具输出的 UTF-8 不一致。
- **防复发**：所有 Dart/Python 启动原生子进程并读取文本的地方显式指定 UTF-8；
  排障时先确认“是读法错了还是产品错了”。

### L-2026-12-04-06 主壳概览卡/面包屑不随服务通知刷新（已核实缺陷，未修复）
- **现象**：应用启动 30 秒后截图，概览卡与面包屑仍显示“正在初始化…”，而同一
  帧的状态条已显示“就绪”；用 `SetWindowPos` 改变窗口尺寸触发重建后，标签变为
  “合成数据（无文件）”。
- **证据**：两次 inspector 截图（`docs/screenshots/windows-workbench.png` 为
  重建后的正确状态）；`ui_flutter/lib/src/layouts/main_shell.dart` 在 `build`
  里读取 `_service.datasetLabel`，但只有部分子树包在 `ListenableBuilder`
  （约 400/419 行），主壳没有监听服务通知。
- **根因**：状态读数在非监听子树里只取一次，服务 `notifyListeners()` 不会让
  主壳重建。
- **防复发（待实施）**：把整棵主壳（或至少概览卡/面包屑）放进
  `ListenableBuilder`，并新增测试断言“服务就绪后概览卡等于 `datasetLabel`”。
  本次任务只做文档，不改代码。

### L-2026-12-04-07 相对路径的数据集会按搜索根解析，脚本应传绝对路径
- **现象**：`--bundle`/`--dart-define=GS3D_BENCH_DATASET` 传相对路径时，可能
  落到可执行目录或配置目录，报 `bundle directory not found`。
- **证据**：`native/src/app/config/ResourcePath.cpp` 的
  `resolve_optional_file` 先判绝对路径，相对路径按 `search_roots` 逐个尝试。
- **根因**：搜索根包含 exe 目录/配置目录，CWD 不是唯一基准。
- **防复发**：自动化与文档示例一律使用绝对路径；报错信息里带 `searched`
  列表时按列表核对，不要猜 CWD。

### L-2026-12-04-08 控制面动作数与会话证据要用同一份快照核对
- **现象**：文档曾出现 29、45、62 等不同动作数；实测注册表为 25，且每个动作
  `bound: true`。
- **证据**：`gs3d_mcp.exe --status` 返回
  `"action_count": 25`；`--invoke diagnostics.get` 返回 `ok=true` 与真实相机/
  LOD/视口读数（synthetic 199,809 点，viewport 1584×961）。
- **根因**：动作表曾分散在 MCP/Dart/旧组件通道，文档各抄一份。
- **防复发**：动作数以 `actions.list` / `--status` 为唯一来源；文档只写
  “当前 25（核对日期）”。

### L-2026-12-04-09 门禁基线必须写日期，不能引用历史绿色
- **现象**：旧文档写 ctest 37/43、Flutter 347 等不同基线，无法判断对应代码状态。
- **证据（2026-12-04 实跑）**：`flutter test` = 340 通过 / 7 跳过；
  `ctest -C Release` = 34/34；两个护栏脚本 `result = OK`；
  `build_flutter_windows.ps1 -Config Release/Debug` 均 exit 0。
- **根因**：基线没有和日期、命令、代码状态绑定。
- **防复发**：所有基线写成“数值 + 命令 + 日期”；删除文件后重跑，不引用旧结果。

### L-2026-12-04-10 迁移后仍被引用的旧对象要在“最近处”标历史
- **现象**：`native/tools/ui_acceptance.py` 仍以
  `--no-welcome --control-plane=12735` 和 `screenshot` 方法为用法示例；这些
  对象已删除，照着执行必然失败。
- **证据**：`rg "--no-welcome"` 只在 `native/tools/ui_acceptance.py` 命中；
  `native/src` 无解析者；控制面方法面只有 `ping` + `actions.*`。
- **根因**：工具/文档的示例没有跟随前端迁移更新。
- **防复发**：删除对象时全仓 grep 示例与注释；历史说明紧邻正文标注，不能
  只放在十行以外的横幅里。

---

## 三、可复跑基线（2026-12-04）

| 项 | 命令 | 结果 |
|---|---|---|
| Windows 构建 | `./scripts/build_flutter_windows.ps1 -Config Release` | exit 0，Runner 产物齐全 |
| Flutter 测试 | `cd ui_flutter; flutter test` | 340 通过 / 7 跳过 |
| C++ 单测 | `ctest --test-dir tmp/build-win -C Release` | 34/34 |
| 依赖分层 | `python scripts/check_include_deps.py` | OK |
| 工程护栏 | `python scripts/check_engineering_guardrails.py` | OK |
| 真实运行 | `flutter run -d windows --dart-define=GS3D_BENCH_POINTS=200000` | 应用启动，RTX 4070，RGBA 回读 |
| 控制面 | `gs3d_mcp.exe --status` | reachable=true，action_count=25 |

---

## 四、待核实（不作为经验）

- “ctest 必须在顶层 `include(CTest)`，否则 0 用例仍退出 0” —— 只见于
  `CMakeLists.txt` 注释，本次未构造失败用例复现。
- “跨进程 GPU pick 的 `point_id` 仅单次运行内稳定” —— 代码注释与规范均有，
  本次未做跨进程实验。
- “RenderThroughput 在无 Vulkan 的 CI 上主动跳过” —— 只见于文档与测试代码，
  本次在本地 GPU 上通过，未在无 GPU 环境复现。
- “Android 零拷贝呈现的时序/纹理 id 认领” —— 相关 Kotlin 与 Dart 代码存在，
  本次未在 Android 实机运行验证。
