# GeoScatter3D 智能体开发规范（唯一入口）

> 本文件是仓库内智能体与开发者的**唯一开发规范入口**：硬性红线、可验证的
> 开发工作流、质量门禁、文档同步标准都在这里。各主题只链接权威文档，不逐页
> 复制正文。文档有效性分级见 [`docs/index.md`](docs/index.md)。
>
> 上次全量核对：**2026-12-04**。核对方式：本机真实构建 + 真实运行 + 四道门禁
> 实跑（命令与结果见 §三），不是引用历史结论。

## 一、项目事实（先建立正确心智模型）

| 事实 | 内容 |
|---|---|
| 产品 | 大规模三维散点/点云数据的桌面与平板可视化、分析系统 |
| 前端 | Flutter（Windows 桌面 + Android 平板），源码在 `ui_flutter/` |
| 原生内核 | C++20 / Vulkan，单进程 `gs3d_engine_*`，源码在 `native/` |
| 唯一原生入口 | `ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe`（或 Debug 同名产物） |
| 跨语言边界 | 纯 C-ABI：`native/include/ffi/geoscatter3d_ffi.h` ↔ `ui_flutter/lib/src/ffi/gs3d_bindings.dart` |
| 命令语义 | 唯一注册表 `gs3d::command::ActionRegistry`，当前 **25 个动作**（2026-12-04 实测） |
| 传输 | FFI / 127.0.0.1 TCP JSON-RPC / MCP（`gs3d_mcp.exe`）/ CLI，全部转发同一注册表 |
| 数据格式 | GS3D v2 / LOD / Tile，规范见 [`docs/spec/gs3d-format.md`](docs/spec/gs3d-format.md) |
| 平台 | Windows 10/11（Vulkan 1.3）；Android（最低 Vulkan 1.1）。Linux 仅构建/无头测试路径 |

已删除、**不得再写入现状**的对象：原生 `GeoScatter3D.exe`、`native/src/main.cpp`、
`ViewerApp*`、ImGui/GLFW 前端、`--no-welcome` / `--headless`、控制面 `quit` /
`screenshot` 方法、组件注册表（`list_components` 等）。历史说明必须紧邻正文标注
**历史**，不得作为指令。

## 二、工程红线 R1–R5（任何情况下不得违反）

### R1 单一状态中枢，UI 只做投影
- 业务状态由 `GeoScatter3dService`（`ChangeNotifier`，实现
  `ViewportController` 契约）统一持有；`widgets/`、`layouts/` 只读状态并上抛
  交互，不得 import `ffi/` 或 `dart:ffi`（由
  `scripts/check_engineering_guardrails.py` 强制）。
- 禁止在 `build()` 里做同步文件 I/O、密集计算或未防抖的高频 FFI。
- 原生布局变量只在 `native/CMakeLists.txt` 单点声明（`GS3D_NATIVE_DIR` /
  `GS3D_INCLUDE_DIR` / `GS3D_SRC_DIR`），子目录与脚本不得各自拼硬编码路径。

### R2 图形句柄零穿透，动作语义只有一份
- UI 层不得出现 Vulkan 类型或 GPU 句柄；呈现只依赖
  `ui_flutter/lib/src/presentation/viewport_controller.dart` 抽象。
- 控制面动作的名称、参数 schema、线程亲和、成功判据只存在于
  `native/src/ffi/EngineActions.cpp` 注册的 `ActionRegistry`。Dart 的
  `invoke` / `executeAction`、TCP、MCP、CLI 都只是转发者；未注册动作必须
  `ok=false, code=unknown_action`。
- 禁止在 `gs3d_ffi_execute_command` 新增 `req.method == "..."` 分支（已冻结，
  基线 12 条）；禁止在 Dart 或 MCP facade 维护动作白名单/默认值/错误码翻译表。

### R3 单一渲染核心
- 唯一渲染路径是单进程 `gs3d_engine_*`；禁止纯 Dart 软件点云预览，禁止
  spawn 第二个 Viewer 进程。
- 引擎不可用时必须显式报错（缺 DLL / Vulkan 失败），不得静默降级假装可用。

### R4 临时产物隔离与自清理
- 测试/运行临时文件统一落仓库 `tmp/`（已被 `.gitignore` 覆盖），收口时删除。
- 单元测试必须在 `setUp`/`tearDown` 清理临时文件；交付前 `git status` 只能
  出现本次有意修改的文件。

### R5 真实运行、合规取证、进程善后
- 自动化默认不启动 GUI Runner；需要真引擎证据优先
  `GS3D_ENGINE_E2E=1 flutter test`（引擎在测试进程内起落）。
- 确需界面取证时：**禁止 OS 级桌面/窗口截屏**（BitBlt / PrintWindow / 截图工具），
  窗口不得抢前台焦点。合法通道只有两条：
  1. 应用内 `RepaintBoundary` 内存回读（Debug 版经 Flutter inspector
     `ext.flutter.inspector.screenshot`，见 `docs/engineering.md` §5）；
  2. 引擎动作 `frame.capture_png`（显存回读，PNG base64）。
- 收尾必须：正常关窗 → 确认无 `ui_flutter` 进程 → 删除 Runner 目录下
  `tmp/gs3d-control.json`（关窗/强杀都不会自动删）→ 确认 `tmp/` 无残留。

## 三、可验证的开发工作流

### 3.1 环境
- Windows 10/11 + Visual Studio C++ 桌面工具链 + CMake ≥ 3.28.3；
- Vulkan SDK（`VULKAN_SDK` 已设置）与 `glslangValidator`；
- Flutter stable（本机实测 3.47.2 / Dart 3.13.2）；
- Python 3（CMake 配置期硬性依赖，护栏脚本也用它）；
- vcpkg（`VCPKG_ROOT`）提供 vulkan-headers/loader、glslang、nlohmann-json。
  引擎无窗口，**不需要 GLFW**。

### 3.2 构建与启动（本机 2026-12-04 实测）
```powershell
# 一键构建：C++ FFI/MCP → 资源暂存 → Flutter Windows Runner
./scripts/build_flutter_windows.ps1 -Config Release   # 本次 exit 0
./scripts/build_flutter_windows.ps1 -Config Debug     # 取证用 Debug 版

# 启动真实应用
./ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe
# 开发热重载
cd ui_flutter; flutter run -d windows
```
构建脚本末尾会校验 Runner 内 `ui_flutter.exe`、`gs3d_ffi.dll`、`gs3d_mcp.exe`
与两个 SPIR-V 是否存在；缺一即失败。

### 3.3 四道门禁（交付前全部必跑）
| 门禁 | 命令 | 2026-12-04 实测 |
|---|---|---|
| Flutter 测试 | `cd ui_flutter; flutter test` | **340 通过 / 7 跳过**，exit 0 |
| C++ 依赖分层 | `python scripts/check_include_deps.py` | `result = OK` |
| 工程护栏 | `python scripts/check_engineering_guardrails.py` | `result = OK` |
| C++ 单测 | `ctest --test-dir tmp/build-win -C Release --output-on-failure` | **34/34 通过** |

补充约定：
- 真引擎 E2E：`cd ui_flutter; $env:GS3D_ENGINE_E2E='1'; flutter test`
  （需具备可用 Vulkan；E2E 加载**已部署**的 `gs3d_ffi.dll`，
  改 C-ABI 后必须先重新部署，否则旧 DLL 会以 `lookupFunction` 找不到符号假红）。
- 删除文件后必须重跑全部门禁，不得引用删除前的绿色结果。
- 不允许为了让门禁变绿而放宽阈值或删除失败用例。

### 3.4 修改控制面动作（唯一正确做法）
只改 `native/src/ffi/EngineActions.cpp` 一个文件：`make_spec` 声明名字/summary/
schema，handler 校验参数并在渲染线程执行，变更类动作回读 `result.state`。
非法值返回 `invalid_params`，不得静默夹取。随后：
1. 重新编译并**重新部署** `gs3d_ffi.dll` 到 Runner；
2. `ctest`；
3. `GS3D_ENGINE_E2E=1 flutter test`（`engine_test.dart` 断言完整动作集，
   新增动作必须同步该断言）；
4. 同步 `docs/architecture-target.md` §2、`docs/subsystems/action-layer.md`
   与 `docs/operations.md` §4。

完整契约与反例见本文件 §二 R2 与 [`docs/subsystems/action-layer.md`](docs/subsystems/action-layer.md)。

### 3.5 真实运行与截图（合规流程）
1. 构建 Debug 版并启动（可带 `--dart-define=GS3D_BENCH_POINTS=...` 使用
   内置合成地形，或 `--dart-define=GS3D_BENCH_DATASET=<绝对路径 bundle>`）；
2. 从 `flutter run` 输出拿到 VM Service URL，用 inspector
   `getRootWidget` → `screenshot` 取 PNG；
3. 核对截图确实是本应用界面（品牌、面板、点云、状态条读数）；
4. 正常关窗、清理端点文件与进程；
5. 截图存入 `docs/screenshots/`，README 用**相对路径**引用并标注真实平台、
   构建类型、数据场景与取图通道。

禁止用设计稿、占位图或来源不明的图片冒充运行截图。

## 四、文档同步标准（单一真相）

| 主题 | 唯一权威 | 说明 |
|---|---|---|
| 红线/门禁/动作契约 | 本文件 | 其他文档只链接 |
| 产品定位、能力与边界 | [`docs/product.md`](docs/product.md) | 已实现/未实现分开写 |
| 系统架构与模块职责 | [`docs/architecture.md`](docs/architecture.md) | 结构变化必须同步 |
| 工程规范细节（环境/门禁/取证/排障） | [`docs/engineering.md`](docs/engineering.md) | 命令与流程细节 |
| 构建/运行/控制面/MCP/善后 | [`docs/operations.md`](docs/operations.md) | 操作手册 |
| 子系统职责/接口/数据流 | [`docs/subsystems/`](docs/subsystems/) | 每子系统一页 |
| 二进制格式 | [`docs/spec/gs3d-format.md`](docs/spec/gs3d-format.md) | 改格式必须同步 |
| 前端视觉规范 | [`docs/frontend-design-system.md`](docs/frontend-design-system.md) | 令牌实现见 `app_tokens.dart` |
| 过程治理/技术叠加层 | [`docs/RULES.md`](docs/RULES.md) | 不重复红线正文 |
| 文档地图与有效性 | [`docs/index.md`](docs/index.md) | 新增文档必须登记 |

**改代码时至少同步**：
- 模块/目录/依赖变化 → `docs/architecture.md` + 对应 `docs/subsystems/*.md`；
- C-ABI / 动作 / 传输变化 → `docs/architecture-target.md`、`docs/operations.md`、
  `docs/subsystems/engine-runtime.md`、`docs/subsystems/action-layer.md`；
- 构建脚本 / 测试基线变化 → 本文件 §三、`docs/engineering.md`、`README.md`；
- 用户可见能力变化 → `README.md` + `docs/product.md`（未实现的不写成已实现）；
- 新增/删除文档 → `docs/index.md` 登记，历史文档标 **历史**。

写作规则：
- 只写可核对的相对路径与命令；引用行号必须带核对日期。
- 已删除对象只能出现在标注 **历史** 的段落里，标注必须紧邻正文。
- 推断与事实分开；未验证的结论写“待核实”，不得写成经验（见
  [`LESSONS.md`](LESSONS.md)）。

## 五、交付边界与防跑偏

1. 范围只在明确说过的地方打止；“可以顺便改”的重命名/抽模块/加依赖先记录，
   由用户决定。
2. 不伪造通过：编译、测试、截图必须实际执行并原样报告；跳过要写真实原因。
3. 判定死代码/过时文档要四路证据：CMake 源列表（含间接项）、构建树产物、
   `#include` 闭包、跟踪文件引用数。
4. 交付物只落 `tmp/`，收口删除；工作树只保留代码与文档。
5. 未经授权不提交、不推送、不建 PR；不修改其他项目。

## 六、子系统索引

| 子系统 | 页面 | 主要源码 |
|---|---|---|
| 数据格式与读取 | [`subsystems/data-format.md`](docs/subsystems/data-format.md) | `native/{include,src}/data/` |
| 预处理（CSV/DAT → bundle） | [`subsystems/preprocess.md`](docs/subsystems/preprocess.md) | `native/{include,src}/preprocess/`、`native/src/preprocess_main.cpp` |
| Vulkan 渲染 | [`subsystems/render-vulkan.md`](docs/subsystems/render-vulkan.md) | `native/{include,src}/render/` |
| 相机与交互数学 | [`subsystems/camera.md`](docs/subsystems/camera.md) | `native/{include,src}/camera/` |
| 引擎运行时与 C-ABI | [`subsystems/engine-runtime.md`](docs/subsystems/engine-runtime.md) | `native/{include,src}/ffi/` |
| 动作语义层 | [`subsystems/action-layer.md`](docs/subsystems/action-layer.md) | `native/{include,src}/command/`、`native/src/ffi/EngineActions.cpp` |
| 控制面 | [`subsystems/control-plane.md`](docs/subsystems/control-plane.md) | `native/{include,src}/control/` |
| MCP / CLI 接入 | [`subsystems/mcp-cli.md`](docs/subsystems/mcp-cli.md) | `native/include/mcp/`、`native/tools/gs3d_mcp.cpp` |
| 应用支撑（配置/会话/状态） | [`subsystems/app-support.md`](docs/subsystems/app-support.md) | `native/{include,src}/app/` |
| 平台与基础设施 | [`subsystems/platform-util.md`](docs/subsystems/platform-util.md) | `native/{include,src}/{core,platform,util}/` |
| UI 元数据注册表 | [`subsystems/ui-metadata.md`](docs/subsystems/ui-metadata.md) | `native/{include,src}/ui/` |
| Flutter 运行时桥 | [`subsystems/flutter-runtime.md`](docs/subsystems/flutter-runtime.md) | `ui_flutter/lib/src/{ffi,presentation}/` |
| Flutter 工作台界面 | [`subsystems/flutter-ui.md`](docs/subsystems/flutter-ui.md) | `ui_flutter/lib/src/{layouts,widgets,theme}/` |
