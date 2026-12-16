# 验证 Windows 零拷贝呈现（Vulkan ↔ D3D11 外部内存）。
#
# 分两步，因为两半的验证条件不同：
#   1) 引擎半段（可自动判定）：创建可导出图像 → 导出 NT 句柄 → 拷贝同一帧
#      → 回读 → 与直接回读**逐字节**比对。写错内存布局/格式/屏障都会变红。
#      -Validation 再加跑校验层（120 帧），任何未登记的 VUID 都算失败。
#   2) 宿主半段（需要人眼）：启动工作台，看诊断读数是否显示「零拷贝纹理」，
#      以及画面是否正常（不黑屏、不撕裂、颜色通道没互换）。
#
# 用法：
#   ./scripts/verify_zero_copy_present.ps1              # 只跑引擎半段
#   ./scripts/verify_zero_copy_present.ps1 -Validation  # 再跑校验层（GS3D_VULKAN_VALIDATION=1）
#   ./scripts/verify_zero_copy_present.ps1 -Launch      # 再启动工作台供肉眼确认
#
# 判据以**进程退出码**为准（D23）：任何 [FAIL]、探针非零退出、未登记的 VUID
# 都必须让脚本变红；grep 到一行不算数。
param(
    [string]$Build = "tmp/build-win",
    [string]$Runner = "ui_flutter/build/windows/x64/runner/Release",
    [switch]$Launch,
    [switch]$Validation
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$originalPath = $env:PATH
$originalShaderDir = $env:GS3D_SHADER_DIR
Push-Location $root
try {
    $probe = Join-Path $Build "src/Release/gs3d_ffi_probe.exe"
    if (-not (Test-Path $probe)) { throw "缺少 $probe，先构建 gs3d_ffi_probe" }
    if (-not (Test-Path (Join-Path $Runner "gs3d_ffi.dll"))) {
        throw "缺少 $Runner/gs3d_ffi.dll，先运行 scripts/build_workbench.ps1"
    }

    $env:GS3D_SHADER_DIR = (Resolve-Path (Join-Path $Build "generated-assets/shaders")).Path
    # 工作台目录提供 GeoScatter3D-Workbench 等依赖。
    $env:PATH = (Resolve-Path $Runner).Path + ";" + $env:PATH
    # 探针必须跑**刚构建**的 DLL：Runner 目录里是 build_workbench 的 staged
    # 副本，可能落后于本轮改动，跑它等于验证旧代码（2026-12-16 就因此在已修
    # 复的 D2 上复现了 0xC0000409 崩溃）。追加到最前以盖住同名 DLL。
    $fresh = Join-Path $Build "src/ffi/Release"
    if (-not (Test-Path (Join-Path $fresh "gs3d_ffi.dll"))) {
        throw "缺少 $fresh/gs3d_ffi.dll，先构建 gs3d_ffi"
    }
    $env:PATH = (Resolve-Path $fresh).Path + ";" + $env:PATH
    if ($Validation) {
        $env:GS3D_PROBE_VALIDATION = "1"
    } else {
        Remove-Item Env:\GS3D_PROBE_VALIDATION -ErrorAction SilentlyContinue
    }
    $env:GS3D_PROBE_SIZE = "1196x591"
    $env:GS3D_PROBE_ZEROCOPY = "1"
    if (Test-Path "tmp/bench-bundle-1m") {
        $env:GS3D_PROBE_BUNDLE = (Resolve-Path "tmp/bench-bundle-1m").Path
    } else {
        Remove-Item Env:\GS3D_PROBE_BUNDLE -ErrorAction SilentlyContinue
    }

    Write-Host "== 引擎半段：导出内存往返 ==" -ForegroundColor Cyan
    $lines = & $probe 2>&1
    $probeExit = $LASTEXITCODE
    $lines | Where-Object {
        $_ -match "present_capabilities|external|shared-texture|zero_copy_frame_ms|frame_ms median|validation|VALIDATION_FRAMES|^\[ok\]|^\[FAIL\]|PASSED|FAILED"
    } | ForEach-Object { Write-Host "  $_" }

    $failed = @($lines | Where-Object { $_ -match "^\[FAIL\]" }).Count -gt 0
    $identical = @($lines | Where-Object { $_ -match "shared-texture pixels are byte-identical" }).Count -gt 0
    $enabled = @($lines | Where-Object { $_ -match "external present target created" }).Count -gt 0

    Write-Host ""
    if ($probeExit -ne 0 -or $failed) {
        Write-Host "[FAIL] 探针退出码 $probeExit（[FAIL] $failed）" -ForegroundColor Red
        exit 1
    }
    if (-not $enabled) {
        Write-Host "[FAIL] 零拷贝目标没有创建——检查驱动是否支持 VK_KHR_external_memory_win32" -ForegroundColor Red
        exit 1
    }
    if (-not $identical) {
        Write-Host "[FAIL] 共享纹理的像素与直接回读不一致" -ForegroundColor Red
        exit 1
    }

    if ($Validation) {
        # 已知例外（D36）：NVIDIA 驱动对 D3D11 NT 句柄报告
        # EXPORTABLE_BIT 缺失（[EXTERNAL] exportable=0），但导出本身可用
        # （句柄非空、逐字节回读一致）。是否真的能被 D3D11 打开，由 P2 的
        # consumer probe 定论；在那之前把它登记为**唯一**允许的 VUID，
        # 其余任何 VUID 一律判红。
        $allowedVuid = 'VUID-VkExportMemoryAllocateInfo-handleTypes-09860'
        $vuids = @(
            $lines | Select-String -Pattern 'VUID-[A-Za-z0-9_\-]+' -AllMatches |
                ForEach-Object { $_.Matches.Value }
        )
        $unexpected = @($vuids | Where-Object { $_ -ne $allowedVuid })
        $framesRan = @($lines | Where-Object { $_ -match "VALIDATION_FRAMES=120" }).Count -gt 0

        Write-Host ""
        if (-not $framesRan) {
            Write-Host "[FAIL] 校验层 soak 没有跑满 120 帧——校验可能根本没启用" -ForegroundColor Red
            exit 1
        }
        if ($unexpected.Count -gt 0) {
            Write-Host "[FAIL] 未登记的校验层错误 $($unexpected.Count) 条：" -ForegroundColor Red
            $unexpected | Sort-Object -Unique | ForEach-Object { Write-Host "   $_" }
            exit 1
        }
        Write-Host ("校验层 PASSED：120 帧无未登记 VUID（已知例外 $($vuids.Count) 条，见 D36）") -ForegroundColor Green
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
    # 恢复被本脚本改过的环境，避免污染同一终端里的后续命令（D23）。
    $env:PATH = $originalPath
    if ($null -eq $originalShaderDir) {
        Remove-Item Env:\GS3D_SHADER_DIR -ErrorAction SilentlyContinue
    } else {
        $env:GS3D_SHADER_DIR = $originalShaderDir
    }
    Remove-Item Env:\GS3D_PROBE_ZEROCOPY -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PROBE_SIZE -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PROBE_BUNDLE -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PROBE_VALIDATION -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PRESENT_ZEROCOPY -ErrorAction SilentlyContinue
    Pop-Location

    # 残留进程会让下一次验证拿到被锁死的显存/端口（项目红线）。
    $residual = @(Get-Process -Name gs3d_ffi_probe, GeoScatter3D-Workbench -ErrorAction SilentlyContinue)
    if ($residual.Count -gt 0) {
        Write-Host "[FAIL] 残留进程：$($residual.ProcessName -join ', ')" -ForegroundColor Red
        exit 1
    }
}
