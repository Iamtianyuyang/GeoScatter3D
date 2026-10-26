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
IGNORE_SCOPE_PROBES = (
    "docs/guardrail-screenshot.png",
    "docs/guardrail-report.html",
    "examples/guardrail-session.log",
    "src/data/guardrail-new-source.cpp",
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
    "src/app/ViewerApp.cpp": 912,
    "ViewerApp::run()": 716,
    "src/app/AppConfig.cpp": 763,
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
    "src/ffi/geoscatter3d_ffi.cpp": 12,
}

AGGREGATE_LINE_BUDGETS = {
    "include/app/AppState.hpp": 660,
    "include/app/ViewerAppGpuPick.hpp": 530,
    "src/app/ViewerAppTileStreaming.cpp": 1030,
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


def function_line_count(path: pathlib.Path, signature: str) -> int:
    source = path.read_text(encoding="utf-8")
    start = source.find(signature)
    if start < 0:
        raise ValueError(f"signature not found: {signature}")

    start_line = source.count("\n", 0, start) + 1
    open_brace = source.find("{", start)
    if open_brace < 0:
        raise ValueError(f"opening brace not found for: {signature}")

    depth = 0
    mode = "code"
    index = open_brace
    while index < len(source):
        char = source[index]
        next_char = source[index + 1] if index + 1 < len(source) else ""

        if mode == "line_comment":
            if char == "\n":
                mode = "code"
        elif mode == "block_comment":
            if char == "*" and next_char == "/":
                mode = "code"
                index += 1
        elif mode in {"string", "character"}:
            if char == "\\":
                index += 1
            elif (mode == "string" and char == '"') or (
                mode == "character" and char == "'"
            ):
                mode = "code"
        elif char == "/" and next_char == "/":
            mode = "line_comment"
            index += 1
        elif char == "/" and next_char == "*":
            mode = "block_comment"
            index += 1
        elif char == '"':
            mode = "string"
        elif char == "'":
            mode = "character"
        elif char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                end_line = source.count("\n", 0, index) + 1
                return end_line - start_line + 1
        index += 1

    raise ValueError(f"closing brace not found for: {signature}")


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
                "gs3d::command::ActionRegistry (src/ffi/EngineActions.cpp) "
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
            baseline_budget = baseline_budgets.get(subject)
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
            path.parts[:1] in {("cmake",), ("config",), ("include",), ("src",), ("tests",)}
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

    viewer_path = root / "src/app/ViewerApp.cpp"
    app_config_path = root / "src/app/AppConfig.cpp"
    architecture_path = root / "docs/architecture.md"
    architecture = architecture_path.read_text(encoding="utf-8")
    viewer_match = re.search(
        r"`ViewerApp\.cpp` 当前有 (\d+) 行，其中 "
        r"`ViewerApp::run\(\)` 独占 (\d+) 行",
        architecture,
    )
    if viewer_match is None:
        violations.append("architecture metrics are missing from docs/architecture.md")
    else:
        viewer_lines = len(viewer_path.read_text(encoding="utf-8").splitlines())
        run_lines = function_line_count(viewer_path, "int ViewerApp::run()")
        documented = tuple(map(int, viewer_match.groups()))
        actual = (viewer_lines, run_lines)
        if documented != actual:
            violations.append(
                "stale architecture metrics: "
                f"documented={documented}, actual={actual}"
            )

        line_counts = {
            "src/app/ViewerApp.cpp": viewer_lines,
            "ViewerApp::run()": run_lines,
            "src/app/AppConfig.cpp": len(
                app_config_path.read_text(encoding="utf-8").splitlines()
            ),
        }
        for subject, line_count in line_counts.items():
            budget = LINE_BUDGETS[subject]
            if line_count > budget:
                violations.append(
                    "source line budget exceeded: "
                    f"{subject}={line_count}, budget={budget}"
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
