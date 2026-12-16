# 验证 Windows 零拷贝呈现（Vulkan ↔ D3D11 外部内存）。
#
# 分两步，因为两半的验证条件不同：
#   1) 引擎半段（可自动判定）：创建可导出图像 → 导出 NT 句柄 → 拷贝同一帧
#      → 回读 → 与直接回读**逐字节**比对。写错内存布局/格式/屏障都会变红。
#   2) 宿主半段（需要人眼）：启动工作台，看诊断读数是否显示「零拷贝纹理」，
#      以及画面是否正常（不黑屏、不撕裂、颜色通道没互换）。
#
# 用法：
#   ./scripts/verify_zero_copy_present.ps1              # 只跑引擎半段
#   ./scripts/verify_zero_copy_present.ps1 -Launch      # 再启动工作台供肉眼确认
param(
    [string]$Build = "tmp/build-win",
    [string]$Runner = "ui_flutter/build/windows/x64/runner/Release",
    [switch]$Launch
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $probe = Join-Path $Build "src/Release/gs3d_ffi_probe.exe"
    if (-not (Test-Path $probe)) { throw "缺少 $probe，先构建 gs3d_ffi_probe" }
    if (-not (Test-Path (Join-Path $Runner "gs3d_ffi.dll"))) {
        throw "缺少 $Runner/gs3d_ffi.dll，先运行 scripts/build_workbench.ps1"
    }

    $env:GS3D_SHADER_DIR = (Resolve-Path (Join-Path $Build "generated-assets/shaders")).Path
    $env:PATH = (Resolve-Path $Runner).Path + ";" + $env:PATH
    $env:GS3D_PROBE_SIZE = "1196x591"
    $env:GS3D_PROBE_ZEROCOPY = "1"
    if (Test-Path "tmp/bench-bundle-1m") {
        $env:GS3D_PROBE_BUNDLE = (Resolve-Path "tmp/bench-bundle-1m").Path
    } else {
        Remove-Item Env:\GS3D_PROBE_BUNDLE -ErrorAction SilentlyContinue
    }

    Write-Host "== 引擎半段：导出内存往返 ==" -ForegroundColor Cyan
    $lines = & $probe 2>&1
    $lines | Where-Object {
        $_ -match "present_capabilities|external|shared-texture|zero_copy_frame_ms|frame_ms median|^\[ok\]|^\[FAIL\]|PASSED|FAILED"
    } | ForEach-Object { Write-Host "  $_" }

    $failed = @($lines | Where-Object { $_ -match "^\[FAIL\]" }).Count -gt 0
    $identical = @($lines | Where-Object { $_ -match "shared-texture pixels are byte-identical" }).Count -gt 0
    $enabled = @($lines | Where-Object { $_ -match "external present target created" }).Count -gt 0

    Write-Host ""
    if (-not $enabled) {
        Write-Host "[FAIL] 零拷贝目标没有创建——检查驱动是否支持 VK_KHR_external_memory_win32" -ForegroundColor Red
        exit 1
    }
    if (-not $identical) {
        Write-Host "[FAIL] 共享纹理的像素与直接回读不一致" -ForegroundColor Red
        exit 1
    }
    Write-Host "引擎半段 PASSED：共享纹理像素与直接回读逐字节相同" -ForegroundColor Green

    if (-not $Launch) {
        Write-Host ""
        Write-Host "宿主半段需要人眼确认。加 -Launch 启动工作台，然后看："
        Write-Host "  1) 诊断读数里的「呈现通路」应显示「零拷贝纹理」（不是「RGBA 回读」）"
        Write-Host "  2) 画面正常：不黑屏、不撕裂、颜色通道没有互换"
        Write-Host "  3) 拖动/缩放时画面跟随，无卡顿"
        exit 0
    }

    Write-Host ""
    Write-Host "== 启动工作台（GS3D_PRESENT_ZEROCOPY=1）==" -ForegroundColor Cyan
    $env:GS3D_PRESENT_ZEROCOPY = "1"
    $exe = (Resolve-Path (Join-Path $Runner "GeoScatter3D-Workbench.exe")).Path
    Write-Host "  若画面异常，去掉 GS3D_PRESENT_ZEROCOPY 环境变量即可回到 RGBA 回读。"
    & $exe
} finally {
    Remove-Item Env:\GS3D_PROBE_ZEROCOPY -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PROBE_SIZE -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PROBE_BUNDLE -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PRESENT_ZEROCOPY -ErrorAction SilentlyContinue
    Pop-Location
}
