# 工程规范（唯一权威）

> 状态：现行 | 核对基准：2026-12-04（本机 Windows 11 实跑）
>
> 本文是**工程操作细节**的权威：环境、构建、门禁、动作扩展、真实运行与
> 取证、排障。红线与“必须遵守什么”以 [`../AGENTS.md`](../AGENTS.md) 为准；
> 本文解释“怎么做、怎么验证”。

## 1. 环境

| 组件 | 要求 | 本机实测 |
|---|---|---|
| OS | Windows 10/11 x64 | Windows 11 Pro 26200 |
| 编译器 | MSVC C++20（VS 桌面工具链） | 可用 |
| CMake | ≥ 3.28.3 | 可用 |
| Vulkan SDK | 含 `glslangValidator` | 1.4.357.0 |
| Python | 3.x（配置期与护栏脚本） | 3.12.11（uv 管理） |
| Flutter/Dart | stable | 3.47.2 / 3.13.2 |
| vcpkg | `VCPKG_ROOT`，提供 vulkan-headers/loader、glslang、nlohmann-json | 可用 |

> 引擎无窗口，**不需要 GLFW**；旧文档里的 GLFW 依赖已随 ImGui 前端删除。

## 2. 构建

```powershell
# 原生 + 资源暂存 + Flutter Runner（推荐）
./scripts/build_flutter_windows.ps1 -Config Release
./scripts/build_flutter_windows.ps1 -Config Debug      # 需要 inspector 取证时

# 仅原生（跳过 Flutter）
./scripts/build_flutter_windows.ps1 -Config Release -NativeOnly

# 手工构建（排查脚本问题时）
cmake -S . -B tmp/build-win -DBUILD_TESTING=ON `
  -DCMAKE_TOOLCHAIN_FILE="$env:VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake"
cmake --build tmp/build-win --config Release --target gs3d_ffi gs3d_mcp --parallel
```

构建脚本的关键行为（不要绕过）：
- 暂存目录 `tmp/flutter-native/<Config>` 每次重建（避免已删除资源残留出货）；
- 资源取“源树 `native/assets` + 构建树 `generated-assets/shaders/*.spv`”；
- 末尾校验 Runner 内 `ui_flutter.exe`、`gs3d_ffi.dll`、`gs3d_mcp.exe`、
  `assets/shaders/point.vert.spv`、`point.frag.spv`。

## 3. 门禁

| 门禁 | 命令 | 通过判据 |
|---|---|---|
| Flutter | `cd ui_flutter; flutter test` | 全绿；2026-12-04 = 340 通过 / 7 跳过 |
| 依赖分层 | `python scripts/check_include_deps.py` | `result = OK` |
| 工程护栏 | `python scripts/check_engineering_guardrails.py` | `result = OK` |
| C++ 单测 | `ctest --test-dir tmp/build-win -C Release --output-on-failure` | 34/34；RenderThroughput 无 Vulkan 时主动跳过 |
| 真引擎 E2E | `cd ui_flutter; $env:GS3D_ENGINE_E2E='1'; flutter test` | 需要可用 Vulkan + 已部署 DLL |

注意事项：
- E2E 的 DLL 查找顺序是 `exe 目录 → Runner Release → tmp/build-win Release`，
  改动 C-ABI 后必须重新部署，否则旧 DLL 会 `lookupFunction` 失败假红。
- 删除测试/源码后必须重跑全部门禁；不能引用删除前的绿色结果。
- 护栏脚本的行数预算只允许下降；新增超预算文件会被判 VIOLATION。
- CI：`.github/workflows/windows-build.yml` 在 Windows 上跑 vcpkg 构建、
  ctest 与 Flutter 测试；Linux job 只做构建 + ctest（无 GPU 用例）。

## 4. 新增/修改控制面动作

唯一改动点是 `native/src/ffi/EngineActions.cpp`：

1. `make_spec(name, summary, params_schema)` 声明动作；schema 同时是 MCP
   `inputSchema` 与 `actions.describe` 的来源。
2. handler 校验参数：非法返回 `invalid_params`，**不得夹取**。
3. 变更类动作经 `run_on_render_thread` 在渲染线程执行，并在 `result.state`
   回读提交后的值；只读观测也走 `invoke`，保证读到一致快照。
4. 视觉证据放 `result.evidence`（如 `frame.capture_png` 的 base64 PNG），
   不允许 OS 截屏。
5. 验证：
   ```powershell
   cmake --build tmp/build-win --config Release --target gs3d_ffi
   Copy-Item tmp/build-win/native/src/ffi/Release/gs3d_ffi.dll `
     ui_flutter/build/windows/x64/runner/Release/ -Force
   ctest --test-dir tmp/build-win -C Release --output-on-failure
   cd ui_flutter; $env:GS3D_ENGINE_E2E='1'; flutter test
   ```
6. 同步文档：`docs/architecture-target.md` §2、`docs/subsystems/action-layer.md`、
   `docs/operations.md` §4；动作数变化还要改 `AGENTS.md` §一与 README。

禁止：在 `gs3d_ffi_execute_command` 加 `method` 分支；在 Dart
`executeAction` 加 `switch/case`；在 MCP facade 维护白名单；为单个传输写
默认值/夹取规则/错误码翻译表。

## 5. 真实运行与截图（R5 合规）

### 5.1 启动
```powershell
# 用已部署的 Release 产物
./ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe

# 或 Debug + VM Service（取证用）
cd ui_flutter
flutter run -d windows --debug --dart-define=GS3D_BENCH_POINTS=200000
```
`flutter run` 输出 `A Dart VM Service on Windows is available at:
http://127.0.0.1:<port>/<token>/`，记下 URL。

### 5.2 应用内截图（唯一允许的整窗通道）
在 Debug 模式下，通过 VM Service WebSocket 调用 Flutter inspector：

1. `getVM` → 取 `main` isolate 的 `id`；
2. `ext.flutter.inspector.getRootWidget`（`objectGroup` 任意）→ 返回节点 JSON，
   取根节点的 **`valueId`**（不是 `objectId`）；
3. `ext.flutter.inspector.screenshot`，参数 `{isolateId, id: valueId,
   width, height, maxPixelRatio}` → `result` 为 base64 PNG；
4. 写入 `docs/screenshots/`，人工核对确实是本应用界面。

说明：该扩展只在 Debug 断言下注册；`maxPixelRatio` 控制输出清晰度；
`width/height` 是输出上限。视口内容若是外部纹理（Android 零拷贝）不会进入
Skia 图层，Android 取证改用 `frame.capture_png` 或设备原生通道。

### 5.3 引擎截图（视口证据）
```powershell
$env:GS3D_CONTROL_PORT='auto'
Start-Process ./ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe -WorkingDirectory C:\Windows
./ui_flutter/build/windows/x64/runner/Release/gs3d_mcp.exe --invoke frame.capture_png
```
返回 `evidence.base64`，宽高等于实际渲染分辨率。

### 5.4 收尾（必做）
```powershell
Get-Process -Name ui_flutter -ErrorAction SilentlyContinue | Select-Object Id
Remove-Item ui_flutter/build/windows/x64/runner/<Config>/tmp/gs3d-control.json -ErrorAction SilentlyContinue
```
关窗/强杀都不会删端点文件；只有 `controlStop()`/引擎销毁会删。

## 6. 测试清单

**Flutter**（`ui_flutter/test/`，共 26 个文件）：服务与动作状态
（`engine_test`、`action_state_notify_test`、`dataset_label_test`）、
视口与帧（`viewport_canvas_test`、`frame_freshness_test`、
`frame_telemetry_test`）、面板（data/appearance/analysis）、主壳与响应式
（`main_shell_test`、`interaction_stress_matrix_test`）、点击覆盖与审计
（`interaction_click_coverage_test`、`interaction_inventory_test`）、
设计令牌与读数单一来源。集成测试在 `ui_flutter/integration_test/`
（`engine_smoke_test.dart`、`tile_streaming_device_test.dart`）。

**C++**（`native/tests/`，ctest 34 项）：格式与数据
（Gs3dFormat/V2/Exporter/RegionStats）、流式与 LOD（TileStreaming、LodBuilder）、
动作与控制面（ActionRegistry、ControlPlane、JsonRpc、McpFacade）、引擎与
呈现（EngineHost、PresentSurface、RenderThroughput、VulkanCoreContract）、
配置/状态/相机/护栏（AppConfig、BenchmarkSession、ViewerFrameClock、
ViewportCameraSystem、ViewportInteraction、ViewportPresentationState、
IncludeDeps、EngineeringGuardrails、FreshClone*）。

## 7. 常见故障排查

| 现象 | 先查 | 处理 |
|---|---|---|
| E2E 报符号找不到 | 是否加载了旧 DLL | 重新部署 `gs3d_ffi.dll` 后重跑 |
| `--status` 说端口无人监听 | 是否开了控制面 | 设 `GS3D_CONTROL_PORT`；看 App 日志监听行 |
| `--status` 报 `stale_endpoint` | 端点文件 pid 是否已退出 | 删 `tmp/gs3d-control.json` 后重启 App |
| 子进程中文乱码 | 解码方式 | Dart `Process.run(stdoutEncoding: utf8)`；Python 显式 UTF-8 |
| bundle 找不到 | 路径是否相对 | 用绝对路径；看错误里的 `searched` 列表 |
| 截图是空白/旧画面 | 取图通道 | 用 inspector（Debug）或 `frame.capture_png`；确认出帧 |
| `flutter test` 卡住 | 代理拦截 localhost | 设 `NO_PROXY=localhost,127.0.0.1` |
| `python` 打开应用商店 | 用了 WindowsApps 别名 | 用真实 Python 3 解释器（如 uv 管理的 python.exe） |

## 8. 文档同步

改代码前先看 [`../AGENTS.md`](../AGENTS.md) §四的矩阵。最小要求：
- 结构/依赖变化 → `docs/architecture.md` + 对应 `docs/subsystems/*.md`；
- 动作/ABI/传输变化 → `docs/architecture-target.md`、`docs/operations.md`、
  `docs/subsystems/engine-runtime.md`、`action-layer.md`；
- 构建/测试基线变化 → `AGENTS.md` §三、本文 §2–§3、`README.md`；
- 用户可见能力变化 → `README.md`、`docs/product.md`（未实现的不写成已实现）；
- 新增文档 → `docs/index.md` 登记；删除对象只在“历史”段落出现。

## 9. 提交与协作

- 分支从 `main` 新建；提交信息用 Conventional Commits
  （`feat(flutter): ...`、`fix(ui): ...`、`docs: ...`）。
- PR 正文列出改动、验证证据（命令/日志/截图路径）与已知边界。
- 不提交密钥/凭据；不编辑 `third_party/` 下的 vendored 代码。
- 未经用户授权不提交、不推送、不建 PR。
