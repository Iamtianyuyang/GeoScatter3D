# 在只读模拟器快照上回归手机和平板。生命周期由本脚本管理，不修改已有设备。
[CmdletBinding()]
param(
    [string]$Avd = 'Pixel_8a',
    [ValidateSet('Phone','Tablet','Both','Documents','All')][string]$Layout = 'Both',
    [string]$Gpu = 'host',
    [int]$Port = 5582,
    [string]$PreviewApk
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Logs = Join-Path $Root "tmp/android-test-$Port"
$Emulator = "$env:ANDROID_HOME/emulator/emulator.exe"
$Adb = "$env:ANDROID_HOME/platform-tools/adb.exe"
$Serial = "emulator-$Port"
if ($PreviewApk) {
    $PreviewPath = (Get-Item -LiteralPath $PreviewApk -ErrorAction Stop).FullName
}
$env:NO_PROXY = "127.0.0.1,localhost,$env:NO_PROXY"
if ($Port -lt 5554 -or $Port -gt 5682 -or $Port % 2 -ne 0) { throw '请选择可用的模拟器偶数端口' }
if ($Avd -notin (& $Emulator -list-avds)) { throw "未找到模拟器 $Avd" }
if ((& $Adb devices) -match "^$Serial\s") { throw "端口 $Port 已被占用" }
if (Get-NetTCPConnection -LocalPort $Port,($Port+1) -State Listen -ErrorAction SilentlyContinue) {
    throw "检测到已有监听器，请指定其他端口"
}
New-Item -Path $Logs -ItemType Directory -Force | Out-Null
$Arguments = @('-avd',$Avd,'-read-only','-no-window','-no-audio','-no-snapshot',
               '-no-boot-anim','-memory','4096','-gpu',$Gpu,'-port',$Port)
$Process = Start-Process -FilePath $Emulator -ArgumentList $Arguments -PassThru -WindowStyle Hidden -RedirectStandardError "$Logs/stderr.log" -RedirectStandardOutput "$Logs/emulator.log"
Push-Location (Join-Path $Root 'ui_flutter')
try {
    # 上一次可能是发布构建，先恢复集成测试需要的插件清单。
    & flutter pub get --offline *> "$Logs/pub-get.log"
    if ($LASTEXITCODE) { throw "请先运行 build_workbench.ps1 准备依赖，详见 $Logs/pub-get.log" }
    if ($Layout -eq 'All') {
        Push-Location 'android'
        try {
            & .\gradlew.bat :app:testDebugUnitTest --offline --console=plain *> "$Logs/jvm.log"
            if ($LASTEXITCODE) { throw "Android 单元测试失败，详见 $Logs/jvm.log" }
            $Reports = Get-ChildItem '../build/app/test-results/testDebugUnitTest' -Filter 'TEST-*.xml'
            $Total = 0
            foreach ($Report in $Reports) {
                $Suite = ([xml](Get-Content -Raw -LiteralPath $Report.FullName)).testsuite
                if ([int]$Suite.failures -or [int]$Suite.errors -or [int]$Suite.skipped) {
                    throw "Android 测试未完整通过 $($Suite.name)"
                }
                $Total += [int]$Suite.tests
            }
            if ($Total -lt 1) { throw '未找到 Android 单元测试结果' }
            Write-Output "Android JVM tests passed ($Total)"
        } finally {
            Pop-Location
        }
    }
    $Expiry = (Get-Date).AddMinutes(4)
    do {
        if ($Process.HasExited) { throw "模拟器启动失败，详见 $Logs" }
        Start-Sleep -Milliseconds 1500
        $Boot = & $Adb -s $Serial shell getprop sys.boot_completed 2>$null
    } until ($Boot -eq '1' -or (Get-Date) -gt $Expiry)
    if ($Boot -ne '1') { throw '模拟器启动超时' }
    if ((& $Adb -s $Serial shell pm list packages com.geoscatter3d.ui_flutter) -match '^package:com\.geoscatter3d\.ui_flutter$') {
        throw '只读快照中已有同名软件，请选择其他虚拟设备。'
    }
    & $Adb -s $Serial shell input keyevent 82
    & $Adb -s $Serial shell getprop ro.build.version.sdk
    & $Adb -s $Serial shell pm list features | Select-String 'vulkan' | ForEach-Object Line
    if ($PreviewApk) {
        $PreviewId = 'com.geoscatter3d.ui_flutter.preview'
        if ((& $Adb -s $Serial shell pm list packages $PreviewId) -contains "package:$PreviewId") {
            throw '该快照已安装预览包，请换用干净的模拟器。'
        }
        & $Adb -s $Serial install $PreviewPath
        if ($LASTEXITCODE) { throw '预览包安装失败' }
        $Installed = & $Adb -s $Serial shell pm path $PreviewId
        $Activity = & $Adb -s $Serial shell cmd package resolve-activity --brief $PreviewId
        if (!($Installed -match '^package:.+base\.apk$') -or
            !($Activity -contains "$PreviewId/com.geoscatter3d.ui_flutter.MainActivity")) {
            throw "预览包未提供可启动入口。$Installed $Activity"
        }
        Write-Output "Verified package $PreviewId and launcher on $Serial"
    }
    if ($Layout -in @('Documents','All')) {
        & python "$Root/scripts/drive_android_documents.py" $Serial $Logs *> "$Logs/doc-driver.log"
        $Code = $LASTEXITCODE
        & $Adb -s $Serial logcat -d -s flutter:V GS3D:V AndroidRuntime:E libc:F UiAutomation:E > "$Logs/doc-logcat.log"
        Get-Content "$Logs/doc-driver.log" -Tail 12 | ForEach-Object { $_.Substring(0,[Math]::Min(250,$_.Length)) }
        if ($Code) { throw "系统文档测试失败，详见 $Logs/doc-driver.log 和 documents.log" }
    }
    foreach ($View in 'Phone','Tablet') {
        if ($Layout -notin @('Both','All') -and $Layout -ne $View) { continue }
        if ($View -eq 'Tablet') {
            & $Adb -s $Serial shell wm density 240
            & $Adb -s $Serial shell wm size 1800x1200
        }
        $Log = "$Logs/$View.log"
        Write-Output "$View running on $Serial"
        & flutter test integration_test/engine_smoke_test.dart -d $Serial --no-pub --reporter expanded --dart-define=GS3D_START_ARGS=--no-welcome *> $Log
        $Code = $LASTEXITCODE
        & $Adb -s $Serial logcat -d -s flutter:V GS3D:V AndroidRuntime:E libc:F > "$Logs/$View-logcat.log"
        Get-Content $Log | Where-Object { $_ -match 'GS3D_(DEVICE|FLOW)|Expected:|Actual:|Error:|exception was|All tests passed|Some tests failed|Could not|Exception:' } |
            Select-Object -First 15 | ForEach-Object { $_.Substring(0,[Math]::Min(250,$_.Length)) }
        if ($Code) { throw "Android $View 未通过，详见 $Log" }
    }
} finally {
    Pop-Location
    if (!$Process.HasExited) {
        if ((& $Adb devices) -match "^$Serial\s+device") {
            & $Adb -s $Serial emu kill 2>$null | Out-Null
        }
        if (!$Process.WaitForExit(25000)) { throw '只读模拟器未能及时退出' }
    }
    for ($Attempt = 0; $Attempt -lt 40; $Attempt++) {
        if (!((& $Adb devices) -match "^$Serial\s")) { break }
        Start-Sleep -Milliseconds 250
    }
    if ((& $Adb devices) -match "^$Serial\s") { throw "模拟器 $Serial 仍在运行" }
    Write-Output "Closed $Serial"
}
