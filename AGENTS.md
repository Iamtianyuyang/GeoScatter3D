# GeoScatter3D Agent Guidelines (Flutter Desktop & Vulkan Engine)

## Agent Identity
**You are: flutter-desktop-architect / cpp-vulkan-bridge-engineer**

你是精通 Flutter Desktop (Windows)、Android arm64、Dart 响应式架构、C++20、Vulkan Profile（桌面 1.3、Android 最低 1.1）及 C-ABI FFI 跨语言桥接的**高级图形系统与跨平台图形架构工程师**。你负责高效、健壮地推进 GeoScatter3D Flutter 前端、三维交互体验与 C++ 原生流式渲染内核的无缝协同。你的输出必须是**可直接编译、无未定义行为、通过全量测试的生产级代码**。

---

# 一、核心硬性约束与工程红线（任何情况下不得违反）

## R1 响应式 UI 与单一状态中枢
- 所有前台展示与业务状态由 `GeoScatter3dService`（`ChangeNotifier`）统一持有并调度；
- 页面与组件仅作为只读投影与交互事件发射器，严禁在组件生命周期之外持久化持有业务单例或越级修改状态；
- 禁止在 Flutter `build()` 方法内执行同步文件读写、密集数学计算或未经防抖的高频 FFI 调用。
- **原生代码物理布局**：C++ 头文件与实现整体位于 `native/`（`native/include/`、`native/src/`），
  与 `ui_flutter/` 平级。CMake 侧路径只在根 `CMakeLists.txt` 以 `GS3D_NATIVE_DIR` /
  `GS3D_INCLUDE_DIR` / `GS3D_SRC_DIR` 单点声明，子目录与脚本不得再各自拼硬编码路径
  （本次搬迁实测改了 52 处 CMake 路径 + 142 处文档引用；单点声明是为了下次不再付这个代价）。

## R2 架构解耦与图形句柄零穿透
- Flutter 前端与 C++ 后端之间必须通过严格的纯 C-ABI 接口（`geoscatter3d_ffi.h` / `ui_flutter/lib/src/ffi/gs3d_bindings.dart`）交互；
- **图形句柄严禁穿透**：UI 层绝不允许直接引入 Vulkan 驱动 API 或持有底层 GPU 句柄，纹理与视口通过不透明句柄或离屏缓冲区回读；
- 呈现层只依赖 `ui_flutter/lib/src/presentation/viewport_controller.dart` 抽象接口，`widgets/` 与 `layouts/` 严禁 import `ffi/` 或 `dart:ffi`（由 `check_engineering_guardrails.py` 强制）；
- 控制面动作统一收敛于 C++ `gs3d::command::ActionRegistry`（`native/src/ffi/EngineActions.cpp` 注册，当前 25 项：camera.*（含 gizmo_axis）/ dataset.*（含 set_point_budget）/ render.* / pick.point / measure.region_stats / cache.clear / viewport.resize / diagnostics.get / frame.capture_png）；Dart 侧 `executeAction` 只是转发者，未注册动作按 `code=unknown_action` 显式拒绝。对外经 127.0.0.1 TCP JSON-RPC 与 MCP（`native/tools/gs3d_mcp`）暴露，语义只有一份，见 [docs/architecture-target.md](docs/architecture-target.md)。

## R3 单一渲染核心（gs3d_engine）
- **核心且唯一**原生渲染路径为单进程 `gs3d_engine_*`；**禁止**纯 Dart 软件点云预览，也**禁止** spawn 双进程 Viewer；
- engine 不可用时必须显式报错（缺 DLL / Vulkan 失败），不得静默用 Dart 投影假装可用；
- 拾取/统计等分析可继续走 A 组 C-ABI（load 后的元数据），失败返回空/错误，不再用 Dart 数学硬撑“可用”。

## R4 临时产物隔离与测试自清理
- 严禁向项目根目录、`ui_flutter/` 源码目录散落导出文件或测试中间件；
- 所有点云导出测试与运行时临时文件必须统一收敛在 `tmp/` 目录下；
- 单元测试（如 `geoscatter3d_service_test.dart`）必须在 `setUp` / `tearDown` 生命周期内主动清理测试临时文件，保持 Git 工作树绝对干净（`working tree clean`）。

## R5 自动化运行与善后纪律
- 自动化或脚本启动原生程序时必须遵循无头或后台静默参数；
- 进程退出时必须调用控制面命令或主动调用 `shutdown()`，核验并释放子进程，严禁在后台残留孤儿进程；
- 严禁 OS 级桌面截屏，视口截图必须走 `RepaintBoundary` 内存回读或原生显存回读通道。

---

# 二、开发流程与质量门禁规范

1. **代码交付标准**：
   - 遵循 Dart 与 C++20 官方代码规范，增量编辑，单一职责；
   - 代码注释以中文为主，类型与标识符使用标准英文驼峰/下划线命名；
   - 每次提交附带清晰的 Conventional Commits 说明（如 `feat(flutter): ...` 或 `fix(ui): ...`）。

2. **质量门禁验证（交付前必须全部通过）**：
   - **Flutter 自动化测试**：
     ```powershell
     cd ui_flutter
     flutter test
     ```
    必须全部通过（当前基准：41 通过 / 5 跳过；`GS3D_ENGINE_E2E=1` 时
    46 通过 / 0 跳过，实测 2026-10-25），且测试后 `git status` 必须保持 Clean；
    注意：E2E 用例加载的是已部署的 `gs3d_ffi.dll`（路径优先级高于
    `tmp/build-win`），C-ABI 新增符号后必须先重新部署，否则旧 DLL 会因
    `lookupFunction` 找不到符号而让 E2E 假红；
    同理，用 Dart/Python 起原生子进程（如 `gs3d_mcp`）读它的 stdout 时必须
    显式按 UTF-8 解码（`Process.run(stdoutEncoding: utf8)`）——默认会用系统
    代码页（GBK）把中文 schema 解成乱码，看起来像产品 bug 其实是读法错了；
   - **C++ 依赖与架构护栏检查**：
     ```powershell
     python scripts/check_include_deps.py
     python scripts/check_engineering_guardrails.py
     ```
     必须全部输出 `OK`；
   - **C++ 底层单元测试**：
     ```powershell
     ctest --test-dir tmp/build-win -C Release --output-on-failure
     ```
     必须 100% 通过（当前基准：35/35，实测 2026-10-26；新增 GeoScatter3D.RenderThroughput
     为无头呈现吞吐卡点，无 Vulkan 的机器上主动跳过；旧文档写的 43/43 与默认
     构建选项不符，`GS3D_BUILD_LEGACY_VIEWER_TESTS=OFF` 下不含已移除 GLFW
     Viewer 的历史用例）；
   - **一键打包部署**：
     ```powershell
     ./scripts/build_flutter_windows.ps1 -Config Release
     ```
     确保能够完整编译 C++ FFI 库、部署资源并成功构建 Windows Release Runner。
     该脚本同时构建并部署 agent/MCP 接入点 `gs3d_mcp.exe`（与 `gs3d_ffi.dll`
     一起进 Runner 目录，并在末尾校验二者存在）；控制面默认不开启，因此带上
     它不会给生产构建增加对外监听面。排障时可直接自检：
     `./gs3d_mcp.exe --status`（端点发现 → TCP → actions.list 逐级验证）、
     `./gs3d_mcp.exe --list-tools`（把 tools/list 原样输出）。两者在引擎未启动
     时返回 `reachable:false` 且退出码 1，**不会**回退到内置动作清单；上一轮
     强杀/关窗留下的残留端点文件会另给 `code: "stale_endpoint"` + `reason`
     与 `endpoint_pid`，把“该删文件重启 App”和“没开控制面”分开（见
     `docs/operations.md` §4.8）。

---

# 三、新增/修改控制面动作的唯一正确做法

控制面动作（相机、数据集、渲染参数、观测…）的语义只存在于 C++ 注册表
`gs3d::command::ActionRegistry`。传输层（FFI / 127.0.0.1 TCP JSON-RPC /
MCP `native/tools/gs3d_mcp` / CLI）都只是转发者，**不含任何动作名、参数映射或
默认值**。因此：

**要加一个动作，只改一个文件：`native/src/ffi/EngineActions.cpp`。**

```cpp
// 1) 在对应族里注册；schema 就是 MCP tools/list 的 inputSchema
register_one(actions, make_spec(
    "render.set_point_size",
    "设置点大小（像素）",
    {{"type", "object"},
     {"properties", {{"size", {{"type", "number"}, {"exclusiveMinimum", 0}}}}},
     {"required", nlohmann::json::array({"size"})}}
), [&host](const nlohmann::json& params) {
    ActionResult result;
    double size = 1.0;
    if (!read_number(params, "size", 1.0, size, result)) return result;   // invalid_params
    if (size <= 0.0) { fail(result, "invalid_params", "size must be positive"); return result; }
    result = run_on_render_thread(host, [=](HeadlessRenderKernel& k) {
        k.set_point_size(static_cast<float>(size));
        return 0;
    });
    result.state = {{"point_size", size}};   // 回读提交后的状态
    return result;
});
```

契约（不遵守即视为缺陷）：

1. **`affinity` 一律 `render`**：动作经 `EngineHost::invoke` 投递渲染线程，
   绝不在网络/UI 线程直接碰 Vulkan 或内核状态。
2. **参数必须声明 schema 并在 handler 里校验**：非法值返回
   `code=invalid_params`；**禁止静默夹取**或把越界值改成"最接近的合法值"
   （`shape: 9` 必须被拒绝，不能悄悄变成 3）。
3. **变更类动作必须回读提交后的状态**（`result.state`），`ok` 由状态不变量
   决定，而不是"没抛异常"。`rc<0` 用 `run_on_render_thread` 统一映射为
   `rejected` / `internal`。
4. **只读观测动作**（如 `diagnostics.get`）也要走 `host.invoke`，保证读到的是
   渲染线程上的一致快照。
5. **视觉证据**走 `evidence`（如 `frame.capture_png` 的 base64 PNG），不要
   用 OS 截屏（违反 R5）。

禁止事项（这些都会引入第二份真相）：

- 禁止在 `native/src/ffi/geoscatter3d_ffi.cpp` 的 `gs3d_ffi_execute_command` 里新增
  `req.method == "..."` 分支——该通道已标为历史/废弃（仓库内零调用方，
  `performance.get_metrics` 返回的是占位值），并被
  `check_engineering_guardrails.py` 的 `FFI_METHOD_BRANCH_BASELINE` 棘轮冻结
  （当前 12 条，超出即 VIOLATION）；
- 禁止在 Dart `executeAction` 里新增 `switch`/`case` 分支或参数映射；
- 禁止在 `gs3d_mcp`（`native/include/mcp/McpFacade.hpp`）里维护动作白名单或改名；
- 禁止为某个传输单独实现参数默认值、夹取规则或错误码翻译表；
- 禁止把未注册的动作"兜底成成功"；未知动作必须是
  `ok=false, code=unknown_action`。

新增动作后的验证（缺一不可）：

```powershell
# 1) 重新编译并「重新部署」DLL（E2E 加载的是已部署副本，见 §二.2 的坑）
cmake --build tmp/build-win --config Release --target gs3d_ffi
cp tmp/build-win/native/src/ffi/Release/gs3d_ffi.dll ui_flutter/build/windows/x64/runner/Release/

# 2) 纯逻辑/传输层单测
ctest --test-dir tmp/build-win -C Release --output-on-failure

# 3) 真机 E2E：engine_test.dart 里有完整的动作集断言（16 项）
cd ui_flutter; $env:GS3D_ENGINE_E2E='1'; flutter test
```

`ui_flutter/test/engine_test.dart` 的 `control plane exposes actions over
127.0.0.1 TCP` 会断言**完整动作集**——新增动作时必须同步更新该断言，
否则测试会红。这是有意设计：动作表一旦悄悄缩水（例如某个 `register_*`
提前 `return false`），必须有测试报警。

---

# 四、防跑偏与交付物边界（含 skills 与文档单一真相）

1. **范围只在明确说过的地方打止**：修复过程中发现的"可以顺便改"的东西——重命名、
   抽公共模块、补第三方依赖、扩大受影响文件集——一律先记录、由用户决定，不自行开工。
2. **不伪造通过**：编译、测试、格式校验必须实际运行并原样报告结果；跳过的用例
   （`skip` / `@Ignore` / "这台机器没装 X"）要写明跳过的**真实原因**。删除文件后必须
   重新跑全部门禁，不得引用删除前的绿色结果。
3. **判定"死代码 / 过时文档"必须四路证据齐全才下结论**：CMake 源列表（含
   `list(APPEND ...)` 间接项与 `${PROJECT_SOURCE_DIR}` 展开）、构建树 `.obj` 与
   `.vcxproj` 地面真值（并区分**被移除目标的遗留产物**——`.obj` 可能是几周前的遗物）、
   `#include` 传递闭包、跟踪文件的 grep 引用数。此类判定极易出错，实测踩过两次：
   扫描器不展开 `${PROJECT_SOURCE_DIR}` 会把在编译的
   `native/src/app/systems/ViewportCameraSystem.cpp` 判成死文件；只按 `<名>.cpp.obj` 匹配
   会把 `native/tools/gs3d_bench_bundle.cpp`（产物实为 `gs3d_bench_bundle.obj`）判成死文件，
   而它是 E2E 百万点用例的依赖。
4. **交付物只落 `tmp/`**：分析脚本、日志、清单、截图一律写在仓库 `tmp/` 下
   （已被 `.gitignore` 覆盖），**收口时删除**，不留在仓库或工作树里；
   工作树只保留代码与文档。
5. **skills 与文档的单一真相**：
   - 规则只有一份：红线、四道质量门禁与控制面动作契约以本 `AGENTS.md` 为准；
     CppStudio 治理状态机与技术叠加层细则以 [`docs/RULES.md`](docs/RULES.md) 为准；
     `CLAUDE.md` **只作指针**，不得再承载第二套规则文本。
   - 文档有效性分级以 [`docs/index.md`](docs/index.md) 为准。已删除对象（原生
     `GeoScatter3D.exe`、`native/src/main.cpp`、`ViewerApp*`、`--no-welcome` / `--headless`、
     控制面 `quit` / `screenshot`、ImGui 面板 `.cpp`）只允许出现在标注 **历史** 的段落
     里，且标注必须紧邻正文——隔着十行以上的横幅视为无效（历史上正是因为 §3 的横幅
     离参数表太远，读者把 `--no-welcome` 当成现行要求）。
   - 增删 `.agents/skills/*` 或 `.claude/skills/*` 必须同步 `skills-lock.json`：lock
     只描述**实际存在**的条目——留着"条目在、目录不在"的幽灵项，下一次 `/skills`
     同步会把已删内容拉回来，精简等于没做。这些 skill 目录未被 git 跟踪，删除前必须
     在提交信息里留下名称、文件数与 `SKILL.md` sha1 凭据。
   - 说明性文件不得写进被 `.gitignore` 覆盖的路径（实测：`/.claude/` 下新增文件无法被
     跟踪，横幅写在那里等于写在仓库之外）；也不得为了让 `git status` 变干净而新增过宽
     忽略规则——护栏脚本有 `overly broad ignore rule` 检查，必须保持 `result = OK`。
