# 从源码复现桌面版的静态检查、原生测试、Flutter 测试和实际窗口回归。
[CmdletBinding()]
param(
    [ValidateRange(1,64)][int]$Jobs = 6,
    [switch]$Offline,
    [string]$Archive
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if ($Archive) { $Archive = (Get-Item -LiteralPath $Archive -ErrorAction Stop).FullName }

function Invoke-CheckedCommand([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program $($Arguments -join ' ') failed ($LASTEXITCODE)" }
}

function Assert-ViewersClosed {
    $Running = Get-Process -Name GeoScatter3D,GeoScatter3D-Workbench -ErrorAction SilentlyContinue
    if ($Running) { throw "请关闭正在运行的工作台与桌面版后重试，进程号 $($Running.Id)" }
}

function Initialize-BenchmarkData([string]$Directory, [int]$Points) {
    if (!(Test-Path -LiteralPath $Directory)) {
        Invoke-CheckedCommand './tmp/build-win/src/Release/gs3d_bench_bundle.exe' @(
            '--out', $Directory, '--points', $Points
        )
    }
    foreach ($File in 'source.gs3d','lod.gs3dlod','tiles.gs3dtiles','tiles.gs3dtiles.index') {
        if (!(Test-Path -LiteralPath "$Directory/$File" -PathType Leaf)) {
            throw "已有的测试数据不完整，请另行备份后移走 $Directory 重试"
        }
    }
}

$SavedEnvironment = @{}
foreach ($Name in 'NO_PROXY','PYTHONUTF8','PYTHONDONTWRITEBYTECODE','GS3D_SHADER_DIR','GS3D_ENGINE_E2E','GS3D_INVENTORY_OUT') {
    $SavedEnvironment[$Name] = [Environment]::GetEnvironmentVariable($Name)
}
Push-Location $Root
try {
    $env:NO_PROXY = "localhost,127.0.0.1,$env:NO_PROXY"
    $env:PYTHONUTF8 = '1'
    $env:PYTHONDONTWRITEBYTECODE = '1'
    Assert-ViewersClosed
    Invoke-CheckedCommand python @('scripts/check_include_deps.py')
    Invoke-CheckedCommand python @('scripts/check_engineering_guardrails.py')
    & "$Root/scripts/build_workbench.ps1" -Platform Windows -Jobs $Jobs -Offline:$Offline
    Invoke-CheckedCommand cmake @('--build','tmp/build-win','--config','Release','--parallel',$Jobs)
    Initialize-BenchmarkData 'tmp/bench-bundle-1m' 1000000
    Initialize-BenchmarkData 'tmp/bench-dev' 250000
    Invoke-CheckedCommand ctest @('--test-dir','tmp/build-win','-C','Release','--output-on-failure')

    $env:GS3D_SHADER_DIR = "$Root/tmp/build-win/generated-assets/shaders"
    $env:GS3D_ENGINE_E2E = '1'
    $env:GS3D_INVENTORY_OUT = "$Root/tmp/click-audit/inventory.json"
    Push-Location 'ui_flutter'
    try {
        Invoke-CheckedCommand flutter @('analyze','--no-pub')
        Invoke-CheckedCommand flutter @('test','--no-pub','--reporter','expanded','--dart-define=GS3D_START_ARGS=--no-welcome')
    } finally {
        Pop-Location
    }
    try {
        Invoke-CheckedCommand python @('scripts/smoke_workbench.py','--round-trip','tmp/bench-bundle-1m')
        Assert-ViewersClosed
        Invoke-CheckedCommand python @('scripts/smoke_workbench.py','--classic')
        if ($Archive) {
            Assert-ViewersClosed
            Invoke-CheckedCommand python @('scripts/smoke_workbench.py','--archive',$Archive)
        }
    } finally {
        Assert-ViewersClosed
    }
    Write-Output 'GeoScatter3D Windows tests passed'
} finally {
    Pop-Location
    foreach ($Name in $SavedEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($Name, $SavedEnvironment[$Name])
    }
}
