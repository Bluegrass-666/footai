#Requires -Version 7.0
<#
.SYNOPSIS
    D4 场景验收：用户观察只服务本场，绝不改变公共快照。

.DESCRIPTION
    验证 45 号施工设计 D4 的关键结果：
      1. 提交"进球了"前后，公共快照的状态、版本与比分完全不变
      2. 观察只对同一会话可见；其它会话读取返回 404
      3. 共享显示下观察被服务端拒绝
      4. 结束后不能再提交；超长内容被拒
      5. 公开接口（比赛列表、快照）不出现观察原文

    只使用 demo-001 与测试字符串。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gwPort = 18083
$factsPort = 18084
$gwBase = "http://127.0.0.1:$gwPort"
$factsBase = "http://127.0.0.1:$factsPort"

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2 }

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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0008'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0008；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'gateway.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 gateway 失败' -ForegroundColor Red; exit 2 }
    & go build -o (Join-Path $binRoot 'facts.exe') './services/facts/cmd/facts'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 facts 失败' -ForegroundColor Red; exit 2 }
} finally { Pop-Location }

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

function Invoke-Api {
    param([string]$Method, [string]$Uri, [object]$Body, [hashtable]$Headers = @{})
    $params = @{ Uri = $Uri; Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 10; Headers = $Headers }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress -Depth 5)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content }
}

function Wait-Healthy {
    param([string]$Uri)
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri $Uri -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return $true }
        } catch { }
    }
    return $false
}

$oldGw = $env:GATEWAY_ADDR
$oldFacts = $env:FACTS_ADDR
$gw = $null; $facts = $null
$created = New-Object System.Collections.ArrayList
try {
    # 夹具自重置：demo-001 可能被上一次运行推到 confirmed，先恢复到等待态。
    Reset-DemoMatchToWaiting
    $env:FACTS_ADDR = "127.0.0.1:$factsPort"
    $facts = Start-Process -FilePath (Join-Path $binRoot 'facts.exe') -PassThru -WindowStyle Hidden
    $env:GATEWAY_ADDR = "127.0.0.1:$gwPort"
    $gw = Start-Process -FilePath (Join-Path $binRoot 'gateway.exe') -PassThru -WindowStyle Hidden
    if (-not (Wait-Healthy "$factsBase/healthz") -or -not (Wait-Healthy "$gwBase/healthz")) {
        Write-Host '[FAIL] 服务未就绪' -ForegroundColor Red; exit 2
    }

    $r = Invoke-Api 'POST' "$gwBase/v1/watch-sessions" @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if ($sid) { [void]$created.Add($sid) }
    $hdr = @{ 'X-Watch-Session' = $sid }

    $before = Invoke-Api 'GET' "$factsBase/v1/matches/demo-001/snapshot" $null
    Check '快照初始为等待且无比分' ($before.Status -eq 200 -and $before.Json.state -eq 'waiting' -and $null -eq $before.Json.score_home) ("state=" + $before.Json.state)

    $r = Invoke-Api 'POST' "$gwBase/v1/watch-sessions/$sid/observations" @{ content = '进球了，主队进了' } $hdr
    Check '提交观察返回 201' ($r.Status -eq 201 -and $r.Json.handling_state -eq 'received') ("status=" + $r.Status)

    $after = Invoke-Api 'GET' "$factsBase/v1/matches/demo-001/snapshot" $null
    Check '观察不改变快照状态/版本/比分' (
        $after.Status -eq 200 -and
        $after.Json.state -eq $before.Json.state -and
        $after.Json.version -eq $before.Json.version -and
        $after.Json.score_home -eq $before.Json.score_home -and
        $after.Json.score_away -eq $before.Json.score_away
    ) ("state=" + $after.Json.state + " v=" + $after.Json.version)

    $r = Invoke-Api 'GET' "$gwBase/v1/watch-sessions/$sid/observations" $null $hdr
    Check '同一会话可回看观察' ($r.Status -eq 200 -and @($r.Json.observations).Count -eq 1)

    $r = Invoke-Api 'POST' "$gwBase/v1/watch-sessions" @{ match_id = 'demo-001'; mode = 'quiet' }
    $otherSid = $r.Json.session_id
    if ($otherSid) { [void]$created.Add($otherSid) }
    $r = Invoke-Api 'GET' "$gwBase/v1/watch-sessions/$sid/observations" $null @{ 'X-Watch-Session' = $otherSid }
    Check '其它会话读不到本场观察' ($r.Status -eq 404)

    $r = Invoke-Api 'PATCH' "$gwBase/v1/watch-sessions/$sid/environment" @{ display_mode = 'shared' } $hdr
    $r = Invoke-Api 'GET' "$gwBase/v1/watch-sessions/$sid/observations" $null $hdr
    Check '共享显示下观察被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'unauthorized_scope')
    $r = Invoke-Api 'POST' "$gwBase/v1/watch-sessions/$sid/observations" @{ content = '共享屏输入' } $hdr
    Check '共享显示下不能提交观察' ($r.Status -eq 403)
    $r = Invoke-Api 'PATCH' "$gwBase/v1/watch-sessions/$sid/environment" @{ display_mode = 'personal' } $hdr
    Check '切回个人显示' ($r.Status -eq 200)

    $tooLong = 'x' * 501
    $r = Invoke-Api 'POST' "$gwBase/v1/watch-sessions/$sid/observations" @{ content = $tooLong } $hdr
    Check '超长观察被拒' ($r.Status -eq 400 -and $r.Json.code -eq 'content_invalid')

    $r = Invoke-Api 'POST' "$gwBase/v1/watch-sessions/$sid/end" $null $hdr
    $r = Invoke-Api 'POST' "$gwBase/v1/watch-sessions/$sid/observations" @{ content = '结束后输入' } $hdr
    Check '结束后不能再提交观察' ($r.Status -eq 409 -and $r.Json.code -eq 'session_ended')

    $list = Invoke-Api 'GET' "$factsBase/v1/matches" $null
    $snap = Invoke-Api 'GET' "$factsBase/v1/matches/demo-001/snapshot" $null
    $leak = ($list.Raw -match '进球了') -or ($snap.Raw -match '进球了')
    Check '公开接口不出现观察原文' (-not $leak)

    $count = Invoke-Sql ("select count(*) from app.user_observations where session_id = '$sid'")
    Check '观察仅存于本场观察表' ($count -eq '1') ("rows=" + $count)
} finally {
    foreach ($p in @($gw, $facts)) {
        if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; $p.WaitForExit(3000) | Out-Null }
    }
    if ($null -eq $oldGw) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldGw }
    if ($null -eq $oldFacts) { Remove-Item Env:FACTS_ADDR -ErrorAction SilentlyContinue } else { $env:FACTS_ADDR = $oldFacts }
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
    if (-not [System.IO.Path]::IsPathRooted($reportFull)) { $reportFull = Join-Path $repoRoot ($reportFull -replace '/', '\') }
    $dir = Split-Path -Parent $reportFull
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $payload = [pscustomobject]@{
        scenario = 'observation-isolation'; stage = 'D4'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
