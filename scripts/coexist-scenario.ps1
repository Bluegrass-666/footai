#Requires -Version 7.0
<#
.SYNOPSIS
    DA 与 50 号问答链路的共存检查（任务 6.2）。

.DESCRIPTION
    同一会话里同时存在一个已完成的问答回合和一条投递动作，验证：
      · 投递过期清扫只动 delivery_actions，不动 companion_turns；
      · 问答回合取消不改投递动作的终态；
      · 两条链路的读取互不返回对方的数据。

    自起 gateway(18080)、facts(18081)、companion(18082)、director(18085)。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gatewayBase = 'http://127.0.0.1:18080'
$factsBase = 'http://127.0.0.1:18081'
$companionBase = 'http://127.0.0.1:18082'
$directorBase = 'http://127.0.0.1:18085'
$matchId = 'm-da-scenario'
$sessionId = ('ws_co_' + [guid]::NewGuid().ToString('N').Substring(0, 10))
$adminToken = 'da-scenario-token'

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim(); if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('='); if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

function Invoke-Sql {
    param([string]$Sql)
    $out = & docker compose --env-file $envFile -f $composeFile exec -T postgres `
        psql -U $env:POSTGRES_USER -d $env:POSTGRES_DB -v ON_ERROR_STOP=1 -tAc $Sql 2>&1
    if ($LASTEXITCODE -ne 0) { throw ("psql 失败: " + ($out | Out-String)) }
    return (($out | Out-String).Trim())
}

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green } else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}
function Invoke-Api {
    param([string]$Base, [string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers)
    $params = @{ Uri = ($Base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 15 }
    if ($null -ne $Body) { $params['ContentType'] = 'application/json'; $params['Body'] = ($Body | ConvertTo-Json -Compress) }
    if ($null -ne $Headers) { $params['Headers'] = $Headers }
    $resp = Invoke-WebRequest @params
    $json = $null; try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}
function Wait-Healthy {
    param([string]$Base, [string]$Name)
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Milliseconds 250
        try { $h = Invoke-WebRequest -Uri ($Base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck; if ([int]$h.StatusCode -eq 200) { return } } catch { }
    }
    throw ("{0} 未就绪" -f $Name)
}
function Start-Svc {
    param([string]$Name, [hashtable]$EnvVars, [string]$Base)
    foreach ($k in $EnvVars.Keys) { Set-Item -Path ('Env:' + $k) -Value $EnvVars[$k] }
    $p = Start-Process -FilePath (Join-Path $binRoot ($Name + '.exe')) -PassThru -WindowStyle Hidden
    Wait-Healthy -Base $Base -Name $Name
    return $p
}
function Stop-Svc { param($Proc) if ($null -ne $Proc -and -not $Proc.HasExited) { Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 300 } }

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'companion'; pkg = './services/companion/cmd/companion' },
            @{ name = 'director'; pkg = './services/director/cmd/director' })) {
        & go build -o (Join-Path $binRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { Write-Host ('[FAIL] 构建 {0} 失败' -f $svc.name) -ForegroundColor Red; exit 2 }
    }
} finally { Pop-Location }

$procs = @()
try {
    Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','测试主队','测试客队',now(),'live') on conflict (match_id) do nothing" -f $matchId) | Out-Null
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', 5, 'confirmed', 1, 0, 9, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId) | Out-Null
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,now()+interval '2 hours',now(),'fast') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18080'; FACTS_BASE_URL = $factsBase }
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18081' }
    $procs += Start-Svc -Name 'companion' -Base $companionBase -EnvVars @{
        COMPANION_ADDR = '127.0.0.1:18082'; COMPANION_GATEWAY_URL = $gatewayBase
        COMPANION_FACTS_URL = $factsBase; COMPANION_LLM_MODE = 'stub'
    }
    $procs += Start-Svc -Name 'director' -Base $directorBase -EnvVars @{
        DIRECTOR_ADDR = '127.0.0.1:18085'; GATEWAY_BASE_URL = $gatewayBase
        FACTS_BASE_URL = $factsBase; LEDGER_ADMIN_TOKEN = $adminToken
    }

    # 1) 先跑一次问答
    $turn = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
        -Body @{ session_id = $sessionId; origin = 'user_text'; text = '现在比分多少' } `
        -Headers @{ 'Idempotency-Key' = [guid]::NewGuid().ToString() }
    $turnId = $turn.Json.turn_id
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 200
        $state = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/{0}' -f $turnId)
        if ($state.Json.state -in @('presented', 'rejected', 'degraded', 'cancelled')) { break }
    }
    Check -Name 'X1 问答回合到达终态' -Ok ($state.Json.state -eq 'presented') -Detail ('状态 {0}' -f $state.Json.state)

    # 2) 再入队一条投递动作
    $body = @{ session_id = $sessionId; occurred_at = (Get-Date).ToUniversalTime().ToString('o')
        class = 'key_fact'; intent = 'key_fact'; level = 'F1'; expires_in_seconds = 60 }
    $enq = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $sessionId }
    Check -Name 'X2 投递动作已入队' -Ok ($enq.Status -eq 201 -and $enq.Json.state -eq 'queued') -Detail ('状态 {0}' -f $enq.Status)

    # 3) 把动作人为老化，等清扫周期（30 秒）跑一轮
    Invoke-Sql ("update app.delivery_actions set expires_at = now() - interval '1 minute' where session_id='{0}' and state='queued'" -f $sessionId) | Out-Null
    Start-Sleep -Seconds 32

    $after = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/{0}' -f $turnId)
    Check -Name 'X3 清扫不碰问答回合' -Ok ($after.Json.state -eq 'presented' -and $null -eq $after.Json.blocked_reason) `
        -Detail ('状态 {0} 阻断 {1}' -f $after.Json.state, $after.Json.blocked_reason)

    $list = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
    $expired = @($list.Json.actions | Where-Object { $_.state -eq 'expired' }).Count
    Check -Name 'X4 投递动作按预期过期' -Ok ($expired -ge 1) -Detail ('expired {0}' -f $expired)

    # 4) 取消一个问答回合，投递终态不受影响
    $turn2 = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
        -Body @{ session_id = $sessionId; origin = 'user_text'; text = '刚才进了吗' } `
        -Headers @{ 'Idempotency-Key' = [guid]::NewGuid().ToString() }
    Invoke-Api -Base $companionBase -Method POST -Path ('/v1/companion-turns/{0}/cancel' -f $turn2.Json.turn_id) -Body @{ reason = 'user_stop' } | Out-Null
    $q = Invoke-Sql ("select count(*) from app.companion_turns where session_id='{0}' and state='cancelled'" -f $sessionId)
    $d = Invoke-Sql ("select count(*) from app.delivery_actions where session_id='{0}' and state='cancelled'" -f $sessionId)
    Check -Name 'X5 问答取消不改投递终态' -Ok ("$q" -eq '1' -and "$d" -eq '0') -Detail ('问答取消 {0} / 投递取消 {1}' -f $q, $d)

    # 5) 两条链路的读取互不串数据
    $mixed = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
    $hasTurnField = $null -ne $mixed.Json.actions[0].PSObject.Properties['turn_id']
    Check -Name 'X6 投递列表不含问答字段' -Ok (-not $hasTurnField) -Detail '字段隔离'
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    foreach ($t in @('app.companion_turns', 'app.delivery_actions', 'app.decision_record', 'app.watch_sessions')) {
        try { Invoke-Sql ("delete from {0} where session_id='{1}'" -f $t, $sessionId) | Out-Null } catch { }
    }
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan
if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    [pscustomobject]@{ Checks = $script:checks; Passed = ($script:checks.Count - $failed.Count); Failed = $failed.Count; At = (Get-Date).ToString('o') } |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
}
if ($failed.Count -gt 0) { exit 1 }
exit 0
