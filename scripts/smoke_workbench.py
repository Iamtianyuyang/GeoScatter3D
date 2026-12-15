"""通过回环控制面验证 Windows 发行目录以及保留的原桌面端。"""

import argparse
import base64
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from control_plane_demo import ControlPlaneClient


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def verify_round_trip(invoke, bundle, scratch):
    """用 GS3D v2 文件独立核对全部导出点，再重新载入导出的 CSV。"""
    source = bundle / "source.gs3d"
    with source.open("rb") as raw:
        header = struct.unpack_from("<4sIIQQddd8f", raw.read(108))
    magic, version, size, count, offset, x, y, z, *bounds = header
    require((magic, version, size) == (b"GS3D", 2, 108) and count > 0, 'GS3D v2 头无效')
    require(source.stat().st_size == offset + count * 16, '点区长度不匹配')

    start = time.monotonic()
    invoke("dataset.load", {"path": str(bundle.resolve(strict=True))})
    require(invoke("diagnostics.get")["lod"]["source_points"] == count, '引擎载入点数不正确')
    print(f"Loaded {count:,} source points in {time.monotonic() - start:.2f}s", flush=True)
    rectangle = {"min_x": x + bounds[0], "min_y": y + bounds[1],
                 "max_x": x + bounds[3], "max_y": y + bounds[4]}
    stats = invoke("measure.region_stats", rectangle)
    require(stats["count"] == count, '全范围统计点数不正确')
    for suffix in ("csv", "ply"):
        exported = scratch / f"全量回读.{suffix}"
        start = time.monotonic()
        require(invoke("dataset.export", {"format": suffix, "path": str(exported)})["exported"], '导出失败')
        elapsed = time.monotonic() - start
        separator = b"," if suffix == "csv" else b" "
        with exported.open("rb") as rows, source.open("rb") as raw:
            raw.seek(offset)
            if suffix == "csv":
                require(rows.readline().strip() == b"x,y,z,value", 'CSV 表头不匹配')
            else:
                header = [rows.readline().strip() for _ in range(8)]
                require(header[0] == b"ply" and header[-1] == b"end_header", 'PLY 表头不匹配')
                require(f"element vertex {count}".encode() in header, 'PLY 点数不正确')
            for index, row in enumerate(rows):
                xyzv = raw.read(16)
                px, py, pz, _ = struct.unpack("<4f", xyzv)
                ax, ay, az, value = map(float, row.split(separator))
                if (ax, ay, az) != (x + px, y + py, z + pz):
                    raise RuntimeError(f"第 {index + 1} 行 XYZ 回读不一致")
                if struct.pack("<f", value) != xyzv[12:]:
                    raise RuntimeError(f"第 {index + 1} 行属性值回读不一致")
            require(raw.tell() == offset + count * 16, '导出行数不足')
        print(f"{suffix.upper()} exported in {elapsed:.2f}s, all {count:,} XYZ and value rows verified",
              flush=True)
    start = time.monotonic()
    invoke("dataset.load", {"path": str(scratch / "全量回读.csv")})
    restored = invoke("measure.region_stats", rectangle)
    require(restored["count"] == count and restored["mean"] == stats["mean"], '重新打开 CSV 后点数或均值发生变化')
    print(f"Reopened CSV in {time.monotonic() - start:.2f}s, count and mean verified", flush=True)
    invoke("dataset.unload")


def apply_and_redraw(invoke, action, params=None):
    # 控制面确认命令后，等待渲染线程真正提交新画面。
    before = invoke("diagnostics.get")["viewport"]["frames_rendered"]
    invoke(action, params)
    for _ in range(80):
        state = invoke("diagnostics.get")
        if state["viewport"]["frames_rendered"] > before:
            return state
        time.sleep(0.08)
    raise RuntimeError(f"{action} 后未产生新帧")


def read_viewport(client):
    shot = client.call_screenshot(retries=3, gap=1)[0]["result"]
    image = base64.b64decode(shot["data"], validate=True)
    require(image.startswith(b"\x89PNG\r\n\x1a\n"), "未返回 PNG 数据")
    width, height = struct.unpack_from(">II", image, 16)
    require((width, height) == (shot["width"], shot["height"]), "截图头与元数据不符")
    require(width >= 256 and height >= 200, "视口尺寸过小")
    return image, width, height


def verify_camera(invoke, client, reference):
    # 视口是原生纹理。相机变化同时核对回读的姿态与控制面返回的像素。
    original = invoke("diagnostics.get")["camera"]
    rotated = apply_and_redraw(invoke, "camera.input", {"rotDx": 26.0, "rotDy": -10.0})
    require(rotated["camera"] != original, "拖动画布没有更新相机")
    require(read_viewport(client)[0] != reference, "相机变化后画面未更新")
    restored = apply_and_redraw(invoke, "camera.reset")
    require(restored["camera"] == original, "复位后相机姿态与初始值不符")
    require(read_viewport(client)[0] == reference, "复位后的点云与原图不符")
    print("Orbit changed GPU image, reset restored original pose and PNG", flush=True)


def run(executable, classic, bundle, round_trip=None, *, benchmark=None):
    output = ROOT / "tmp" / "smoke"
    output.mkdir(parents=True, exist_ok=True)
    tag = "desktop" if classic else "workbench"
    exe = executable.resolve(strict=True)
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    args = [str(exe), "--no-welcome", "--headless"]
    env = os.environ.copy()
    env.pop("GS3D_SHADER_DIR", None)
    profile = output / f"test-config-{port}"
    env["GS3D_USER_CONFIG_DIR"] = str(profile)
    env["GS3D_RECENT_PROJECTS_PATH"] = str(profile / "recent-projects.txt")
    portable = (exe.parent / "config" / "viewer.toml").is_file() or (exe.parent / "classic/config/viewer.toml").is_file()
    if portable:
        # 验证解压后自带运行库完整，屏蔽开发机在 PATH 中配置的其他依赖。
        windows = Path(os.environ["SystemRoot"])
        env["PATH"] = os.pathsep.join(map(str, [windows / "System32", windows]))
    if classic:
        if bundle is not None:
            args.extend(["--bundle", str(bundle.resolve(strict=True))])
        args.append(f"--control-plane={port}")
    else:
        env["GS3D_CONTROL_PORT"] = str(port)
        env["GS3D_CONTROL_ENDPOINT"] = str(output / f"control-{port}.json")
    startup = subprocess.STARTUPINFO()
    startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startup.wShowWindow = subprocess.SW_HIDE
    log_path = output / f"{tag}.log"
    with log_path.open("wb") as log:
        proc = subprocess.Popen(args, cwd=ROOT if classic and not portable else exe.parent,
                                env=env, stdout=log, stderr=subprocess.STDOUT,
                                startupinfo=startup)
        client = None
        try:
            start = time.monotonic()
            while proc.poll() is None and time.monotonic() - start < 60:
                try:
                    client = ControlPlaneClient("127.0.0.1", port, timeout=15)
                    break
                except OSError:
                    time.sleep(0.2)
            if client is None:
                raise RuntimeError(f"无法连接控制面，日志见 {log_path}")
            client.call("ping")

            def invoke(name, params=None):
                data = {"action": name, "params": params or {}}
                response = client.call("actions.invoke", data)[0]["result"]
                if not response["ok"]:
                    raise RuntimeError(f"{name} 失败 {response}")
                return response["state"]

            if not classic:
                for _ in range(100):
                    if invoke("diagnostics.get")["has_dataset"]:
                        break
                    time.sleep(0.1)
                else:
                    raise RuntimeError("初始数据集未就绪")
                for _ in range(80):
                    initial = invoke("diagnostics.get")["viewport"]["frames_rendered"]
                    if initial:
                        time.sleep(0.25)
                        if invoke("diagnostics.get")["viewport"]["frames_rendered"] == initial:
                            break
                    time.sleep(0.08)
                else:
                    raise RuntimeError("静止视口未进入待机状态")
                render = invoke("diagnostics.get")["render"]
                require(render["colormap_index"] == 9, "默认地形色表没有生效")
                rgba = tuple(round(c * 255) for c in render["background"])
                require(rgba == (241, 243, 247, 255), f"画布与雾白预设不符 {rgba}")
                other = apply_and_redraw(invoke, "render.set_colormap_index", {"index": 2})
                require(other["render"]["colormap_index"] == 2, "切换色表未生效")
                reset = apply_and_redraw(invoke, "render.set_colormap_index", {"index": 9})
                require(reset["render"]["colormap_index"] == 9, "切回地形色表与实际读数不符")
                print("Idle draw suppression and redraw on color change verified", flush=True)
            image, width, height = read_viewport(client)
            (output / f"{tag}.png").write_bytes(image)
            print(f"{tag} PID {proc.pid} verified GPU readback {width} x {height}", flush=True)
            if not classic:
                verify_camera(invoke, client, image)
                pick = invoke("pick.point", {"x": width / 2, "y": height / 2})
                require(pick["hit"] and len(pick["point"]) == 4, "示例中心点未能拾取")
                print("Light canvas, terrain ramp and center pick verified", flush=True)
                with tempfile.TemporaryDirectory(dir=output, prefix="点云 ") as test:
                    path = Path(test) / "河谷.csv"
                    path.write_text("x,y,z,value\n0,0,0,1\n2,2,2,3\n1,1,1,2\n", encoding="utf-8")
                    invoke("dataset.load", {"path": str(path)})
                    invoke("render.set_colormap_index", {"index": 3})
                    stats = invoke("measure.region_stats", {
                        "min_x": 0, "max_x": 2, "min_y": 0, "max_y": 2,
                    })
                    require(stats["count"] == 3 and stats["mean"] == 2, '三点区域统计不正确')
                    target = Path(test) / "测量结果.ply"
                    invoke("dataset.export", {"format": "ply", "path": str(target)})
                    require("element vertex 3" in target.read_text(encoding="utf-8"), '三点导出不完整')
                    invoke("dataset.unload")
                    if portable:
                        sample = exe.parent / "classic" / "examples" / "sample-points.csv"
                        invoke("dataset.load", {"path": str(sample)})
                        for low, high, expected, mean in [(0, 100, 25, 14.92), (25, 75, 9, 170 / 9)]:
                            box = {"min_x": low, "max_x": high, "min_y": low, "max_y": high}
                            result = invoke("measure.region_stats", box)
                            require(result["count"] == expected and abs(result["mean"] - mean) < 0.00001,
                                    "示例点云的区域统计不正确")
                        print("Bundled CSV verified against expected full and partial regions", flush=True)
                        invoke("dataset.unload")
                    if round_trip is not None or benchmark is not None:
                        client.sock.settimeout(120)
                    if round_trip is not None:
                        verify_round_trip(invoke, round_trip, Path(test))
                    if benchmark is not None:
                        benchmark(invoke, Path(test))
        finally:
            if proc.poll() is None:
                try:
                    if client is None:
                        client = ControlPlaneClient("127.0.0.1", port, timeout=10)
                    client.call("quit")
                except (OSError, ConnectionError):
                    if proc.poll() is None:
                        ControlPlaneClient("127.0.0.1", port, timeout=10).call("quit")
            if client is not None:
                client.sock.close()
            code = proc.wait(timeout=30)
            if code != 0:
                raise RuntimeError(f"程序退出码 {code}，日志见 {log_path}")
            require(not (profile / "recent-projects.txt").exists(), "无头运行不应写入历史记录")
            print(f"{tag} exited with code 0", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--classic", action="store_true")
    parser.add_argument("--archive", type=Path, help="解压并依次验证工作台和原生桌面版")
    parser.add_argument("--exe", type=Path)
    parser.add_argument("--round-trip", type=Path, help="逐点复核指定测试包的完整导出")
    parser.add_argument("--bundle", type=Path, default=ROOT / "data/sample-points.gs3d.bundle")
    options = parser.parse_args()
    default = ROOT / (
        "tmp/build-win/src/Release/GeoScatter3D.exe" if options.classic else
        "ui_flutter/build/windows/x64/runner/Release/GeoScatter3D-Workbench.exe"
    )
    if options.archive:
        with tempfile.TemporaryDirectory(dir=ROOT / "tmp", prefix="便携 回归-") as test:
            release = Path(test) / "GeoScatter3D"
            with zipfile.ZipFile(options.archive) as archive:
                archive.extractall(test)
            run(release / "GeoScatter3D-Workbench.exe", False, None, options.round_trip)
            classic = release / "classic"
            run(classic / "GeoScatter3D.exe", True, None)
    else:
        run(options.exe or default, options.classic, options.bundle, options.round_trip)
