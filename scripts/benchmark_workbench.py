"""在同一引擎实例内测量工作台的原生 FFI 或控制面动作。每轮单独记录延迟，不含进程启动。"""

import argparse
import ctypes as ct
import hashlib
import json
import math
import os
from pathlib import Path
import random
import statistics
import struct
import tempfile
import time

from smoke_workbench import ControlPlaneClient, ROOT, read_viewport, require, run


def file_digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def summary(samples):
    ordered = sorted(samples)
    return {
        "n": len(samples),
        "median_ms": round(statistics.median(ordered), 4),
        "p95_ms": round(ordered[math.ceil(0.95 * len(ordered)) - 1], 4),
        "samples_ms": [round(x, 4) for x in samples],
    }


def shuffled_bundle(source, scratch, offset):
    # 固定种子仅改变源点顺序，新目录不带预建 LOD 和瓦片。
    folder = scratch / "shuffled"
    folder.mkdir()
    with source.open("rb") as stream:
        header = stream.read(offset)
        points = list(iter(lambda: stream.read(16), b""))
    random.Random(6021).shuffle(points)
    with (folder / "source.gs3d").open("xb") as stream:
        stream.write(header)
        stream.writelines(points)
    return folder


def render_probe(invoke, client, request, sustained=False):
    # 通过控制面的 screenshot 验证相机旋转与还原。PNG 编码不计入帧耗时。
    def capture():
        return hashlib.sha256(read_viewport(client)[0]).hexdigest()

    initial = capture()
    state = invoke("diagnostics.get")
    timings = {"frame_roundtrip": [], "gpu_wait": []}
    warmup, frames = (64, 240) if sustained else (2, 14)
    draws = set()
    if sustained:
        timings.update({"native_render": [], "copy_out": []})
    for frame in range(warmup + frames):
        direction = 1 if frame // 16 % 2 == 0 else -1
        invoke("camera.input", {"rotDx": 1.5 * direction, "rotDy": -0.5 * direction})
        previous = state["viewport"]["frames_rendered"]
        start = time.perf_counter_ns()
        require(request() == 0, "提交帧请求失败")
        # 状态查询在同一渲染队列排队，完成时上一帧必须已发布。
        state = invoke("diagnostics.get")
        elapsed = (time.perf_counter_ns() - start) / 1e6
        viewport = state["viewport"]
        require(viewport["frames_rendered"] > previous, "相机移动后未出帧")
        if frame >= warmup:
            timings["frame_roundtrip"].append(elapsed)
            timings["gpu_wait"].append(viewport["gpu_wait_ms"])
            if sustained:
                timings["native_render"].append(viewport["frame_time_ms"])
                timings["copy_out"].append(viewport["copy_out_ms"])
                lod = state["lod"]
                draws.add((lod["level_index"], lod["level_count"], lod["drawn_points"]))
    rotated = capture()
    require(initial != rotated, "旋转后控制面截图未变化")
    invoke("camera.reset")
    require(capture() == initial, "相机复位后画面未还原")
    checks = {"reset_sha256": initial, "rotated_sha256": rotated}
    if sustained:
        checks["draws"] = [list(draw) for draw in sorted(draws)]
    return checks, timings


def benchmark_orbit(invoke, scratch, bundle, iterations, render):
    # 与短旋转使用相同的 CSV 场景，载入一次，反复旋转并核对实际绘制层级。
    source = bundle / "source.gs3d"
    csv = scratch / "orbit.csv"
    invoke("dataset.load", {"path": str(bundle)})
    exported = invoke("dataset.export", {"format": "csv", "path": str(csv)})
    require(exported["exported"] and csv.is_file(), "未导出旋转测试点云")
    invoke("dataset.unload")
    invoke("dataset.load", {"path": str(csv)})
    state = invoke("diagnostics.get")
    viewport = state["viewport"]
    fixture = {"source_sha256": file_digest(source), "csv_sha256": file_digest(csv),
               "points": state["lod"]["source_points"], "viewport": [viewport["width"], viewport["height"]],
               "warmup_frames": 64, "timed_frames": 240}
    timings = {}
    reference = None
    for _ in range(iterations):
        checks, samples = render(sustained=True)
        if reference is None:
            reference = checks
        require(reference == checks, "连续旋转的画面或绘制层级不一致")
        for key, values in samples.items():
            timings.setdefault(key, []).extend(values)
    invoke("dataset.unload")
    return {"fixture": fixture, "checks": reference,
            "timings": {key: summary(values) for key, values in timings.items()}}


def benchmark(invoke, scratch, bundle, iterations, shuffle, render=None):
    source = bundle / "source.gs3d"
    with source.open("rb") as stream:
        header = stream.read(108)
    require(len(header) == 108, "GS3D v2 文件头不完整")
    magic, version, size, count, offset, x, y, _, *bounds = struct.unpack_from("<4sIIQQddd8f", header)
    require((magic, version, size) == (b"GS3D", 2, 108) and count > 0, "需要非空的 GS3D v2 数据包")
    require(offset >= size and source.stat().st_size == offset + 16 * count, "源数据偏移或长度错误")
    if shuffle:
        bundle = shuffled_bundle(source, scratch, offset)
        source = bundle / "source.gs3d"
    full = {"min_x": x + bounds[0], "min_y": y + bounds[1],
            "max_x": x + bounds[3], "max_y": y + bounds[4]}
    center = {k: v * 0.1 + (full["min_" + k[-1]] + full["max_" + k[-1]]) * 0.45
              for k, v in full.items()}
    csv = scratch / "bench.csv"
    ply = scratch / "bench.ply"
    measurements = {}
    reference = {}
    sidecars = ("lod.gs3dlod", "tiles.gs3dtiles", "tiles.gs3dtiles.index")
    fixture = {"points": count, "source_sha256": file_digest(source), "shuffled": shuffle,
               "sidecars": {name: file_digest(bundle / name) for name in sidecars
                            if (bundle / name).is_file()}}
    # 同时覆盖中心、两侧和空白处，每轮在同一组屏幕坐标上验证结果。
    probes = [(i / 10, j / 10) for i in (1, 3, 4, 5, 6, 7, 9) for j in (2, 4, 5, 6, 8)]

    def measure(label, action, params=None):
        start = time.perf_counter_ns()
        result = invoke(action, params)
        elapsed = (time.perf_counter_ns() - start) / 1e6
        if index != 0:
            measurements.setdefault(label, []).append(elapsed)
        return result

    for index in range(iterations + 1):
        measure("bundle_load", "dataset.load", {"path": str(bundle)})
        snapshot = invoke("diagnostics.get")
        require(snapshot["lod"]["source_points"] == count, "源点数与基准不匹配")
        viewport = snapshot["viewport"]
        width, height = viewport["width"], viewport["height"]
        if not index:
            fixture.update({"viewport": [width, height], "drawn": snapshot["lod"]["drawn_points"]})
        require(fixture["viewport"] == [width, height], "测量期间视口发生变化")
        # 不把刚装载后的首帧等待算入稳定状态的选择和统计。
        time.sleep(0.1)
        selections = []
        for u, v in probes:
            hit = measure("pick", "pick.point", {"x": u * width, "y": v * height, "tolerance": 12})
            selections.append(hit["point"])
            if index and hit["point"] is not None:
                measurements.setdefault("pick_hit", []).append(measurements["pick"][-1])
        stats = measure("whole_stats", "measure.region_stats", full)
        part = measure("center_stats", "measure.region_stats", center)
        require(stats["count"] == count, "全范围统计点数错误")
        for path in [csv, ply]:
            fmt = path.suffix[1:]
            result = measure(fmt + "_export", "dataset.export", {"format": fmt, "path": str(path)})
            require(result["exported"] and path.is_file(), "未导出基准文件")
        fixture["csv_bytes"] = csv.stat().st_size
        fixture["ply_bytes"] = ply.stat().st_size
        values = {"pick": selections, "full": stats, "center": part,
                  "csv_sha256": file_digest(csv), "ply_sha256": file_digest(ply)}
        invoke("dataset.unload")
        measure("csv_load", "dataset.load", {"path": str(csv)})
        reopened = invoke("measure.region_stats", full)
        require(reopened["count"] == count and reopened["mean"] == stats["mean"],
                "CSV 回读点数或属性均值有变化")
        if render:
            lod = invoke("diagnostics.get")["lod"]
            fixture.update({"csv_level": lod["level_index"], "csv_levels": lod["level_count"]})
            frames, samples = render()
            values.update(frames)
            if index:
                for key, values_ms in samples.items():
                    measurements.setdefault(key, []).extend(values_ms)
        if not reference:
            reference = values
        for key, value in values.items():
            require(reference[key] == value, f"第 {index} 轮的 {key} 与预热轮不一致")
        invoke("dataset.unload")
        # 仅清理本次测试专用临时目录中的两份派生文件。
        csv.unlink()
        ply.unlink()
        print("Warm up" if index == 0 else f"Round {index}/{iterations}", flush=True)

    return {"fixture": fixture, "checks": reference,
            "timings": {name: summary(samples) for name, samples in measurements.items()}}


def run_engine(library, probe):
    # 直接走与 Flutter 相同的同步动作入口，不让控制面轮询间隔掩盖亚毫秒查询。
    # 和便携包一致，Windows 优先使用工作台随附及系统运行库。
    # 排除某些 Python 发行版应用目录中的旧版 MSVC 运行库。
    mode = 0x00000100 | 0x00000800 if os.name == "nt" else None
    dll = ct.CDLL(str(library.resolve(strict=True)), winmode=mode)
    pointer, string = ct.c_void_p, ct.c_char_p

    def bind(symbol, result, *params):
        function = getattr(dll, "gs3d_engine_" + symbol)
        function.restype = result
        function.argtypes = params
        return function

    create = bind("create_simple", pointer, ct.c_uint32, ct.c_uint32)
    execute = bind("action_execute", string, pointer, string, string)
    start = bind("control_start", string, pointer, ct.c_uint16, string)
    request = bind("request_frame", ct.c_int32, pointer)
    destroy = bind("destroy", None, pointer)
    (ROOT / "tmp").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "tmp", prefix="bench-") as work:
        scratch = Path(work)
        engine = create(1196, 591)
        require(engine, "原生引擎初始化失败，请检查 Vulkan 和着色器目录")

        def invoke(name, params=None):
            encoded = json.dumps(params or {}, ensure_ascii=False).encode()
            raw = execute(engine, name.encode(), encoded)
            require(raw, f"{name} 未返回动作结果")
            result = json.loads(raw)
            require(result["ok"], f"{name} 失败 {result.get('error')}")
            return result["state"]

        client = None
        try:
            endpoint = json.loads(start(engine, 0, str(scratch / "control.json").encode()))
            require(endpoint["enabled"], "无法启用测试控制面")
            client = ControlPlaneClient("127.0.0.1", endpoint["endpoint"]["port"])
            def render(sustained=False):
                return render_probe(invoke, client, lambda: request(engine), sustained)

            probe(invoke, scratch, render)
        finally:
            try:
                if client is not None:
                    client.call("quit")
            finally:
                if client is not None:
                    client.sock.close()
                destroy(engine)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--engine", type=Path, help="直接测量指定 gs3d_ffi.dll，无需创建窗口")
    target.add_argument("--exe", type=Path,
                        default=ROOT / "ui_flutter/build/windows/x64/runner/Release/GeoScatter3D-Workbench.exe")
    parser.add_argument("--bundle", type=Path, default=ROOT / "tmp/bench-bundle-1m")
    parser.add_argument("--shuffle", action="store_true", help="按固定种子打乱源点，临时重建显示层级")
    frames = parser.add_mutually_exclusive_group()
    frames.add_argument("--render", action="store_true", help="直接 FFI 测量旋转帧并通过控制面核对画面")
    frames.add_argument("--orbit-only", action="store_true", help="仅测试连续旋转，每轮预热 64 帧再测 240 帧")
    parser.add_argument("--iterations", type=int, default=5)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--compare", type=Path, help="核对另一版本的点、统计和文件摘要并比较中位数")
    args = parser.parse_args()
    require(not (args.render or args.orbit_only) or args.engine, "渲染计时需要 --engine")
    require(not (args.orbit_only and args.shuffle), "连续旋转使用原始点序，请移除 --shuffle")
    require(args.iterations >= 1, "至少需要一轮有效测量")
    require(not args.out.exists(), "输出路径已存在，请指定新文件名")
    baseline = json.loads(args.compare.read_text(encoding="utf-8")) if args.compare else None
    result = {}

    def probe(invoke, scratch, render=None):
        bundle = args.bundle.resolve(strict=True)
        if args.orbit_only:
            result.update(benchmark_orbit(invoke, scratch, bundle, args.iterations, render))
        else:
            result.update(benchmark(invoke, scratch, bundle, args.iterations,
                                    args.shuffle, render if args.render else None))

    if args.engine:
        run_engine(args.engine, probe)
    else:
        run(args.exe, False, None, benchmark=probe)
    result["transport"] = "ffi" if args.engine else "loopback"
    result["engine_sha256"] = file_digest(args.engine or args.exe.parent / "gs3d_ffi.dll")
    if baseline:
        require(baseline["transport"] == result["transport"], "不同调用通道的耗时不能直接对比")
        require(baseline["fixture"] == result["fixture"], "基准数据、点数、绘制层级或视口尺寸不同")
        for key, value in result["checks"].items():
            require(baseline["checks"].get(key) == value, f"{key} 与基准不一致")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("x", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, indent=2)
        f.write("\n")
    for name, values in result["timings"].items():
        median = values["median_ms"]
        delta = ""
        if baseline:
            before = baseline["timings"][name]["median_ms"]
            if before > 0:
                delta = f"  {(median / before - 1) * 100:+.1f}%"
        print(f"{name:<20} {median:10.3f} ms{delta}")


if __name__ == "__main__":
    main()
