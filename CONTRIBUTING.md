# Contributing

> 开发红线、门禁与文档同步标准的唯一入口是 [`AGENTS.md`](AGENTS.md)；
> 工程操作细节见 [`docs/engineering.md`](docs/engineering.md)。本文只保留
> 最短的协作清单，不重复规则正文。

## 快速开始

```powershell
git submodule update --init --recursive
./scripts/build_flutter_windows.ps1 -Config Release
./ui_flutter/build/windows/x64/runner/Release/ui_flutter.exe
```

依赖：Visual Studio C++ 桌面工具链、CMake ≥ 3.28.3、Vulkan SDK（含
`glslangValidator`）、Python 3、Flutter stable、vcpkg（vulkan-headers/loader、
glslang、nlohmann-json）。引擎无窗口，不需要 GLFW。

## 提交前门禁

```powershell
cd ui_flutter; flutter test
python scripts/check_include_deps.py
python scripts/check_engineering_guardrails.py
ctest --test-dir tmp/build-win -C Release --output-on-failure
```

四条都必须通过；删除文件后重跑，不引用旧结果。真引擎 E2E：
`cd ui_flutter; $env:GS3D_ENGINE_E2E='1'; flutter test`。

## 改动约定

- 新增/修改控制面动作：只改 `native/src/ffi/EngineActions.cpp`，并按
  `AGENTS.md` §3.4 重新部署 DLL、更新 E2E 动作集断言。
- 格式变更：同步 `docs/spec/gs3d-format.md` 与格式测试。
- 结构/依赖变化：同步 `docs/architecture.md` 与对应
  [`docs/subsystems/`](docs/subsystems/) 页面。
- 用户可见能力变化：同步 `README.md` 与 [`docs/product.md`](docs/product.md)，
  未实现的能力不得写成已实现。
- 临时产物只落 `tmp/`，提交前清理；工作树只保留代码与文档。

## PR 流程

1. 从 `main` 新建分支（`feat/...`、`fix/...`、`docs/...`）；
2. 提交信息用 Conventional Commits（可带模块标签，如 `fix(ui): ...`）；
3. PR 正文列出改动、验证证据（命令/日志/截图路径）与已知边界；
4. CI（`.github/workflows/windows-build.yml`）跑 C++ 构建/ctest 与 Flutter
   测试；Linux job 只做无 GPU 的构建与 ctest；
5. 未经维护者授权不提交、不推送、不建 PR。

## 行为准则

- 不提交密钥/凭据；不编辑 `third_party/` 下的 vendored 代码。
- 不为了让 CI 变绿而删除失败用例或放宽阈值。
- 文档与代码冲突时以代码为准，并立即修正文档。
