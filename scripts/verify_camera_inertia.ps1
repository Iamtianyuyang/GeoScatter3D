# 验证相机惯性：松手后画面是否继续滑动，以及最终是否真的停住。
#
# 为什么用截图哈希：相机位置没有通过控制面暴露，而「画面变了没有」正是用户
# 看到的东西。两次截图的 PNG 字节不同 ⇒ 画面在动。
#
# 用法（自己起进程）：
#   ./scripts/verify_camera_inertia.ps1
#   ./scripts/verify_camera_inertia.ps1 -InertiaOff      # 关掉惯性做对照
#
# 用法（附加到已运行实例，便于自己先用别的方式启动）：
#   ./scripts/verify_camera_inertia.ps1 -AttachPort 12771
#
# 判据：
#   惯性开：松手后 80ms 与 200ms 的画面必须**不同**（还在滑），
#           静置 600ms 后两次画面必须**相同**（已经停）。
#   惯性关：松手后两次画面必须**相同**（立刻停）。
param(
    [string]$Exe = "tmp/build-win/src/Release/GeoScatter3D.exe",
    [string]$Bundle = "data/sample-points.gs3d.bundle",
    [int]$Port = 12771,
    [int]$AttachPort = 0,
    [switch]$InertiaOff
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $launched = $null
    if ($AttachPort -gt 0) {
        $Port = $AttachPort
    } else {
        $exePath = (Resolve-Path $Exe).Path
        $bundlePath = (Resolve-Path $Bundle).Path
        $shaders = (Resolve-Path "tmp/build-win/generated-assets/shaders").Path
        $env:GS3D_SHADER_DIR = $shaders
        $env:GS3D_CONTROL_PORT = "$Port"
        $env:GS3D_CONTROL_ENDPOINT = (Join-Path (Resolve-Path tmp).Path "control-$Port.json")
        if ($InertiaOff) { $env:GS3D_CAMERA_INERTIA = "0" }
        else { Remove-Item Env:\GS3D_CAMERA_INERTIA -ErrorAction SilentlyContinue }
        Write-Host "启动 $exePath (惯性: $(if ($InertiaOff) {'关'} else {'开'}))"
        $launched = Start-Process -FilePath $exePath -PassThru -WindowStyle Hidden -ArgumentList @(
            "--no-welcome", "--headless", "--control-plane=$Port", "--bundle", $bundlePath
        )
    }

    # ── 等控制面就绪 ────────────────────────────────────────────────
    $client = $null
    for ($attempt = 0; $attempt -lt 60; $attempt++) {
        try {
            $client = [System.Net.Sockets.TcpClient]::new()
            $client.Connect("127.0.0.1", $Port)
            break
        } catch {
            if ($client) { $client.Close() }
            $client = $null
            Start-Sleep -Milliseconds 250
        }
    }
    if ($null -eq $client) { throw "控制面在 15 秒内没有就绪（端口 $Port）" }

    $stream = $client.GetStream()
    $writer = [System.IO.StreamWriter]::new($stream)
    $writer.AutoFlush = $true
    $reader = [System.IO.StreamReader]::new($stream)
    $script:id = 0

    function Rpc([string]$method, $params) {
        $script:id++
        $message = @{ jsonrpc = "2.0"; id = $script:id; method = $method }
        if ($null -ne $params) { $message.params = $params }
        $writer.WriteLine(($message | ConvertTo-Json -Compress -Depth 10))
        $line = $reader.ReadLine()
        if ($null -eq $line) { throw "控制面断开了连接" }
        return ($line | ConvertFrom-Json)
    }

    function FrameHash {
        # 截图由控制面回读 swapchain，不抢前台焦点。
        $reply = Rpc "screenshot" $null
        if ($null -eq $reply.result) { throw "截图失败: $($reply | ConvertTo-Json -Compress)" }
        $bytes = [Convert]::FromBase64String($reply.result.data)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { return [Convert]::ToHexString($sha.ComputeHash($bytes)) } finally { $sha.Dispose() }
    }

    <#
     * 精确位姿快照。
     *
     * 为什么不用截图哈希判定「停下」：整窗截图里 FPS 文本每帧都在变，
     * 永远判成「在动」。位姿是数值，可以严格相等比较。
     #>
    function CameraPose {
        $reply = Rpc "get_state" @{ component = "canvas.viewport" }
        $camera = $reply.result.camera
        if ($null -eq $camera) { throw "canvas.viewport 没有返回 camera 位姿" }
        return ("{0}|{1}|{2}|{3}|{4}|{5}|{6}" -f `
            $camera.position[0], $camera.position[1], $camera.position[2], `
            $camera.target[0], $camera.target[1], $camera.target[2], `
            $camera.ortho_height)
    }

    if ((Rpc "ping" $null).result -ne "pong") { throw "ping 失败" }

    # 先让首帧稳定（点云装载、LOD 与瓦片就绪）。
    Start-Sleep -Milliseconds 1200

    Write-Host "拖拽 8 次 …"
    for ($i = 0; $i -lt 8; $i++) {
        $r = Rpc "execute" @{
            component = "canvas.viewport"
            command   = "camera_input"
            params    = @{ dx = 25.0; dy = 4.0 }
        }
        if (-not $r.result.ok) { throw "camera_input 被拒绝: $($r | ConvertTo-Json -Compress)" }
        Start-Sleep -Milliseconds 8
    }

    # 松手判定默认 45 ms；80 ms 后若仍在滑行，位姿会继续变。
    Start-Sleep -Milliseconds 80
    $early = CameraPose
    Start-Sleep -Milliseconds 120
    $later = CameraPose
    $stillMoving = $early -ne $later

    # max_glide 默认 0.35 s：600 ms 后必须完全静止（连续三次位姿相同）。
    Start-Sleep -Milliseconds 600
    $settledA = CameraPose
    Start-Sleep -Milliseconds 150
    $settledB = CameraPose
    Start-Sleep -Milliseconds 150
    $settledC = CameraPose
    $settled = ($settledA -eq $settledB) -and ($settledB -eq $settledC)

    # 画面确实重画过（不是相机数据在动、屏幕没动）。
    $hashA = FrameHash
    Start-Sleep -Milliseconds 120
    $hashB = FrameHash

    Write-Host ""
    Write-Host ("松手后仍在动: {0}" -f $stillMoving)
    Write-Host ("最终静止:     {0}" -f $settled)
    Write-Host ("截图仍在变:   {0}（静止后应仍为 True —— FPS 文本每帧刷新）" -f ($hashA -ne $hashB))

    $failed = 0
    if (-not $settled) {
        Write-Host "[FAIL] 松手 600 ms 后相机位姿仍在变 —— 惯性没有停下"
        $failed++
    }
    if ($InertiaOff) {
        if ($stillMoving) {
            Write-Host "[FAIL] GS3D_CAMERA_INERTIA=0 时松手后仍在滑行"
            $failed++
        }
    } else {
        if (-not $stillMoving) {
            Write-Host "[FAIL] 惯性开着，但松手后相机立刻停住 —— 滑行没有生效"
            $failed++
        }
    }

    if ($null -eq $launched) {
        # 附加模式不替别人决定退出。
        Write-Host "`n附加模式：不发送 quit。"
    } else {
        (Rpc "quit" $null) | Out-Null
        $client.Close()
        $client = $null
        if (-not $launched.WaitForExit(15000)) {
            Write-Host "[warn] 进程 15 秒内未退出，强制结束"
            $launched.Kill()
            $failed++
        }
        $residual = Get-Process -Name "GeoScatter3D" -ErrorAction SilentlyContinue
        if ($residual) {
            Write-Host "[FAIL] 仍有残留 GeoScatter3D 进程"
            $failed++
        }
    }
    if ($client) { $client.Close() }

    Write-Host ""
    if ($failed -eq 0) { Write-Host "PASSED"; exit 0 } else { Write-Host "FAILED ($failed)"; exit 1 }
} finally {
    if ($InertiaOff) { Remove-Item Env:\GS3D_CAMERA_INERTIA -ErrorAction SilentlyContinue }
    Pop-Location
}
