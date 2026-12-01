#Requires -Version 5.1
<#
.SYNOPSIS
    八服务健康巡检：构建 → 启动 → 轮询 → 输出表格 → 停止。

.DESCRIPTION
    对 gateway / facts / companion / realtime / privacy / director / voice / tts 逐个：
      1. go build 到临时目录（不污染工作区）
      2. 以本机地址启动进程，日志写入临时文件
      3. 轮询 /healthz，再取 /readyz 与 /version
      4. 停止进程

    健康语义按施工设计 §6.2：
      · /healthz 只证明进程活着，不查依赖
      · /readyz  回答"能否接业务流量"，依赖不可达时 503
      · /version 回答"我是谁"，不得包含密钥或用户数据

    本脚本只针对本机回环地址，不访问任何外部服务。

.PARAMETER Services
    要巡检的服务名子集，默认全部八个。

.PARAMETER TimeoutSeconds
    单个服务等待 /healthz 的最长秒数，默认 25。

.PARAMETER KeepRunning
    巡检后保留进程（调试用）。默认停止。

.EXAMPLE
    pwsh scripts/check-services.ps1

.EXAMPLE
    pwsh scripts/check-services.ps1 -Services gateway,facts

.NOTES
    退出码：0 = 全部健康；1 = 有服务未通过；2 = 前置条件不满足（Go 不可用等）。
#>
[CmdletBinding()]
param(
    [string[]]$Services = @('gateway', 'facts', 'companion', 'realtime', 'privacy', 'director', 'voice', 'tts'),
    [int]$TimeoutSeconds = 25,
    [switch]$KeepRunning
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

# 本机回环请求不应走系统代理（本机代理可能失效，会把本地请求也带偏）
try { [System.Net.WebRequest]::DefaultWebProxy = $null } catch { }

if ($null -eq (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 go 命令。先确认 Go 已安装且在 PATH 中。' -ForegroundColor Red
    exit 2
}

$portMap = @{
    gateway   = 8080
    facts     = 8081
    companion = 8082
    realtime  = 8083
    privacy   = 8084
    director  = 8085
    voice     = 8086
    tts       = 8087
}

$envFile = Join-Path $repoRoot '.env.local'
if (Test-Path -LiteralPath $envFile -PathType Leaf) {
    foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $eq = $t.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $t.Substring(0, $eq).Trim()
        $v = $t.Substring($eq + 1).Trim().Trim('"').Trim("'")
        if ($k -match '^[A-Z_][A-Z0-9_]*$') {
            Set-Item -Path ('Env:' + $k) -Value $v
        }
    }
}

# 构建
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
New-Item -ItemType Directory -Force -Path $binRoot | Out-Null

$results = New-Object System.Collections.ArrayList

foreach ($name in $Services) {
    if (-not $portMap.ContainsKey($name)) {
        Write-Host ('[WARN] 未知服务名，跳过：{0}' -f $name) -ForegroundColor Yellow
        continue
    }
    $port = $portMap[$name]
    $cmdRel = Join-Path 'services' (Join-Path $name (Join-Path 'cmd' $name))
    $cmdFull = Join-Path $repoRoot $cmdRel

    $row = [pscustomobject]@{
        Service = $name
        Port    = $port
        Health  = '-'
        Ready   = '-'
        Version = '-'
        Status  = '未实现'
    }

    if (-not (Test-Path -LiteralPath $cmdFull -PathType Container)) {
        [void]$results.Add($row)
        continue
    }

    # 只有占位文件（无 .go 源）视为尚未实现，不触发构建，避免误报"构建失败"
    $goFiles = @(Get-ChildItem -LiteralPath $cmdFull -Filter '*.go' -File -Recurse -ErrorAction SilentlyContinue)
    if ($goFiles.Count -eq 0) {
        [void]$results.Add($row)
        continue
    }

    $exe = Join-Path $binRoot ($name + '.exe')
    Push-Location $repoRoot
    try {
        $buildOut = & go build -o $exe ('./' + ($cmdRel -replace '\\', '/')) 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) {
            $row.Status = '构建失败'
            $row.Health = 'n/a'
            [void]$results.Add($row)
            Write-Host ('[FAIL] {0} 构建失败：' -f $name) -ForegroundColor Red
            Write-Host ($buildOut.Trim()) -ForegroundColor DarkGray
            continue
        }
    } finally {
        Pop-Location
    }

    $logOut = Join-Path $binRoot ($name + '.out.log')
    $logErr = Join-Path $binRoot ($name + '.err.log')
    $proc = $null
    try {
        $proc = Start-Process -FilePath $exe -WorkingDirectory $repoRoot -PassThru `
            -WindowStyle Hidden -RedirectStandardOutput $logOut -RedirectStandardError $logErr

        $base = ('http://127.0.0.1:{0}' -f $port)
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $healthy = $false
        while ((Get-Date) -lt $deadline) {
            if ($proc.HasExited) { break }
            try {
                $h = Invoke-RestMethod -Uri ($base + '/healthz') -TimeoutSec 2 -UseBasicParsing
                if ($h.status -eq 'ok') { $healthy = $true; break }
            } catch { }
            Start-Sleep -Milliseconds 400
        }

        if ($healthy) {
            $row.Health = 'ok'
            try {
                $r = Invoke-RestMethod -Uri ($base + '/readyz') -TimeoutSec 3 -UseBasicParsing -ErrorAction Stop
                if ($r.ready) { $row.Ready = 'ready' } else { $row.Ready = 'not-ready' }
            } catch {
                $row.Ready = 'not-ready'
            }
            try {
                $v = Invoke-RestMethod -Uri ($base + '/version') -TimeoutSec 3 -UseBasicParsing
                $row.Version = [string]$v.version
            } catch {
                $row.Version = 'n/a'
            }
            $row.Status = 'PASS'
        } else {
            if ($proc.HasExited) {
                $row.Health = 'exited'
                $row.Status = ('进程退出 {0}' -f $proc.ExitCode)
            } else {
                $row.Health = 'timeout'
                $row.Status = '健康检查超时'
            }
        }
    } catch {
        $row.Status = ('启动失败：{0}' -f $_.Exception.Message.Split("`n")[0])
    } finally {
        if ($null -ne $proc -and -not $KeepRunning -and -not $proc.HasExited) {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        }
    }

    [void]$results.Add($row)
}

# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '八服务健康巡检' -ForegroundColor Cyan
Write-Host ('工作区：{0}' -f (Split-Path -Leaf $repoRoot)) -ForegroundColor DarkGray
Write-Host ''

foreach ($r in $results) {
    $color = 'Yellow'
    if ($r.Status -eq 'PASS') { $color = 'Green' }
    elseif ($r.Status -ne '未实现') { $color = 'Red' }
    Write-Host ('[{0,-9}] {1,-10} :{2}  health={3,-8} ready={4,-10} version={5}' -f `
        $r.Status, $r.Service, $r.Port, $r.Health, $r.Ready, $r.Version) -ForegroundColor $color
}

$pass = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$fail = $results.Count - $pass

Write-Host ''
Write-Host ('结果：通过 {0} / 未通过 {1}' -f $pass, $fail) -ForegroundColor Cyan
if ($fail -gt 0) {
    Write-Host '       未实现的服务不算通过——S2 需要六个服务壳全部可构建、可启动。' -ForegroundColor DarkGray
}

if ($pass -eq $results.Count -and $results.Count -gt 0) { exit 0 }
exit 1
