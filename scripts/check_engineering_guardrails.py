#!/usr/bin/env python3

from __future__ import annotations

import ast
import os
import pathlib
import re
import subprocess
import sys


FORBIDDEN_TRACKED_PREFIXES = (
    ".cursor/",
    ".dbg/",
    ".idea/",
    ".tools/",
    ".vscode/",
)

SHARED_VSCODE_FILES = {".vscode/launch.json", ".vscode/tasks.json", ".vscode/extensions.json"}

SOURCE_SUFFIXES = {".cpp", ".hpp"}
PORTABILITY_PATHS = {
    pathlib.PurePosixPath("CMakeLists.txt"),
}

RAW_LOG_PATTERNS = (
    re.compile(r"\bstd::(?:cout|cerr)\b"),
    re.compile(r"\b(?:std::)?f(?:printf|puts)\s*\(\s*stderr\b"),
)
ABSOLUTE_MACHINE_PATH = re.compile(
    r"(?:/[Hh]ome/|/[Uu]sers/|[A-Za-z]:[\\/](?:Users|home)[\\/])"
)
# 原生代码物理布局：C++ 头文件与源文件整体在 native/ 下（根 CMakeLists 的
# GS3D_NATIVE_DIR / GS3D_INCLUDE_DIR / GS3D_SRC_DIR 是同一件事的单点声明）。
NATIVE_DIR = "native"

IGNORE_SCOPE_PROBES = (
    "docs/guardrail-screenshot.png",
    "docs/guardrail-report.html",
    "examples/guardrail-session.log",
    f"{NATIVE_DIR}/src/data/guardrail-new-source.cpp",
)

# 呈现层不得直接依赖原生传输实现（R2：图形句柄零穿透）。
# `widgets/` 与 `layouts/` 只能看到 presentation/viewport_controller.dart。
FLUTTER_PRESENTATION_DIRS = (
    "ui_flutter/lib/src/layouts/",
    "ui_flutter/lib/src/widgets/",
)
FLUTTER_FORBIDDEN_IMPORT_TOKENS = (
    "../ffi/",
    "package:ui_flutter/src/ffi/",
    "dart:ffi",
)
LINE_BUDGETS = {
    # 旧 GLFW viewer（ViewerApp.cpp 与 ViewerApp::run()）已随前端全量迁移到
    # Flutter 而删除（a690eb6），它们的行数预算一并移除。
    "native/src/app/AppConfig.cpp": 763,
}

# 基线里的 key 是**旧路径**时的映射表：护栏原本按 key 字符串去 HEAD^ 取值，
# 于是"给文件搬家"会直接报 baseline line budget missing —— 等于禁止重构。
# 这里显式登记搬家前后的路径，数值棘轮（预算只许降不许升）保持不变。
LINE_BUDGET_LAYOUT_RENAMES = {
    "native/src/app/AppConfig.cpp": "src/app/AppConfig.cpp",
}

# 聚合体绝对预算（ratchet）。
#
# 与 LINE_BUDGETS 不同，这里**不依赖基线提交**（LINE_BUDGETS 的 baseline 检查
# 要求基线里已有同名 key，新加 key 反而会报错），因此用固定上限盯住「最容易
# 继续膨胀、且不属于单一系统」的聚合载体。上调必须在提交信息里说明理由。
# 第二份命令面的增长棘轮（ratchet）。
#
# 控制面动作的语义只应存在于 gs3d::command::ActionRegistry（AGENTS.md §三）。
# A 组 gs3d_ffi_execute_command 里那串 `req.method == "..."` 是历史遗留的第二份
# 分支表；仓库内已无调用方，但删它属于对外 ABI 变更，需要单独一片。这里先把
# 它冻结住：新增 method 分支一律 VIOLATION，逼新动作走注册表。
FFI_METHOD_BRANCH_BASELINE = {
    "native/src/ffi/geoscatter3d_ffi.cpp": 12,
}

AGGREGATE_LINE_BUDGETS = {
    "native/include/app/AppState.hpp": 660,
    # ViewerAppGpuPick.hpp / ViewerAppTileStreaming.cpp 已随第二波死代码删除。
}


def line_budgets_from_source(source: str) -> dict[str, int] | None:
    try:
        module = ast.parse(source)
        assignment = next(
            node for node in module.body
            if isinstance(node, ast.Assign) and any(
                isinstance(target, ast.Name) and target.id == "LINE_BUDGETS"
                for target in node.targets
            )
        )
        parsed = ast.literal_eval(assignment.value)
    except (StopIteration, SyntaxError, ValueError):
        return None

    if not isinstance(parsed, dict) or not all(
        isinstance(subject, str) and isinstance(budget, int)
        for subject, budget in parsed.items()
    ):
        return None
    return parsed


def line_budgets_at_revision(
    root: pathlib.Path,
    revision: str,
) -> dict[str, int] | None:
    previous = subprocess.run(
        ["git", "show", f"{revision}:scripts/check_engineering_guardrails.py"],
        cwd=root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        # Git stores source as UTF-8.  Do not use Windows' process locale
        # (cp1252 on hosted runners), because historical comments are Chinese.
        encoding="utf-8",
    )
    if previous.returncode != 0:
        return None
    return line_budgets_from_source(previous.stdout)


def git_revision(
    root: pathlib.Path,
    *args: str,
) -> str | None:
    result = subprocess.run(
        ["git", *args],
        cwd=root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        encoding="utf-8",
    )
    if result.returncode != 0:
        return None
    return result.stdout.strip()


def line_budget_baseline(
    root: pathlib.Path,
) -> tuple[dict[str, int], str] | None:
    """Return the immutable line-budget baseline for this checked tree.

    Local runs compare against HEAD^ for fast feedback.  Pull-request CI sets
    GITHUB_BASE_REF and compares against the merge-base with that base branch,
    so a budget cannot be raised in one commit and cosmetically lowered in a
    later head commit.  This first PR predates the guardrail on main, so its
    transitional baseline is the first commit on the PR that introduced a
    complete LINE_BUDGETS mapping; once merged, all later PRs use main.
    """
    base_ref = os.environ.get("GITHUB_BASE_REF")
    if not base_ref:
        parent = git_revision(root, "rev-parse", "--verify", "HEAD^")
        if parent is None:
            return None
        budgets = line_budgets_at_revision(root, parent)
        if budgets is None:
            return None
        return budgets, f"parent {parent[:12]}"

    merge_base = git_revision(
        root,
        "merge-base",
        "HEAD",
        f"origin/{base_ref}",
    )
    if merge_base is None:
        return None

    budgets = line_budgets_at_revision(root, merge_base)
    if budgets is not None:
        return budgets, f"merge-base {merge_base[:12]}"

    introduced_revisions = git_revision(
        root,
        "rev-list",
        "--reverse",
        f"{merge_base}..HEAD",
        "--",
        "scripts/check_engineering_guardrails.py",
    )
    if introduced_revisions is None:
        return None
    for revision in introduced_revisions.splitlines():
        budgets = line_budgets_at_revision(root, revision)
        if budgets is not None:
            return budgets, f"first guardrail policy {revision[:12]}"
    return None


def tracked_files(root: pathlib.Path) -> list[pathlib.PurePosixPath]:
    result = subprocess.run(
        ["git", "ls-files", "-z"],
        cwd=root,
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    return [
        pathlib.PurePosixPath(item)
        for item in result.stdout.decode("utf-8").split("\0")
        if item and (root / item).is_file()
    ]


def is_ignored(root: pathlib.Path, candidate: str) -> bool:
    result = subprocess.run(
        ["git", "check-ignore", "--quiet", "--no-index", candidate],
        cwd=root,
        check=False,
    )
    return result.returncode == 0


def check_android_release_contract(
    root: pathlib.Path,
    violations: list[str],
) -> None:
    """Validate Android store filtering and release-signing invariants."""
    manifest_path = root / "ui_flutter/android/app/src/main/AndroidManifest.xml"
    gradle_path = root / "ui_flutter/android/app/build.gradle.kts"

    if not manifest_path.is_file():
        violations.append("Android manifest is missing")
    else:
        manifest = manifest_path.read_text(encoding="utf-8")
        vulkan_feature = re.search(
            r"<uses-feature\b[^>]*android:name=\"android\.hardware\.vulkan\.version\""
            r"[^>]*/>",
            manifest,
            flags=re.DOTALL,
        )
        if vulkan_feature is None:
            violations.append("Android manifest must require Vulkan 1.1")
        else:
            feature = vulkan_feature.group(0)
            if 'android:version="0x00401000"' not in feature:
                violations.append("Android manifest Vulkan feature is below Vulkan 1.1")
            if 'android:required="true"' not in feature:
                violations.append("Android Vulkan feature must be required")

    if not gradle_path.is_file():
        violations.append("Android app Gradle build file is missing")
    else:
        gradle = gradle_path.read_text(encoding="utf-8")
        if 'signingConfigs.getByName("debug")' in gradle:
            violations.append("Android release build must not fall back to the debug signing config")
        if "releaseTaskRequested" not in gradle:
            violations.append("Android release build must guard missing production signing config")
        if 'signingConfig = signingConfigs.getByName("release")' not in gradle:
            violations.append("Android release build must use the production release signing config")


def check_command_surface_ratchet(
    root: pathlib.Path, violations: list[str]
) -> None:
    """禁止在 FFI 里长出第二份命令分支表。"""
    for relative, budget in FFI_METHOD_BRANCH_BASELINE.items():
        path = root / relative
        if not path.exists():
            violations.append(f"command-surface target missing: {relative}")
            continue
        content = path.read_text(encoding="utf-8")
        branches = content.count('req.method == "')
        if branches > budget:
            violations.append(
                "second command surface grew: "
                f"{relative} has {branches} `req.method ==` branches, "
                f"baseline={budget}. Register the action in "
                "gs3d::command::ActionRegistry (native/src/ffi/EngineActions.cpp) "
                "instead; see AGENTS.md section 3."
            )


def check_aggregate_line_budgets(
    root: pathlib.Path, violations: list[str]
) -> None:
    """聚合体绝对行数预算：只防无声膨胀，不做结构性断言。"""
    for relative, budget in AGGREGATE_LINE_BUDGETS.items():
        path = root / relative
        if not path.exists():
            violations.append(f"aggregate budget target missing: {relative}")
            continue
        lines = len(path.read_text(encoding="utf-8").splitlines())
        if lines > budget:
            violations.append(
                "aggregate line budget exceeded: "
                f"{relative}={lines}, budget={budget}"
            )


def check_flutter_presentation_boundary(
    root: pathlib.Path,
    tracked: list[pathlib.PurePosixPath],
    violations: list[str],
) -> None:
    """禁止 Flutter 呈现层直接引用 ffi/ 或 dart:ffi。"""
    for path in tracked:
        path_string = path.as_posix()
        if not path_string.startswith(FLUTTER_PRESENTATION_DIRS):
            continue
        if path.suffix != ".dart":
            continue
        content = (root / path).read_text(encoding="utf-8")
        for line in content.splitlines():
            stripped = line.strip()
            if not stripped.startswith("import "):
                continue
            for token in FLUTTER_FORBIDDEN_IMPORT_TOKENS:
                if token in stripped:
                    violations.append(
                        "flutter presentation boundary: "
                        f"{path_string} imports {token} "
                        "(use presentation/viewport_controller.dart)"
                    )
                    break


# ── 静止跳帧的场景版本守卫（B2）───────────────────────────────────────────────
#
# 内核用 scene_epoch_ 判断"画面自上一帧以来有没有变过"，据此跳过整帧重画与整帧回读
# （实测无输入时前台仍以 ~120fps 重画同一张图，吃掉 78.7% 单核、393.8MB/s 带宽）。
# 这个机制的失效方式是**画面冻结**：某个会改变输出的入口忘了 touch_scene()，
# 用户表现为"转不动 / 调了没反应"，比慢严重得多。
#
# 所以这里强制：HeadlessRenderKernel 每个公开可变方法要么在自己的定义里
# touch_scene()，要么出现在下面这份**带理由的豁免名单**里。
# 新增方法默认违规——不靠人记得，也不靠 code review 的运气。
# 名单里的条目如果其实已经 touch_scene() 也要报（过期豁免同样是债）。
SCENE_EPOCH_EXEMPT: dict[str, str] = {
    "render_rgba": "帧入口本身：它消耗 epoch（帧尾把 rendered_epoch_ 对齐），不是变更源",
    "present_frame": "present 通路出帧：同上，消耗而非改变场景",
    "pick_point": "只读拾取查询：拾取标记画在 Flutter 层，不影响引擎输出像素",
    "export_dataset": "写文件，不改变内存中的场景",
    "encode_last_frame_png": "编码最近一帧，只读",
    "load_sample": "仅转发给 load_synthetic()，那边已在锁内推动 epoch"
                   "（本方法自己不持锁，在这里写 epoch 会是数据竞争）",
}


def check_scene_epoch_guard(root: pathlib.Path, violations: list[str]) -> None:
    header_path = root / f"{NATIVE_DIR}/include/ffi/HeadlessRenderKernel.hpp"
    impl_path = root / f"{NATIVE_DIR}/src/ffi/HeadlessRenderKernel.cpp"
    if not header_path.exists() or not impl_path.exists():
        violations.append("scene epoch guard: HeadlessRenderKernel source missing")
        return

    header = header_path.read_text(encoding="utf-8")
    marker = "class HeadlessRenderKernel"
    if marker not in header:
        violations.append("scene epoch guard: class marker not found in header")
        return
    public_part = header[header.index(marker):].split(chr(10) + "private:")[0]

    # 公开可变方法声明（const 方法不会改场景，直接排除）
    # 纯字符串扫描（不用正则：上一版正则里的  被脚本层写成了退格符，
    # 静默把守卫变成"永远解析不出方法"，虽然 fail-closed 但毫无用处）
    mutators: set[str] = set()
    for chunk in public_part.split(";"):
        open_paren = chunk.find("(")
        if open_paren <= 0 or ")" not in chunk:
            continue
        if "{" in chunk or "class " in chunk:
            continue
        head = chunk[:chunk.find("(")]
        tail = chunk[chunk.rindex(")"):]
        if "const" in tail:  # const 方法不可能改场景
            continue
        if "static " in head:
            # 静态成员函数没有 this，改不了实例场景（report_fps 就是这类：
            # 它只做读数换算）。不排掉的话守卫会把纯函数当成 mutator 拦红 ——
            # 这次真的拦到了，说明 fail-closed 有效，但判定要按语义修正。
            continue
        head = chunk[:open_paren].strip().split()
        if not head:
            continue
        name = head[-1].rsplit("*", 1)[-1].rsplit("&", 1)[-1].strip()
        if name and name[0].isalpha() and name.isidentifier():
            mutators.add(name)
    mutators.discard("HeadlessRenderKernel")
    if os.environ.get("GS3D_GUARD_DEBUG") == "1":
        print(f"[guard] parsed mutators = {len(mutators)}: {sorted(mutators)}")

    if not mutators:
        violations.append("scene epoch guard: no public mutators parsed (parser broke?)")
        return

    impl = impl_path.read_text(encoding="utf-8")
    for name in sorted(mutators):
        sig = f"HeadlessRenderKernel::{name}("
        at = impl.find(sig)
        if at < 0:
            # 内联实现（在头文件里定义）也算覆盖：只要头文件该函数体里有 touch_scene()
            inline_at = header.find(f"{name}(")
            has_touch_inline = (
                inline_at >= 0
                and "touch_scene();" in header[inline_at:inline_at + 400]
            )
            if has_touch_inline:
                continue
            violations.append(
                f"scene epoch guard: definition not found for {name}; "
                "if it cannot change the image, add it to SCENE_EPOCH_EXEMPT with a reason"
            )
            continue
        body_open = impl.find("{", at)
        depth = 0
        body_end = body_open
        while body_end < len(impl):
            if impl[body_end] == "{":
                depth += 1
            elif impl[body_end] == "}":
                depth -= 1
                if depth == 0:
                    break
            body_end += 1
        body = impl[body_open:body_end]
        # 必须匹配带分号的**调用**：只写 touch_scene() 会命中解释性注释
        # （load_sample 的注释里正写着这个词，第一版因此假阳——
        # 与 C++ 侧那条"注释提到 unordered_map 就把守卫判红"是同一个坑）。
        touches = "touch_scene();" in body
        exempt = name in SCENE_EPOCH_EXEMPT
        if not touches and not exempt:
            violations.append(
                f"scene epoch guard: {name}() changes output but never touches "
                "scene_epoch_ → 静止跳帧会把它的新内容永久跳过（画面冻结）"
            )
        elif touches and exempt:
            violations.append(
                f"scene epoch guard: {name}() is exempt in SCENE_EPOCH_EXEMPT "
                "but does call touch_scene(); → 豁免名单已过期，删掉这条"
            )



def check_socket_helper_guard(root: pathlib.Path, violations: list[str]) -> None:
    """冻结住测试辅助 socket 的两条正确写法（docs/problem-audit-2026-10-27.md 第 7 项）。

    为什么需要静态守卫而不是只靠运行时用例：
    - 句柄增量那条用例能抓住“失败路径不关 socket”，抓不到
      `if (!socket)` 这类**误判哨兵值**的写法（socket() 成功时它俩等价）；
    - 而 `if (!socket)` 被改回去后，只有在“socket() 真的创建失败”的机器上
      才会露出来——那恰好是最难复现的环境（本轮已实证：离线环境下
      `!socket` 认不出 INVALID_SOCKET，反而会让泄漏用例“假绿”）。
    """
    path = root / f"{NATIVE_DIR}/tests/ControlPlaneTests.cpp"
    if not path.exists():
        violations.append("socket guard: ControlPlaneTests.cpp is missing")
        return

    source = path.read_text(encoding="utf-8", errors="replace")

    # 必须剥掉注释再扫：代码注释里就写着 `if (!socket)` 原文作为反面例子，
    # 不剥的话守卫会自己误报。
    stripped_lines: list[str] = []
    in_block = False
    for line in source.splitlines():
        text = line
        if in_block:
            end = text.find("*/")
            if end < 0:
                continue
            text = text[end + 2:]
            in_block = False
        while True:
            start = text.find("/*")
            if start < 0:
                break
            end = text.find("*/", start + 2)
            if end < 0:
                text = text[:start]
                in_block = True
                break
            text = text[:start] + text[end + 2:]
        stripped_lines.append(text.split("//")[0])
    code = "\n".join(stripped_lines)

    marker = "TestSocket test_socket_connect("
    if marker not in code:
        violations.append(
            "socket guard: test_socket_connect not found (helper renamed? "
            "守卫失效比没有守卫更糟，所以这里 fail-closed)"
        )
        return
    body = code[code.index(marker):]
    end = body.find("\n}")
    if end <= 0:
        violations.append("socket guard: cannot delimit test_socket_connect body")
        return
    body = body[:end]

    if "if (!socket)" in body:
        violations.append(
            "socket guard: test_socket_connect 用 `if (!socket)` 判失败 —— "
            "Windows 上 INVALID_SOCKET 是 (UINT_PTR)~0，这个写法永假（清单第 7 项）"
        )
    if "kTestInvalidSocket" not in body:
        violations.append(
            "socket guard: test_socket_connect 必须用平台哨兵值判 socket() 失败"
        )

    # 下面两项必须看 **connect 失败分支**而不是整个函数体：
    # 只查“函数里出现过”会被其他分支满足（实测 N3 就是这样漏判的：
    # 删掉失败路径的错误码记录后守卫仍报 OK，因为 socket() 分支里也有同名变量）。
    branch_mark = "if (connect("
    if branch_mark not in body:
        violations.append(
            "socket guard: 找不到 connect 失败分支（守卫解析失效，比没有守卫更糟，"
            "所以 fail-closed）"
        )
    else:
        # 分支范国内必须截止到失败路径自己的 `return kTestInvalidSocket;`：
        # 截到函数尾会把成功路径上的 `g_last_connect_error = 0;` 也算进来，
        # 于是“删掉失败路径的错误码记录”不会被发现（实测 N3 就这么漏过一次）。
        branch_start = body.index(branch_mark)
        ret = body.find("return kTestInvalidSocket;", branch_start)
        failure_branch = body[branch_start:] if ret < 0 else body[branch_start:ret]
        if ret < 0:
            violations.append(
                "socket guard: connect 失败分支里没有 `return kTestInvalidSocket;`"
                "（守卫无法定位分支，fail-closed）"
            )
        if "test_socket_close(socket)" not in failure_branch:
            violations.append(
                "socket guard: connect 失败路径必须关闭 socket（"
                "实测不关就是每次失败泄一个内核句柄）"
            )
        if "g_last_connect_error" not in failure_branch:
            violations.append(
                "socket guard: connect 失败路径必须留下系统错误码，"
                "否则诊断只剩一句‘连不上’，无法区分拒绝/地址不可用/防火墙"
            )


def main() -> int:
    root = pathlib.Path(__file__).resolve().parents[1]
    tracked = tracked_files(root)
    violations: list[str] = []

    baseline = line_budget_baseline(root)
    if baseline is None:
        violations.append(
            "cannot verify line-budget baseline; fetch the PR base and history"
        )
    else:
        baseline_budgets, baseline_description = baseline
        for subject, budget in LINE_BUDGETS.items():
            # 搬家过的条目按旧 key 回查基线，数值棘轮不受路径变化影响。
            baseline_budget = baseline_budgets.get(subject)
            if baseline_budget is None and subject in LINE_BUDGET_LAYOUT_RENAMES:
                baseline_budget = baseline_budgets.get(
                    LINE_BUDGET_LAYOUT_RENAMES[subject]
                )
            if baseline_budget is None:
                violations.append(
                    f"baseline line budget missing: {subject}"
                )
            elif budget > baseline_budget:
                violations.append(
                    "line budget increased: "
                    f"{subject}={budget}, {baseline_description}={baseline_budget}"
                )

    for path in tracked:
        path_string = path.as_posix()
        if (path_string.startswith(FORBIDDEN_TRACKED_PREFIXES) and
                path_string not in SHARED_VSCODE_FILES):
            violations.append(f"tracked local/tool state: {path_string}")

        absolute_path_candidate = (
            path in PORTABILITY_PATHS or
            path.parts[:1] in {
                ("cmake",), ("config",), ("include",), ("src",), ("tests",),
                # native/ 是 include+src 的新家；漏掉这条会让本检查静默失覆盖。
                (NATIVE_DIR,),
            }
        )
        if absolute_path_candidate and (
            path.suffix in {".cmake", ".cpp", ".hpp", ".toml", ""} or
            path.name == "CMakeLists.txt"
        ):
            content = (root / path).read_text(encoding="utf-8")
            if ABSOLUTE_MACHINE_PATH.search(content):
                violations.append(f"machine-specific absolute path: {path_string}")

        if path.parts[:1] == ("src",) and path.suffix in SOURCE_SUFFIXES:
            content = (root / path).read_text(encoding="utf-8")
            for pattern in RAW_LOG_PATTERNS:
                if pattern.search(content):
                    violations.append(
                        f"raw runtime diagnostic bypasses util::log: {path_string}"
                    )
                    break

    for candidate in IGNORE_SCOPE_PROBES:
        if is_ignored(root, candidate):
            violations.append(f"overly broad ignore rule: {candidate}")

    check_android_release_contract(root, violations)
    check_aggregate_line_budgets(root, violations)
    check_command_surface_ratchet(root, violations)
    check_flutter_presentation_boundary(root, tracked, violations)
    check_scene_epoch_guard(root, violations)
    check_socket_helper_guard(root, violations)

    app_config_subject = f"{NATIVE_DIR}/src/app/AppConfig.cpp"
    app_config_path = root / app_config_subject
    app_config_lines = len(app_config_path.read_text(encoding="utf-8").splitlines())
    if app_config_lines > LINE_BUDGETS[app_config_subject]:
        violations.append(
            "source line budget exceeded: "
            f"{app_config_subject}={app_config_lines}, "
            f"budget={LINE_BUDGETS[app_config_subject]}"
        )

    print("GeoScatter3D engineering guardrails")
    if not violations:
        print("result = OK")
        return 0

    print("result = VIOLATION")
    for violation in violations:
        print(f"- {violation}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
