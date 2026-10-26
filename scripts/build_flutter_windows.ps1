<#
.SYNOPSIS
    Build and stage the complete native runtime, then optionally build Flutter.
#>
param(
    [ValidateSet('Debug', 'Profile', 'Release')]
    [string]$Config = 'Release',
    [switch]$NativeOnly,
    [string]$VcpkgRoot = $env:VCPKG_ROOT
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$BuildDir = Join-Path $RepoRoot 'tmp/build-win'
$FlutterDir = Join-Path $RepoRoot 'ui_flutter'
$NativeConfig = if ($Config -eq 'Profile') { 'Release' } else { $Config }

# VS Code 启动的终端不一定继承 CMake PATH，兼容独立安装和 VS 内置工具。
$Cmake = Get-Command cmake -ErrorAction SilentlyContinue
if ($Cmake) { $Cmake = $Cmake.Source } else {
    $Cmake = Join-Path $env:ProgramFiles 'CMake/bin/cmake.exe'
    if (-not (Test-Path -LiteralPath $Cmake)) {
        $Vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
        if (Test-Path -LiteralPath $Vswhere) {
            $VsRoot = & $Vswhere -latest -products '*' -property installationPath
            if ($VsRoot) { $Cmake = Join-Path $VsRoot 'Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe' }
        }
    }
}
if (-not (Test-Path -LiteralPath $Cmake)) { throw 'CMake 3.28+ is required.' }

function Invoke-Checked {
    param([string]$Program, [string[]]$Arguments)
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE" }
}

$ConfigureArgs = @('-S', $RepoRoot, '-B', $BuildDir, '-DBUILD_TESTING=ON')
if (-not (Test-Path (Join-Path $BuildDir 'CMakeCache.txt'))) {
    if (-not $VcpkgRoot -and (Test-Path 'C:/vcpkg/scripts/buildsystems/vcpkg.cmake')) {
        $VcpkgRoot = 'C:/vcpkg'
    }
    if ($VcpkgRoot) {
        $ConfigureArgs += "-DCMAKE_TOOLCHAIN_FILE=$VcpkgRoot/scripts/buildsystems/vcpkg.cmake"
    }
}
Write-Host "==> Building native runtime ($NativeConfig)..."
Invoke-Checked $Cmake $ConfigureArgs
 # Flutter 桌面端通过 gs3d_ffi 直连单进程引擎；已移除的旧 viewer 可执行
 # GeoScatter3D（旧 viewer 入口 main.cpp，已随 a690eb6 前端迁移删除）不要再加回来。
 # 原生代码在 2026-10-26 整体搬到 native/ 下，下面的构建树取径必须是 native/src/…；
 # 不要退回旧径——旧径可能残留搬迁前的 DLL，会把过期二进制"成功"部署进 Runner。
 # GeoScatter3DPreprocess 是独立的数据预处理 CLI，依旧在构建与文档里。
# gs3d_mcp 是 agent/MCP 接入点（stdio 转发到引擎控制面），跟着运行时一起出：
# 控制面默认不开（需 GS3D_CONTROL_PORT 或 control_start），因此带上它不会
# 给生产构建增加对外监听面。
Invoke-Checked $Cmake @('--build', $BuildDir, '--config', $NativeConfig, '--target',
    'gs3d_ffi', 'gs3d_mcp', '--parallel')

# 原生资源只暂存到 tmp；Flutter CMake 的 install 步骤负责部署 Debug/Release。
$StageDir = Join-Path $RepoRoot "tmp/flutter-native/$Config"
$NativeDir = Join-Path $BuildDir "native/src/$NativeConfig"
$FfiDir = Join-Path $BuildDir "native/src/ffi/$NativeConfig"
# 暂存目录必须每次重建：Copy-Item 只合并不删除，源里删过的资源（如旧字体/图标）
# 会一直留在暂存目录，随后被 Flutter install 打进 runner 目录继续出货。
if (Test-Path -LiteralPath $StageDir) {
    Remove-Item -LiteralPath $StageDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null
Copy-Item -LiteralPath (Join-Path $FfiDir 'gs3d_ffi.dll') -Destination $StageDir -Force
$McpExe = Join-Path $NativeDir 'gs3d_mcp.exe'
if (-not (Test-Path -LiteralPath $McpExe)) {
    throw "Missing MCP facade: $McpExe (gs3d_mcp 未构建成功？)"
}
Copy-Item -LiteralPath $McpExe -Destination $StageDir -Force
foreach ($RuntimeDir in @($NativeDir, $FfiDir)) {
    Get-ChildItem -LiteralPath $RuntimeDir -Filter '*.dll' | Copy-Item -Destination $StageDir -Force
}
foreach ($Directory in @('assets', 'config', 'examples')) {
    $DestinationDir = Join-Path $StageDir $Directory
    if (Test-Path -LiteralPath $DestinationDir) {
        Remove-Item -LiteralPath $DestinationDir -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $DestinationDir | Out-Null
    if ($Directory -eq 'assets') {
        # 直接取「源树静态资源 + 构建树编译出的 SPIR-V（源树没有 .spv）」，
        # 不再从某个目标的输出目录复制：那种目录是 copy_directory 合并出来的，
        # 源里已删除的资源会一直残留并被继续打包（旧字体/icon.svg 就这么出过货）。
        # 源树资产自 2026-10-26 起在 native/assets/ 下；暂存目标仍是包内的 assets/，
        # 部署布局（Runner 里 assets/shaders/*.spv）不变。
        Copy-Item (Join-Path $RepoRoot 'native/assets/*') $DestinationDir -Recurse -Force
        Copy-Item (Join-Path $BuildDir 'generated-assets/shaders/*.spv') (Join-Path $DestinationDir 'shaders') -Force
    } else {
        Copy-Item (Join-Path $RepoRoot "$Directory/*") $DestinationDir -Recurse -Force
    }
}
Write-Host "==> Native runtime staged at $StageDir"

# Flutter 会随已安装的 VS 工具链切换生成器；保留旧产物并让下一次 F5 重新配置。
$FlutterCmakeDir = Join-Path $FlutterDir 'build/windows/x64'
$FlutterCache = Join-Path $FlutterCmakeDir 'CMakeCache.txt'
$Vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
if ((Test-Path -LiteralPath $FlutterCache) -and (Test-Path -LiteralPath $Vswhere)) {
    $CachedGenerator = Select-String -LiteralPath $FlutterCache -Pattern '^CMAKE_GENERATOR:INTERNAL=Visual Studio ([0-9]+) '
    $InstalledVersion = & $Vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationVersion
    if ($CachedGenerator -and $InstalledVersion -and ([version]$InstalledVersion).Major -ne [int]$CachedGenerator.Matches[0].Groups[1].Value) {
        $SourcePath = [IO.Path]::GetFullPath($FlutterCmakeDir)
        $ArchivePath = [IO.Path]::GetFullPath((Join-Path $RepoRoot ('tmp/flutter-cmake-' + [Guid]::NewGuid().ToString('N'))))
        $AllowedSource = [IO.Path]::GetFullPath((Join-Path $RepoRoot 'ui_flutter/build/windows')) + [IO.Path]::DirectorySeparatorChar
        $AllowedArchive = [IO.Path]::GetFullPath((Join-Path $RepoRoot 'tmp')) + [IO.Path]::DirectorySeparatorChar
        if (!$SourcePath.StartsWith($AllowedSource, [StringComparison]::OrdinalIgnoreCase) -or !$ArchivePath.StartsWith($AllowedArchive, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected Flutter build directory.' }
        Move-Item -LiteralPath $SourcePath -Destination $ArchivePath
        Write-Host "==> Archived obsolete Flutter CMake output to $ArchivePath"
    }
}
if ($NativeOnly) { return }

# 代理拦截 localhost WebSocket 会导致 flutter_tester 和 flutter build 中断。
# 强制绕过代理访问本地地址，不影响其他网络请求。
if (-not $env:NO_PROXY) { $env:NO_PROXY = 'localhost,127.0.0.1' }
elseif ($env:NO_PROXY -notmatch 'localhost') { $env:NO_PROXY = "localhost,127.0.0.1,$env:NO_PROXY" }

Push-Location $FlutterDir
try {
    Invoke-Checked 'flutter' @('build', 'windows', "--$($Config.ToLowerInvariant())")
} finally {
    Pop-Location
}
$RunnerDir = Join-Path $FlutterDir "build/windows/x64/runner/$Config"
foreach ($File in @('ui_flutter.exe', 'gs3d_ffi.dll', 'gs3d_mcp.exe', 'assets/shaders/point.vert.spv', 'assets/shaders/point.frag.spv')) {
    if (-not (Test-Path -LiteralPath (Join-Path $RunnerDir $File))) {
        throw "Incomplete Flutter runtime: $File"
    }
}
Write-Host "==> Flutter Desktop build succeeded: $RunnerDir/ui_flutter.exe" -ForegroundColor Green
