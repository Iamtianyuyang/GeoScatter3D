# 一条命令跑完全部性能基准，输出可存档、可对比的 JSON 基线。
#
# 为什么需要它：性能优化没有基线就只能靠回忆，「快了 30%」这种话不可审计。
# 本脚本把纯 CPU 基准（gs3d_perf_bench）与端到端基准（gs3d_ffi_probe）
# 放在同一次运行里，落到一个带时间戳的 JSON。
#
# 用法：
#   ./scripts/bench_all.ps1                      # 5 轮
#   ./scripts/bench_all.ps1 -Rounds 9            # 更多轮，中位数更稳
#   ./scripts/bench_all.ps1 -Compare tmp/perf-baseline-XXX.json   # 与基线对比
#
# 判据：**同一机器上的前后对比**。跨机器的绝对毫秒不可比。
# 每次运行都会打印 `key=value` 行；脚本把它们收进 JSON 的 metrics 字段。
param(
    [string]$Build = "tmp/build-win",
    [int]$Rounds = 5,
    [string]$Compare = "",
    [string]$Out = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $bench = Join-Path $Build "src/Release/gs3d_perf_bench.exe"
    $probe = Join-Path $Build "src/Release/gs3d_ffi_probe.exe"
    $runner = "ui_flutter/build/windows/x64/runner/Release"

    if (-not (Test-Path $bench)) { throw "缺少 $bench，先运行 cmake --build $Build --config Release" }
    if (-not (Test-Path $probe)) { throw "缺少 $probe" }

    if ([string]::IsNullOrWhiteSpace($Out)) {
        $stamp = (Get-Date).ToString("yyyyMMdd-HHmmss")
        $Out = "tmp/perf-baseline-$stamp.json"
    }

    $metrics = [ordered]@{}
    $raw = [ordered]@{}

    # ── 纯 CPU：CSV 解析 / LOD 建链 / 区域统计 ────────────────────────
    Write-Host "== gs3d_perf_bench ==" -ForegroundColor Cyan
    $cpuLines = & $bench --mode all --rounds $Rounds 2>&1
    $cpuLines | Where-Object { $_ -match "^(csv|lod|stats|gs3d_read)\." } | ForEach-Object {
        Write-Host "  $_"
        # CPU 基准的格式是 "csv.read_ms median=27.6 min=... n=5"（键与值之间是空格），
        # 与 FFI 探针的 "key=value" 不同，两种都要认。只收耗时项。
        $medianMatch = [regex]::Match($_, '^\s*([a-zA-Z][a-zA-Z0-9_.]*_ms)\s+median=([0-9.]+)')
        if ($medianMatch.Success) {
            $metrics[$medianMatch.Groups[1].Value] = [double]$medianMatch.Groups[2].Value
        }
        foreach ($match in [regex]::Matches($_, '([a-zA-Z][a-zA-Z0-9_.]*_ms)=([0-9.]+)')) {
            $metrics[$match.Groups[1].Value] = [double]$match.Groups[2].Value
        }
    }

    # ── 端到端：真实 DLL + 真实 Vulkan（生产规模）──────────────────────
    $shaderDir = Join-Path $Build "generated-assets/shaders"
    if (Test-Path $shaderDir) { $env:GS3D_SHADER_DIR = (Resolve-Path $shaderDir).Path }
    if (Test-Path $runner) {
        $env:PATH = (Resolve-Path $runner).Path + ";" + $env:PATH
    }
    $bundle = "tmp/bench-bundle-1m"
    if (Test-Path $bundle) {
        Write-Host "== gs3d_ffi_probe (1196x591 / 1M + tiles) ==" -ForegroundColor Cyan
        $env:GS3D_PROBE_SIZE = "1196x591"
        $env:GS3D_PROBE_BUNDLE = (Resolve-Path $bundle).Path
    } else {
        Write-Host "== gs3d_ffi_probe (800x600 / 200k synthetic) ==" -ForegroundColor Cyan
        Remove-Item Env:\GS3D_PROBE_SIZE -ErrorAction SilentlyContinue
        Remove-Item Env:\GS3D_PROBE_BUNDLE -ErrorAction SilentlyContinue
    }
    $probeLines = & $probe 2>&1
    $probeLines | Where-Object { $_ -match "frame_ms|glide_ms|^\[FAIL\]" } | ForEach-Object {
        Write-Host "  $_"
    }
    foreach ($match in [regex]::Matches(($probeLines -join "`n"), 'frame_ms median=([0-9.]+) p95=([0-9.]+)')) {
        $metrics["frame.median_ms"] = [double]$match.Groups[1].Value
        $metrics["frame.p95_ms"] = [double]$match.Groups[2].Value
    }
    $probeFailed = @($probeLines | Where-Object { $_ -match "^\[FAIL\]" }).Count -gt 0

    # ── 落盘 ──────────────────────────────────────────────────────────
    $payload = [ordered]@{
        created_at = (Get-Date).ToString("o")
        machine    = [ordered]@{
            computer = $env:COMPUTERNAME
            # ProcessorCount 免权限；Get-CimInstance 在受限环境里会被拒绝访问。
            cores    = [System.Environment]::ProcessorCount
            os       = [System.Environment]::OSVersion.VersionString
        }
        rounds     = $Rounds
        metrics    = $metrics
        probe_ok   = -not $probeFailed
    }
    $OutDir = Split-Path -Parent $Out
    if ($OutDir -and -not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
    $payload | ConvertTo-Json -Depth 6 | Set-Content -Path $Out -Encoding utf8
    Write-Host ""
    Write-Host "基线已写入 $Out"

    # ── 与既有基线对比 ────────────────────────────────────────────────
    if (-not [string]::IsNullOrWhiteSpace($Compare)) {
        if (-not (Test-Path $Compare)) { throw "找不到对比基线 $Compare" }
        $baseline = Get-Content $Compare -Raw | ConvertFrom-Json
        Write-Host ""
        # .NET 复合格式只接受 {index,alignment:format}，对齐值不带 '>'。
        Write-Host ("{0,-26} {1,10} {2,10} {3,10}" -f "指标", "基线", "本次", "变化")
        Write-Host ("-" * 60)
        $regressions = 0
        foreach ($name in $metrics.Keys) {
            $now = [double]$metrics[$name]
            $before = $baseline.metrics.$name
            if ($null -eq $before) { continue }
            $before = [double]$before
            if ($before -le 0) { continue }
            $delta = ($now / $before - 1.0) * 100.0
                        # 变快是负。判回退要同时满足两条：
            #   1) 相对变化 > 5%（滤掉正常抖动）；
            #   2) 绝对变化 > 0.05 ms（否则 0.11 -> 0.12 ms 这种亚毫秒项
            #      会以 12% 的「回退」刷屏，那不是信号）。            if ($delta -gt 5.0 -and ($now - $before) -gt 0.05) { $regressions++ }
            Write-Host ("{0,-26} {1,10:F3} {2,10:F3} {3,9:F1}%" -f $name, $before, $now, $delta)
        }
        Write-Host ""
        if ($regressions -gt 0) {
            Write-Host "[注意] 有 $regressions 项比基线慢超过 5%" -ForegroundColor Yellow
        } else {
            Write-Host "没有指标回退超过 5%" -ForegroundColor Green
        }
    }

    if ($probeFailed) { Write-Host "[FAIL] 端到端探针有失败断言" -ForegroundColor Red; exit 1 }
    exit 0
} finally {
    Remove-Item Env:\GS3D_PROBE_SIZE -ErrorAction SilentlyContinue
    Remove-Item Env:\GS3D_PROBE_BUNDLE -ErrorAction SilentlyContinue
    Pop-Location
}
