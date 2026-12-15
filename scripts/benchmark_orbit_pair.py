"""在同一个进程里交替旋转两版引擎，每对交换先后顺序。复用同一份 CSV 和相机轨迹。"""

import argparse
import json
from pathlib import Path

from benchmark_workbench import ROOT, file_digest, require, run_engine, summary


def paired_orbit(libraries, bundle, pairs, reverse):
    digests = {key: file_digest(path) for key, path in libraries.items()}
    require(digests["A"] != digests["B"], "需要两个不同版本的引擎")
    first, second = "BA" if reverse else "AB"
    result = {"engine_sha256": digests, "load_order": first + second, "blocks": []}

    def outer(invoke, scratch, render):
        path = scratch / "orbit.csv"
        invoke("dataset.load", {"path": str(bundle)})
        exported = invoke("dataset.export", {"format": "csv", "path": str(path)})
        require(exported["exported"] and path.is_file(), "无法生成旋转测试点云")
        invoke("dataset.unload")
        result["csv_sha256"] = file_digest(path)

        def inner(other, _directory, render_other):
            actions = {first: invoke, second: other}
            draw = {first: render, second: render_other}
            for call in actions.values():
                call("dataset.load", {"path": str(path)})
                state = call("diagnostics.get")
                viewport = state["viewport"]
                fixture = {"points": state["lod"]["source_points"],
                           "viewport": [viewport["width"], viewport["height"]]}
                require(result.setdefault("fixture", fixture) == fixture, "场景或视口尺寸不同")

            # 先单独改变一个相机，确认不是向同一场景发送两组动作。
            invoke("camera.input", {"rotDx": 5})
            require(invoke("diagnostics.get")["camera"] != other("diagnostics.get")["camera"],
                    "两个引擎的相机未隔离")
            invoke("camera.reset")
            require(invoke("diagnostics.get")["camera"] == other("diagnostics.get")["camera"],
                    "起始相机不一致")
            for render_once in draw.values():
                checks, _ = render_once(sustained=True)
                require(result.setdefault("checks", checks) == checks, "预热画面或显示层级不一致")

            for pair in range(pairs):
                for label in ((first, second) if pair % 2 == 0 else (second, first)):
                    checks, samples = draw[label](sustained=True)
                    require(checks == result["checks"], "旋转画面或显示层级不一致")
                    result["blocks"].append({"engine": label, "pair": pair + 1, "timings": samples})
            for call in actions.values():
                call("dataset.unload")

        run_engine(libraries[second], inner)

    run_engine(libraries[first], outer)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True, help="A 版引擎路径")
    parser.add_argument("--candidate", type=Path, required=True, help="B 版引擎路径")
    parser.add_argument("--bundle", type=Path, default=ROOT / "tmp/bench-bundle-1m")
    parser.add_argument("--pairs", type=int, default=20)
    parser.add_argument("--reverse", action="store_true", help="先加载 B 版并由 B 版开始旋转")
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    require(args.pairs > 0, "至少需要一对测量")
    require(not args.out.exists(), "请指定新的输出文件")
    result = paired_orbit({"A": args.base, "B": args.candidate},
                          args.bundle.resolve(strict=True), args.pairs, args.reverse)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("x", encoding="utf-8") as report:
        json.dump(result, report, ensure_ascii=False)
        report.write("\n")
    for name in result["blocks"][0]["timings"]:
        for label in ("A", "B"):
            times = [t for b in result["blocks"] if b["engine"] == label for t in b["timings"][name]]
            values = summary(times)
            print(label, name, values["n"], values["median_ms"], values["p95_ms"])


if __name__ == "__main__":
    main()
