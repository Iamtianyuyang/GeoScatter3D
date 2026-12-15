"""仅由 test_workbench_android.ps1 在专用只读模拟器中调用。"""

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import xml.etree.ElementTree as ET


def verify(serial, directory):
    if not re.fullmatch(r"emulator-\d+", serial):
        raise ValueError("仅支持 Android 模拟器")
    adb = Path(os.environ["ANDROID_HOME"]) / "platform-tools" / "adb.exe"

    def device(*args):
        result = subprocess.run([adb, "-s", serial, *args], timeout=35, capture_output=True)
        if result.returncode and "uiautomator" not in str(args[-1]):
            detail = (result.stderr or result.stdout).decode("utf-8", "replace").strip()
            raise RuntimeError(f"adb {args[0]} 执行失败 {detail[:400]}")
        return result.stdout.decode("utf-8", "replace")

    log = directory / "documents.log"
    flutter = ["flutter.bat", "test", "integration_test/documents_test.dart", "-d", serial,
               "--no-pub", "--reporter", "expanded", "--dart-define=GS3D_START_ARGS=--no-welcome"]

    # 只读模拟器冷启后仍会更新系统资源。等待桌面和文件服务稳定，
    # 避免系统在初始化通道请求期间重建 FlutterActivity。
    deadline = time.monotonic() + 185
    while time.monotonic() < deadline:
        uptime = float(device("shell", "cat", "/proc/uptime").split()[0])
        if uptime > 165:
            probe = device("shell", "uiautomator dump /data/local/tmp/gs3d-ready.xml 2>&1")
            if "dumped to" in probe:
                print("UIAutomator ready", flush=True)
                break
        time.sleep(3)
    else:
        raise RuntimeError("只读模拟器的系统控件服务未能就绪")

    def view():
        hierarchy = "/data/local/tmp/gs3d-test-layout.xml"
        result = device("shell", f"uiautomator dump {hierarchy} 2>&1 && cat {hierarchy}")
        end = result.rfind("</hierarchy>")
        if end == -1:
            print(f"UIAutomator {result[:180]}", flush=True)
            return []
        root = ET.fromstring(result[result.index("<hierarchy"):end + len("</hierarchy>")])
        nodes = [node.attrib for node in root.iter("node")]
        if not any("documentsui" in node.get("package", "") for node in nodes):
            return []
        return nodes

    def tap(node):
        x1, y1, x2, y2 = map(int, re.findall(r"\d+", node["bounds"]))
        device("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))

    def choose(phase):
        targets = {
            "OPEN": "gs3d-river_export.csv",
            "VERIFY": "gs3d-river_export_export.csv",
            "REPORT_OPEN": "gs3d-river_export_analysis_export.csv",
        }
        pick = phase in targets
        name = targets.get(phase)
        drawer = False
        for _ in range(9):
            nodes = view()
            if not nodes:
                time.sleep(0.35)
                continue
            labels = [(n.get("text", ""), n.get("content-desc", "")) for n in nodes]
            print(phase, str([x or y for x, y in labels if x or y])[:450], flush=True)
            if phase == "CANCEL":
                device("shell", "input", "keyevent", "4")
                return
            for n in nodes:
                label = n.get("text", "").lower()
                if pick and label == name:
                    tap(n)
                    return
                if not pick and label in ("save", "保存") and n["enabled"] == "true":
                    tap(n)
                    return
            if pick:
                download = next((n for n in nodes if n.get("text") in ("Downloads", "下载", "下载内容")), None)
                menu = next((n for n in nodes if n.get("content-desc") in
                             ("Show roots", "显示根目录", "Show navigation drawer", "显示导航抽屉")), None)
                if download is not None:
                    tap(download)
                elif menu is not None and not drawer:
                    tap(menu)
                    drawer = True
            time.sleep(0.45)
        raise RuntimeError(f"系统文档界面未找到所需操作 {phase}")

    with log.open("wb") as stream:
        flutter[0] = shutil.which(flutter[0]) or flutter[0]
        process = subprocess.Popen(flutter, stdout=stream, stderr=subprocess.STDOUT,
                                   creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            for phase in ("SEED", "OPEN", "SAVE", "CANCEL", "VERIFY", "REPORT_SAVE", "REPORT_OPEN"):
                until = time.monotonic() + 240
                while f"GS3D_SAF_{phase}" not in log.read_text(encoding="utf-8", errors="replace"):
                    if process.poll() is not None or time.monotonic() > until:
                        raise RuntimeError(f"{phase} 未进入，请检查 {log}")
                    time.sleep(0.5)
                choose(phase)
        finally:
            try:
                code = process.wait(timeout=150)
            except subprocess.TimeoutExpired:
                # 测试框架自身失联时，先结束本脚本创建的只读模拟器，再回收主机测试程序。
                device("emu", "kill")
                process.wait(timeout=45)
                raise
    if code or "GS3D_SAF_OK" not in log.read_text(encoding="utf-8", errors="replace"):
        raise RuntimeError(f"文档测试失败，请检查 {log}")
    print("GS3D_SAF_OK 系统选择、保存、取消、点云与分析 CSV 回读均通过")


if __name__ == "__main__":
    verify(sys.argv[1], Path(sys.argv[2]))
