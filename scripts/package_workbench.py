"""创建 Windows 便携包与 Android 本地预览包，校验资源及签名。"""

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "tmp" / "build-win"
APP = ROOT / "ui_flutter"
WINDOWS = APP / "build" / "windows" / "x64" / "runner" / "Release"
APK = APP / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
OUT = ROOT / "artifacts"
SHADERS = ("point.vert.spv", "point.frag.spv")
PREVIEW_ID = "com.geoscatter3d.ui_flutter.preview"


def check(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def execute(*command, cwd=ROOT, env=None):
    result = subprocess.run(command, cwd=cwd, env=env, capture_output=True,
                            encoding="utf-8", errors="replace", timeout=180)
    check(result.returncode == 0, f"{command[0]} 失败\n{result.stderr[-900:]}\n{result.stdout[-600:]}")
    return result.stdout


def checked_zip(path, required):
    with zipfile.ZipFile(path) as archive:
        check(archive.testzip() is None, f"压缩数据损坏 {path}")
        for name in required:
            check(archive.getinfo(name).file_size > 0, f"缺少或空文件 {name}")
        for name in archive.namelist():
            check(not name.startswith(("/", "\\")) and ".." not in Path(name).parts, name)
            check(not name.lower().endswith((".keystore", ".jks", "key.properties", ".pdb", ".log")),
                  f"压缩包包含非发行文件 {name}")


def check_android_elf(blob, abi):
    """校验实际加载段，返回剥离调试符号后仍不变的 GNU 构建标识。"""
    check(blob[:6] == b"\x7fELF\x02\x01", f"{abi} 需要 64 位小端 ELF")
    machine, = struct.unpack_from("<H", blob, 18)
    check(machine == {"arm64-v8a": 183, "x86_64": 62}[abi], f"{abi} 指令集不符")
    start, = struct.unpack_from("<Q", blob, 32)
    step, count = struct.unpack_from("<HH", blob, 54)
    check(step >= 56 and start + step * count <= len(blob), "ELF 程序头不完整")
    build_id = None
    segments = 0
    for index in range(count):
        kind, _, offset, address, _, length, _, align = struct.unpack_from(
            "<IIQQQQQQ", blob, start + index * step)
        check(offset + length <= len(blob), "ELF 分段被截断")
        if kind == 1:  # PT_LOAD
            segments += 1
            check(align >= 16384 and (offset - address) % 16384 == 0,
                  f"{abi} 加载段未按 16 KB 对齐")
        elif kind == 4:  # PT_NOTE
            end = offset + length
            while offset + 12 <= end:
                name_size, data_size, note_type = struct.unpack_from("<III", blob, offset)
                name = offset + 12
                data = (name + name_size + 3) & ~3
                check(data + data_size <= end, "ELF 注记被截断")
                if note_type == 3 and blob[name:name + name_size] == b"GNU\0":
                    build_id = blob[data:data + data_size]
                offset = (data + data_size + 3) & ~3
    check(segments > 0, "ELF 缺少可加载段")
    return build_id


def package_android(stage):
    android_home = Path(os.environ["ANDROID_HOME"])
    versions = [p for p in (android_home / "build-tools").iterdir()
                if (p / "apksigner.bat").exists() and re.fullmatch(r"\d+(\.\d+)*", p.name)]
    tools = max(versions, key=lambda p: tuple(map(int, p.name.split("."))))
    signing = execute(tools / "apksigner.bat", "verify", "--verbose", "--print-certs", APK)
    check("CN=Android Debug" in signing, "只允许打包本地预览签名")
    execute(tools / "zipalign.exe", "-c", "-P", "16", "4", APK)
    badging = execute(tools / "aapt.exe", "dump", "badging", APK)
    check(f"package: name='{PREVIEW_ID}'" in badging and "-preview'" in badging, "预览包标识不符")
    check("application-debuggable" not in badging, "必须先生成优化版 APK")
    check("sdkVersion:'29'" in badging and "android.hardware.vulkan.version" in badging,
          "Android 最低设备配置不符")
    check("android.permission.MANAGE_EXTERNAL_STORAGE" not in badging and
          "android.permission.INTERNET" not in badging, "请复核无关权限")
    required = [f"lib/{abi}/{name}" for abi in ("arm64-v8a", "x86_64")
                for name in ("libflutter.so", "libapp.so", "libgs3d_ffi.so")]
    required += [f"assets/flutter_assets/assets/shaders/{name}" for name in SHADERS]
    checked_zip(APK, required)
    with zipfile.ZipFile(APK) as apk:
        for entry in required:
            if not entry.endswith(".so"):
                continue
            _, abi, name = entry.split("/")
            installed = check_android_elf(apk.read(entry), abi)
            if name == "libgs3d_ffi.so":
                engine = ROOT / "tmp" / f"android-{abi}" / "src" / "ffi" / name
                check(installed and installed == check_android_elf(engine.read_bytes(), abi),
                      f"{abi} APK 未包含本次构建的引擎")
        for name in SHADERS:
            check(apk.read(f"assets/flutter_assets/assets/shaders/{name}") ==
                  (BUILD / "generated-assets" / "shaders" / name).read_bytes(), "APK 着色器版本不一致")
    result = stage / "GeoScatter3D-Android-preview.apk"
    shutil.copyfile(APK, result)
    return result


def package_windows(stage):
    dist = stage / "GeoScatter3D"
    dist.mkdir()
    # 只从编译目录取运行时文件，避免拷入本地数据、调试日志或签名配置。
    for path in WINDOWS.iterdir():
        if path.name in ("data", "assets") and path.is_dir():
            shutil.copytree(path, dist / path.name)
        elif (path.name in ("GeoScatter3D-Workbench.exe", "gs3d_mcp.exe", "native_assets.json")
              or path.suffix.lower() == ".dll"):
            shutil.copyfile(path, dist / path.name)
    check(sha256(dist / "gs3d_ffi.dll") == sha256(BUILD / "src" / "ffi" / "Release" / "gs3d_ffi.dll"),
          "工作台没有使用本次编译的原生库")
    for name in SHADERS:
        check(sha256(dist / "assets" / "shaders" / name) ==
              sha256(BUILD / "generated-assets" / "shaders" / name), "Windows 着色器版本不一致")
    shutil.copyfile(ROOT / "docs" / "workbench.md", dist / "使用说明.md")
    for font in ("NotoSans", "Roboto"):
        license_name = f"LICENSE-{font}.txt"
        shutil.copyfile(APP / "assets" / "fonts" / license_name, dist / license_name)
    classic = dist / "classic"
    execute("cmake", "--install", BUILD, "--config", "Release", "--prefix", classic)
    # 源码 README 中含构建步骤与未随包分发的文档，便携版改用离线手册。
    guide = (ROOT / "docs" / "classic-portable.md").read_text(encoding="utf-8")
    guide = guide.replace("](workbench.md)", "](../使用说明.md)")
    guide = guide.replace("](../examples/", "](examples/")
    (classic / "README.md").write_text(guide, encoding="utf-8", newline="\n")
    cfg = classic / "config" / "viewer.toml"
    cfg.write_text(re.sub(r'(?m)^bundle_dir\s*=.*$', 'bundle_dir = "data/sample-points.gs3d.bundle"',
                          cfg.read_text(encoding="utf-8"), count=1), encoding="utf-8", newline="\n")
    # 只使用刚安装的示例，不复制工作目录下的数据。
    env = dict(os.environ, GS3D_USER_CONFIG_DIR=str(stage / "test-config"))
    execute(classic / "GeoScatter3DPreprocess.exe", "--config", classic / "config/sample-viewer.toml",
            cwd=classic, env=env)
    bundle = classic / "data" / "sample-points.gs3d.bundle"
    manifest = bundle / "manifest.toml"
    content = re.sub(r"(?m)^source_path\s*=.*$",
                     'source_path = "examples/sample-points.csv"', manifest.read_text(encoding="utf-8"))
    manifest.write_text(content, encoding="utf-8", newline="\n")
    check((bundle / "source.gs3d").stat().st_size == 108 + 25 * 16, "样例点数异常")
    result = stage / "GeoScatter3D-Windows-x64.zip"
    with zipfile.ZipFile(result, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for file in sorted(dist.rglob("*")):
            if not file.is_file():
                continue
            if file.suffix.lower() in (".toml", ".ini", ".json", ".md"):
                text = file.read_text(encoding="utf-8")
                check(not re.search(r"(?i)[A-Z]:[/\\]+Users[/\\]", text), f"含本机路径 {file.name}")
            if file.suffix.lower() == ".md":
                for target in re.findall(r"\]\(([^)#\n]+)", text):
                    if "://" in target:
                        continue
                    resolved = (file.parent / target).resolve()
                    check(resolved.is_relative_to(dist.resolve()) and resolved.is_file(),
                          f"便携包文档的本地链接无效 {file.name} -> {target}")
            archive.write(file, file.relative_to(stage).as_posix())
    required = [
        "GeoScatter3D-Workbench.exe", "gs3d_ffi.dll", "gs3d_mcp.exe", "flutter_windows.dll",
        "msvcp140.dll", "vcruntime140.dll", "data/app.so", "data/icudtl.dat",
        "classic/GeoScatter3D.exe", "classic/GeoScatter3DPreprocess.exe", "classic/glfw3.dll",
        "classic/data/sample-points.gs3d.bundle/source.gs3d", "classic/examples/sample-points.csv",
        "使用说明.md", "classic/README.md",
    ]
    required += [f"{prefix}assets/shaders/{name}" for prefix in ("", "classic/") for name in SHADERS]
    checked_zip(result, [f"GeoScatter3D/{name}" for name in required])
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--windows-only", action="store_true")
    args = parser.parse_args()
    OUT.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "tmp", prefix="distribution-") as directory:
        stage = Path(directory)
        packages = [package_windows(stage)]
        if not args.windows_only:
            packages.append(package_android(stage))
        checksums = stage / "SHA256SUMS.txt"
        checksums.write_text("".join(f"{sha256(p)}  {p.name}\n" for p in packages),
                             encoding="ascii", newline="\n")
        for item in [*packages, checksums]:
            path = item.replace(OUT / item.name)
            print(f"{path.name}  {path.stat().st_size:,} bytes")


if __name__ == "__main__":
    main()
