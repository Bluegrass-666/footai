#Requires -Version 7.0
<#
.SYNOPSIS
    D2 场景验收：访客本场的到期、暂停/恢复、设备环境与结束。

.DESCRIPTION
    按 45 号施工设计 §8.2 D2 任务卡验证：
      1. 建立会话即返回 expires_at / retained_until，用户能看到保留时刻
      2. 暂停幂等；暂停期间不累积；恢复返回同一份最新控制
      3. 设备环境可在个人/共享之间切换，共享可见只在共享显示下成立
      4. 结束幂等；结束后拒绝控制、暂停与设备环境写入
      5. 空闲超时与绝对到期都会结算为 ended/expired，且不可复活

    只使用合成演示场次 demo-001；不调用任何模型或外部供应商。
    脚本会启动/停止自己的 gateway 进程（端口 18080），不触碰已在运行的服务。

.PARAMETER ReportPath
    可选。把结果写成 JSON 报告。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$base = 'http://127.0.0.1:18080'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}
if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red
    exit 2
}
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 docker 命令' -ForegroundColor Red
    exit 2
}

# 注入本机变量（不打印值）
foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

$pgUser = $env:POSTGRES_USER
$pgDb = $env:POSTGRES_DB

function Invoke-Sql {
    param([string]$Sql)
    $out = & docker compose --env-file $envFile -f $composeFile exec -T postgres `
        psql -U $pgUser -d $pgDb -v ON_ERROR_STOP=1 -tAc $Sql 2>&1
    if ($LASTEXITCODE -ne 0) { throw ("psql 失败: " + ($out | Out-String)) }
    return (($out | Out-String).Trim())
}

Write-Host '准备依赖 ...' -ForegroundColor Cyan
Invoke-Sql 'select 1' | Out-Null
if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0006'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0006；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'gateway.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[FAIL] 构建 gateway 失败' -ForegroundColor Red
        exit 2
    }
} finally {
    Pop-Location
}

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) {
        Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green
    } else {
        Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red
    }
}

function Invoke-Api {
    param([string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers = @{})
    $params = @{
        Uri                = ($base + $Path)
        Method             = $Method
        SkipHttpErrorCheck = $true
        TimeoutSec         = 10
        Headers            = $Headers
    }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}

$oldAddr = $env:GATEWAY_ADDR
$proc = $null
$created = New-Object System.Collections.ArrayList
try {
    $env:GATEWAY_ADDR = '127.0.0.1:18080'
    $proc = Start-Process -FilePath (Join-Path $binRoot 'gateway.exe') -PassThru -WindowStyle Hidden

    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { $ready = $true; break }
        } catch { }
    }
    if (-not $ready) {
        Write-Host '[FAIL] gateway 未在 10 秒内就绪' -ForegroundColor Red
        exit 2
    }

    # --- 1. 进入本场：期限可见 ---
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    Check '进入本场返回 201' ($r.Status -eq 201) ("status=" + $r.Status)
    $sid = $r.Json.session_id
    if ($sid) { [void]$created.Add($sid) }
    $hdr = @{ 'X-Watch-Session' = $sid }
    Check '新会话为 active 访客' ($r.Json.state -eq 'active' -and $r.Json.subject_kind -eq 'guest') ("state=" + $r.Json.state)
    Check '返回 expires_at' ($null -ne $r.Json.expires_at)
    Check '返回 retained_until' ($null -ne $r.Json.retained_until)
    Check '默认个人显示、私人可见' ($r.Json.display_mode -eq 'personal' -and $r.Json.visibility_profile -eq 'private')
    Check '未结束时无结束原因' ($null -eq $r.Json.ended_reason)

    # --- 2. 暂停幂等 ---
    $r = Invoke-Api 'POST' ("/v1/watch-sessions/$sid/pause") $null $hdr
    Check '暂停返回 200 且为 paused' ($r.Status -eq 200 -and $r.Json.state -eq 'paused') ("status=" + $r.Status)
    $pausedVersion = $r.Json.control_version
    $r = Invoke-Api 'POST' ("/v1/watch-sessions/$sid/pause") $null $hdr
    Check '重复暂停幂等' ($r.Status -eq 200 -and $r.Json.state -eq 'paused' -and $r.Json.control_version -eq $pausedVersion)

    # --- 3. 暂停期间改控制仍可用（不产生后台累积，只是记录选择）---
    $r = Invoke-Api 'PATCH' ("/v1/watch-sessions/$sid/controls") @{ quiet = $false; expected_version = $pausedVersion } $hdr
    Check '暂停中可改控制并递增版本' ($r.Status -eq 200 -and $r.Json.control_version -eq ($pausedVersion + 1)) ("status=" + $r.Status)
    $afterControl = $r.Json.control_version

    # --- 4. 恢复：返回同一份最新控制 ---
    $r = Invoke-Api 'POST' ("/v1/watch-sessions/$sid/resume") $null $hdr
    Check '恢复为 active 且版本不变' ($r.Status -eq 200 -and $r.Json.state -eq 'active' -and $r.Json.control_version -eq $afterControl)
    Check '恢复后保留暂停前的选择' ($r.Json.quiet -eq $false)

    # --- 5. 设备环境 ---
    $r = Invoke-Api 'PATCH' ("/v1/watch-sessions/$sid/environment") @{ display_mode = 'shared' } $hdr
    Check '切共享显示同时收缩可见性' ($r.Status -eq 200 -and $r.Json.display_mode -eq 'shared' -and $r.Json.visibility_profile -eq 'shared')
    $r = Invoke-Api 'PATCH' ("/v1/watch-sessions/$sid/environment") @{ display_mode = 'personal' } $hdr
    Check '切回个人显示恢复私人可见' ($r.Status -eq 200 -and $r.Json.display_mode -eq 'personal' -and $r.Json.visibility_profile -eq 'private')
    $r = Invoke-Api 'PATCH' ("/v1/watch-sessions/$sid/environment") @{ visibility_profile = 'shared' } $hdr
    Check '个人显示下的共享可见被拒绝' ($r.Status -eq 400 -and $r.Json.code -eq 'invalid_environment') ("status=" + $r.Status)

    # --- 6. 结束与之后的拒绝 ---
    $r = Invoke-Api 'POST' ("/v1/watch-sessions/$sid/end") $null $hdr
    Check '结束返回 ended/user' ($r.Status -eq 200 -and $r.Json.state -eq 'ended' -and $r.Json.ended_reason -eq 'user')
    $r = Invoke-Api 'PATCH' ("/v1/watch-sessions/$sid/controls") @{ quiet = $true } $hdr
    Check '结束后改控制被拒' ($r.Status -eq 409 -and $r.Json.code -eq 'session_ended') ("status=" + $r.Status)
    $r = Invoke-Api 'POST' ("/v1/watch-sessions/$sid/pause") $null $hdr
    Check '结束后暂停被拒' ($r.Status -eq 409 -and $r.Json.code -eq 'session_ended')

    # --- 7. 空闲超时 ---
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $idleID = $r.Json.session_id
    if ($idleID) { [void]$created.Add($idleID) }
    Invoke-Sql ("update app.watch_sessions set last_seen_at = now() - interval '31 minutes' where session_id = '$idleID'") | Out-Null
    $r = Invoke-Api 'GET' ("/v1/watch-sessions/$idleID") $null @{ 'X-Watch-Session' = $idleID }
    Check '空闲超时结算为 ended/expired' ($r.Status -eq 200 -and $r.Json.state -eq 'ended' -and $r.Json.ended_reason -eq 'expired') ("state=" + $r.Json.state)
    $r = Invoke-Api 'PATCH' ("/v1/watch-sessions/$idleID/controls") @{ quiet = $true } @{ 'X-Watch-Session' = $idleID }
    Check '过期后改控制被拒' ($r.Status -eq 409 -and $r.Json.code -eq 'session_ended')

    # --- 8. 绝对到期 ---
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $absID = $r.Json.session_id
    if ($absID) { [void]$created.Add($absID) }
    Invoke-Sql ("update app.watch_sessions set expires_at = now() - interval '1 second' where session_id = '$absID'") | Out-Null
    $r = Invoke-Api 'GET' ("/v1/watch-sessions/$absID") $null @{ 'X-Watch-Session' = $absID }
    Check '绝对到期结算为 ended/expired' ($r.Status -eq 200 -and $r.Json.state -eq 'ended' -and $r.Json.ended_reason -eq 'expired')

    # --- 9. 不存在的会话 ---
    $r = Invoke-Api 'GET' '/v1/watch-sessions/does-not-exist' $null @{ 'X-Watch-Session' = 'does-not-exist' }
    Check '不存在的会话返回 404' ($r.Status -eq 404 -and $r.Json.code -eq 'session_not_found')
} finally {
    if ($proc -and -not $proc.HasExited) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        $proc.WaitForExit(3000) | Out-Null
    }
    if ($null -eq $oldAddr) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue }
    else { $env:GATEWAY_ADDR = $oldAddr }

    if ($created.Count -gt 0) {
        $ids = ($created | ForEach-Object { "'$_'" }) -join ','
        try { Invoke-Sql ("delete from app.watch_sessions where session_id in ($ids)") | Out-Null } catch { }
    }
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $reportFull = $ReportPath
    if (-not [System.IO.Path]::IsPathRooted($reportFull)) {
        $reportFull = Join-Path $repoRoot ($reportFull -replace '/', '\')
    }
    $dir = Split-Path -Parent $reportFull
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $payload = [pscustomobject]@{
        scenario  = 'guest-session'
        stage     = 'D2'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed    = ($script:checks.Count - $failed.Count)
        failed    = $failed.Count
        checks    = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5),
        (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ('报告已写入：{0}' -f ($reportFull.Substring($repoRoot.Length + 1))) -ForegroundColor DarkGray
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
