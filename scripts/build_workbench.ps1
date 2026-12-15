# 从当前源码生成桌面或 Android 工作台。不会复用另一个工作区的库。
[CmdletBinding()]
param(
    [ValidateSet('Windows','Android','All')][string]$Platform = 'All',
    [string]$VcpkgRoot = $env:VCPKG_ROOT,
    [string]$NdkRoot = $env:ANDROID_NDK_HOME,
    [switch]$NativeOnly,
    [switch]$AndroidPreview,
    [switch]$Offline,
    [int]$Jobs = 6
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Desktop = Join-Path $Root 'tmp/build-win'
$App = Join-Path $Root 'ui_flutter'
if (!$VcpkgRoot) { $VcpkgRoot = $env:VCPKG_INSTALLATION_ROOT }
if (!$VcpkgRoot) { $VcpkgRoot = 'C:/vcpkg' }
$env:NO_PROXY = "localhost,127.0.0.1,$env:NO_PROXY"

function Invoke-BuildCommand([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed ($LASTEXITCODE)" }
}

function Copy-WorkbenchShaders([string]$Destination) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    foreach ($Shader in 'point.vert.spv','point.frag.spv') {
        Copy-Item -LiteralPath "$Desktop/generated-assets/shaders/$Shader" -Destination $Destination -Force
    }
}

Invoke-BuildCommand cmake @('-S', $Root, '-B', $Desktop, '-DBUILD_TESTING=ON',
    "-DCMAKE_TOOLCHAIN_FILE=$VcpkgRoot/scripts/buildsystems/vcpkg.cmake")
$Targets = @('gs3d_shaders')
if ($Platform -ne 'Android') { $Targets += @('gs3d_ffi','gs3d_mcp') }
Invoke-BuildCommand cmake (@('--build', $Desktop, '--config', 'Release', '--parallel', $Jobs, '--target') + $Targets)
Copy-WorkbenchShaders "$App/assets/shaders"

if ($Platform -ne 'Android') {
    $Stage = Join-Path $Root 'tmp/flutter-native/Release'
    Copy-WorkbenchShaders "$Stage/assets/shaders"
    Copy-Item -LiteralPath "$Desktop/src/ffi/Release/gs3d_ffi.dll" -Destination $Stage -Force
    Copy-Item -LiteralPath "$Desktop/src/Release/gs3d_mcp.exe" -Destination $Stage -Force
    Get-ChildItem -LiteralPath "$Desktop/src/ffi/Release" -Filter '*.dll' |
        Copy-Item -Destination $Stage -Force
}

if ($Platform -ne 'Windows') {
    if (!$NdkRoot) {
        $NdkRoot = (Get-ChildItem "$env:ANDROID_HOME/ndk" -Directory |
            Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1).FullName
    }
    # 仅给编译器引入 nlohmann 子树，避免把 Windows 系统头放到 NDK 搜索路径。
    $JsonHeaders = Join-Path $Root 'tmp/android-headers'
    New-Item -ItemType Directory -Path $JsonHeaders -Force | Out-Null
    Copy-Item -LiteralPath "$VcpkgRoot/installed/x64-windows/include/nlohmann" -Destination $JsonHeaders -Recurse -Force
    foreach ($Abi in 'arm64-v8a','x86_64') {
        $Build = Join-Path $Root "tmp/android-$Abi"
        $Lib = Join-Path $App "android/app/src/main/jniLibs/$Abi"
        Invoke-BuildCommand cmake @('-G', 'Ninja', '-S', $Root, '-B', $Build,
            "-DCMAKE_TOOLCHAIN_FILE=$NdkRoot/build/cmake/android.toolchain.cmake",
            "-DANDROID_ABI=$Abi", '-DANDROID_PLATFORM=android-29', '-DANDROID_STL=c++_static',
            '-DCMAKE_BUILD_TYPE=Release',
            "-DNLOHMANN_JSON_INCLUDE_DIR=$JsonHeaders")
        Invoke-BuildCommand cmake @('--build', $Build, '--target', 'gs3d_ffi', '--parallel', $Jobs)
        New-Item -ItemType Directory -Path $Lib -Force | Out-Null
        Copy-Item -LiteralPath "$Build/src/ffi/libgs3d_ffi.so" -Destination $Lib -Force
    }
}
if ($NativeOnly) { return }
Push-Location $App
try {
    $Fetch = @('pub','get')
    if ($Offline) { $Fetch += '--offline' }
    Invoke-BuildCommand flutter $Fetch
    if ($Platform -ne 'Android') {
        Invoke-BuildCommand flutter @('build','windows','--release','--no-pub')
    }
    if ($Platform -ne 'Windows') {
        # 预览包只允许使用独立包名，正式 AAB 由 build_android_release.ps1 处理。
        $FormerPreview = $env:GS3D_LOCAL_PREVIEW
        try {
            $Mode = '--debug'
            if ($AndroidPreview) {
                $env:GS3D_LOCAL_PREVIEW = 'true'
                $Mode = '--release'
            }
            # Flutter 生成插件注册表时必须知道发布模式，避免把集成测试插件写进预览 APK。
            $ApkArgs = @('build','apk',$Mode,'--target-platform','android-arm64,android-x64')
            if (!$AndroidPreview) { $ApkArgs += '--no-pub' }
            Invoke-BuildCommand flutter $ApkArgs
        } finally {
            $env:GS3D_LOCAL_PREVIEW = $FormerPreview
        }
    }
} finally {
    Pop-Location
}
