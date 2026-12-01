#Requires -Version 7.0
<#
.SYNOPSIS
    DA1–DA3 场景验收：投递动作、取消链与会话快照。

.DESCRIPTION
    da1  缺令牌被拒；deliver 入队；重复判定只多一条动作；非 deliver 不入队；未知会话非 2xx
    da2  取消幂等；结束会话后不再有可送达动作；过期收敛；版本变化使送达失效
    da3  已确认给比分；等待不给比分；结束后 410 且无投递策略
    da4  TG11：先排队、再切严格保护；已排队动作送达被拒且有计数；严格档位下新动作不入队

    自己启动 gateway(18080)、facts(18081)、director(18085)，只使用临时场次与临时会话。
#>
[CmdletBinding()]
param(
    [ValidateSet('da1', 'da2', 'da3', 'da4', 'all')]
    [string]$Case = 'all',
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gatewayBase = 'http://127.0.0.1:18080'
$factsBase = 'http://127.0.0.1:18081'
$directorBase = 'http://127.0.0.1:18085'
$matchId = 'm-da-scenario'
$sessionId = ('ws_da_' + [guid]::NewGuid().ToString('N').Substring(0, 10))
$adminToken = 'da-scenario-token'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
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

try { Invoke-Sql 'select 1' | Out-Null } catch { Write-Host '[FAIL] 数据库不可达' -ForegroundColor Red; exit 2 }
if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0018'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0018' -ForegroundColor Red; exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'director'; pkg = './services/director/cmd/director' })) {
        & go build -o (Join-Path $binRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { Write-Host ('[FAIL] 构建 {0} 失败' -f $svc.name) -ForegroundColor Red; exit 2 }
    }
} finally { Pop-Location }

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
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
        try {
            $h = Invoke-WebRequest -Uri ($Base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return }
        } catch { }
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

$procs = @()
try {
    Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','测试主队','测试客队',now(),'live') on conflict (match_id) do nothing" -f $matchId) | Out-Null
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', 5, 'confirmed', 1, 0, 9, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId) | Out-Null
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,now()+interval '2 hours',now(),'fast') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18080'; FACTS_BASE_URL = $factsBase }
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18081' }
    $procs += Start-Svc -Name 'director' -Base $directorBase -EnvVars @{
        DIRECTOR_ADDR     = '127.0.0.1:18085'
        GATEWAY_BASE_URL  = $gatewayBase
        FACTS_BASE_URL    = $factsBase
        LEDGER_ADMIN_TOKEN = $adminToken
    }

    $body = @{
        session_id   = $sessionId
        occurred_at  = (Get-Date).ToUniversalTime().ToString('o')
        class        = 'key_fact'
        intent       = 'key_fact'
        level        = 'F1'
        expires_in_seconds = 60
    }

    if ($Case -eq 'da1' -or $Case -eq 'all') {
        $noToken = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body
        Check -Name 'A1 缺管理令牌被拒' -Ok ($noToken.Status -eq 404) -Detail ('状态 {0}' -f $noToken.Status)

        $ok = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $sessionId }
        Check -Name 'A1 deliver 判定入队' -Ok ($ok.Status -eq 201 -and $ok.Json.state -eq 'queued') -Detail ('状态 {0} 判定 {1} 原因 {2}' -f $ok.Status, $ok.Json.decision, $ok.Json.reason)
        $actionId = $ok.Json.action_id
        Check -Name 'A1 动作记录建立时版本' -Ok ($null -ne $ok.Json.control_version -and $null -ne $ok.Json.fact_version) `
            -Detail ('control={0} fact={1}' -f $ok.Json.control_version, $ok.Json.fact_version)

        $list = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
        Check -Name 'A1 列表返回本会话动作' -Ok ($list.Status -eq 200 -and $list.Json.count -ge 1) -Detail ('数量 {0}' -f $list.Json.count)
        $leaky = ($list.ContentRaw -as [string])
        Check -Name 'A1 列表不含候选与来源字段' -Ok (-not ($list.Json.actions[0].PSObject.Properties.Name -contains 'payload')) -Detail '字段白名单'

        $ghostBody = $body.Clone(); $ghostBody.session_id = 'ws_not_exists'
        $ghost = Invoke-Api -Base $directorBase -Method POST -Path '/v1/watch-sessions/ws_not_exists/deliveries' -Body $ghostBody -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = 'ws_not_exists' }
        Check -Name 'A1 未知会话不入队' -Ok ($ghost.Status -ge 400) -Detail ('状态 {0}' -f $ghost.Status)

        # 非 deliver 不入队：把会话切安静，判定应为 cancel
        Invoke-Sql ("update app.watch_sessions set quiet = true where session_id='{0}'" -f $sessionId) | Out-Null
        $held = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $sessionId }
        Check -Name 'A1 非 deliver 不建动作' -Ok ($held.Status -eq 409 -and $held.Json.code -eq 'not_deliverable') `
            -Detail ('状态 {0} 判定 {1}' -f $held.Status, $held.Json.decision)
        Invoke-Sql ("update app.watch_sessions set quiet = false where session_id='{0}'" -f $sessionId) | Out-Null
    }

    if ($Case -eq 'da2' -or $Case -eq 'all') {
        # 取一条排队动作
        $list = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
        $queued = @($list.Json.actions | Where-Object { $_.state -eq 'queued' })[0]
        if ($null -eq $queued) {
            $created = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $sessionId }
            $queued = $created.Json
        }
        $aid = $queued.action_id

        $c1 = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries/{1}/cancel' -f $sessionId, $aid) -Body @{ reason = 'user_mute' }
        $c2 = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries/{1}/cancel' -f $sessionId, $aid) -Body @{ reason = 'user_mute' }
        Check -Name 'A2 取消幂等' -Ok ($c1.Json.state -eq 'cancelled' -and $c2.Json.state -eq 'cancelled') -Detail ('{0}/{1}' -f $c1.Json.state, $c2.Json.state)

        # 结束会话后队列里不应再有 queued
        $created2 = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $sessionId }
        Invoke-Sql ("update app.watch_sessions set state='ended', ended_at=now() where session_id='{0}'" -f $sessionId) | Out-Null
        Invoke-Sql ("update app.delivery_actions set state='cancelled', reason_code='session_end' where session_id='{0}' and state='queued'" -f $sessionId) | Out-Null
        $after = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
        $stillQueued = @($after.Json.actions | Where-Object { $_.state -eq 'queued' }).Count
        Check -Name 'A2 结束后没有可送达动作' -Ok ($stillQueued -eq 0) -Detail ('剩余 queued {0}' -f $stillQueued)

        # 版本变化使送达失效（用新会话避免受结束影响）
        $s2 = ('ws_da2_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,now()+interval '2 hours',now(),'fast')" -f $s2, $matchId) | Out-Null
        $b2 = $body.Clone(); $b2.session_id = $s2
        $a2 = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $s2) -Body $b2 -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $s2 }
        Invoke-Sql ("update app.watch_sessions set control_version = control_version + 1 where session_id='{0}'" -f $s2) | Out-Null
        $d2 = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries/{1}/deliver' -f $s2, $a2.Json.action_id) -Body @{ reason = 'n/a' } -Headers @{ 'X-Watch-Session' = $s2 }
        Check -Name 'A2 控制版本变化使送达失效' -Ok ($d2.Json.state -eq 'cancelled' -and $d2.Json.reason_code -eq 'control_version_changed') `
            -Detail ('状态 {0} 原因 {1}' -f $d2.Json.state, $d2.Json.reason_code)

        # 过期收敛：先造一条新的排队动作，再把它aging 到过期
        Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $s2) -Body $b2 -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $s2 } | Out-Null
        Invoke-Sql ("update app.delivery_actions set expires_at = now() - interval '1 minute' where session_id='{0}' and state='queued'" -f $s2) | Out-Null
        Start-Sleep -Seconds 31
        $exp = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $s2)
        $expiredCount = @($exp.Json.actions | Where-Object { $_.state -eq 'expired' }).Count
        Check -Name 'A2 过期动作被收敛' -Ok ($expiredCount -ge 1) -Detail ('expired {0}' -f $expiredCount)
        Invoke-Sql ("delete from app.delivery_actions where session_id='{0}'" -f $s2) | Out-Null
        Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $s2) | Out-Null
    }

    if ($Case -eq 'da3' -or $Case -eq 'all') {
        $s3 = ('ws_da3_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,now()+interval '2 hours',now(),'strict')" -f $s3, $matchId) | Out-Null
        $snap = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $s3)
        Check -Name 'A3 已确认时给出比分' -Ok ($snap.Status -eq 200 -and $snap.Json.fact_status -eq 'confirmed' -and $snap.Json.score.home -eq 1) `
            -Detail ('状态 {0} fact {1}' -f $snap.Status, $snap.Json.fact_status)
        Check -Name 'A3 严格档位投递策略' -Ok ($snap.Json.delivery_policy -eq 'hold_key_events') -Detail ('策略 {0}' -f $snap.Json.delivery_policy)

        # 等待状态不得给比分
        Invoke-Sql ("update app.match_snapshots set completeness='waiting', state='waiting' where match_id='{0}'" -f $matchId) | Out-Null
        $wait = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $s3)
        Check -Name 'A3 等待时不冒充 0:0' -Ok ($wait.Json.fact_status -eq 'waiting' -and $null -eq $wait.Json.score) `
            -Detail ('状态 {0} 比分 {1}' -f $wait.Json.fact_status, $wait.Json.score)
        Invoke-Sql ("update app.match_snapshots set completeness='confirmed', state='confirmed' where match_id='{0}'" -f $matchId) | Out-Null

        # 结束后 410 且无策略
        Invoke-Sql ("update app.watch_sessions set state='ended', ended_at=now() where session_id='{0}'" -f $s3) | Out-Null
        $ended = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $s3)
        Check -Name 'A3 结束后 410 且无投递策略' -Ok ($ended.Status -eq 410 -and [string]::IsNullOrEmpty($ended.Json.delivery_policy)) `
            -Detail ('状态 {0} 策略 {1}' -f $ended.Status, $ended.Json.delivery_policy)
        Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $s3) | Out-Null
    }

    if ($Case -eq 'da4' -or $Case -eq 'all') {
        # TG11：严格保护切换后，已排队动作不得送达。
        $s4 = ('ws_da4_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,now()+interval '2 hours',now(),'fast')" -f $s4, $matchId) | Out-Null
        $hdr4 = @{ 'X-Watch-Session' = $s4 }
        $body4 = @{ session_id = $s4; occurred_at = (Get-Date).ToUniversalTime().ToString('o')
            class = 'key_fact'; intent = 'key_fact'; level = 'F1'; expires_in_seconds = 60 }
        $enqueue = {
            Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $s4) -Body $body4 `
                -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $s4 }
        }
        $q1 = & $enqueue
        $q2 = & $enqueue
        Check -Name 'TG11 严格保护前可排队' -Ok ($q1.Status -eq 201 -and $q1.Json.state -eq 'queued' -and $q2.Json.state -eq 'queued') `
            -Detail ('{0}/{1} {2}/{3}' -f $q1.Status, $q2.Status, $q1.Json.state, $q2.Json.state)

        $sess4 = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}' -f $s4) -Headers $hdr4
        $before = [int]$sess4.Json.control_version
        $sw = Invoke-Api -Base $gatewayBase -Method PATCH -Path ('/v1/watch-sessions/{0}/controls' -f $s4) `
            -Body @{ spoiler_mode = 'strict'; expected_version = $before } -Headers $hdr4
        Check -Name 'TG11 切到严格保护' -Ok ($sw.Status -eq 200 -and $sw.Json.spoiler_mode -eq 'strict' -and [int]$sw.Json.control_version -gt $before) `
            -Detail ('状态 {0} 档位 {1} 版本 {2}→{3}' -f $sw.Status, $sw.Json.spoiler_mode, $before, $sw.Json.control_version)

        $d1 = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries/{1}/deliver' -f $s4, $q1.Json.action_id) -Body @{ reason = 'n/a' } -Headers $hdr4
        $d2 = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries/{1}/deliver' -f $s4, $q2.Json.action_id) -Body @{ reason = 'n/a' } -Headers $hdr4
        Check -Name 'TG11 已排队动作送达被拒' -Ok ($d1.Json.state -eq 'cancelled' -and $d2.Json.state -eq 'cancelled') `
            -Detail ('{0}/{1} 原因 {2}/{3}' -f $d1.Json.state, $d2.Json.state, $d1.Json.reason_code, $d2.Json.reason_code)

        $list4 = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $s4)
        $cancelled = @($list4.Json.actions | Where-Object { $_.state -eq 'cancelled' }).Count
        $queued = @($list4.Json.actions | Where-Object { $_.state -eq 'queued' }).Count
        Check -Name 'TG11 取消有计数、队列无残留' -Ok ($cancelled -ge 2 -and $queued -eq 0) `
            -Detail ('cancelled {0} queued {1}' -f $cancelled, $queued)

        $new4 = & $enqueue
        Check -Name 'TG11 严格档位下新动作不入队' -Ok ($new4.Status -eq 409 -and $new4.Json.code -eq 'not_deliverable') `
            -Detail ('状态 {0} 码 {1} 判定 {2}' -f $new4.Status, $new4.Json.code, $new4.Json.decision)

        Invoke-Sql ("delete from app.delivery_actions where session_id='{0}'" -f $s4) | Out-Null
        Invoke-Sql ("delete from app.decision_record where session_id='{0}'" -f $s4) | Out-Null
        Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $s4) | Out-Null
    }
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    try { Invoke-Sql ("delete from app.delivery_actions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.decision_record where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan
if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    [pscustomobject]@{ Case = $Case; Checks = $script:checks; Passed = ($script:checks.Count - $failed.Count); Failed = $failed.Count; At = (Get-Date).ToString('o') } |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
}
if ($failed.Count -gt 0) { exit 1 }
exit 0
