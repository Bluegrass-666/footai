#Requires -Version 7.0
<#
.SYNOPSIS
    RT3 场景：旧控制版本、续接三态与结束/删除关闭。

.DESCRIPTION
    rt3  V7 旧控制版本写入返回 409；断线后按游标续接，补发缺口并 resume_ok；
         V8 游标超出窗口返回 RESUME_SNAPSHOT_REQUIRED；
         V11 结束后连接收到 SESSION_ENDED 并关闭；
         V12 删除后连接关闭。

    自己启动 facts(18681)、gateway(18680)、realtime(18683)。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

Initialize-ScheduleScenario
Clear-FixtureDependents
Reset-FixtureData
Build-Facts

$fixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $fixture
Check '赛程 fixture 就绪' ($code -eq 0) ('exit=' + $code)
$matchId = Get-MatchID 'match-demo-001'
if ([string]::IsNullOrWhiteSpace($matchId)) { Check '演练场次存在' $false; exit 1 }

$sessionId = 'ws_rt3_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$session2 = 'ws_rt3b_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$factsBase = 'http://127.0.0.1:18681'
$gatewayBase = 'http://127.0.0.1:18680'
$realtimeBase = 'http://127.0.0.1:18683'
$wsBase = 'ws://127.0.0.1:18683'

New-Item -ItemType Directory -Force -Path $script:BinRoot | Out-Null
Push-Location $script:RepoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'realtime'; pkg = './services/realtime/cmd/realtime' })) {
        & go build -o (Join-Path $script:BinRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { throw ('构建 {0} 失败' -f $svc.name) }
    }
} finally { Pop-Location }

function Wait-Healthy {
    param([string]$Base, [string]$Name)
    for ($i = 0; $i -lt 80; $i++) {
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
    $p = Start-Process -FilePath (Join-Path $script:BinRoot ($Name + '.exe')) -PassThru -WindowStyle Hidden
    Wait-Healthy -Base $Base -Name $Name
    return $p
}

function Stop-Svc { param($Proc) if ($null -ne $Proc -and -not $Proc.HasExited) { Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 300 } }

function Receive-Json {
    param($Conn, [int]$TimeoutSec = 8)
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSec))
    try {
        $buf = New-Object byte[] 32768
        $seg = [ArraySegment[byte]]::new($buf)
        $res = $Conn.Socket.ReceiveAsync($seg, $cts.Token).GetAwaiter().GetResult()
        $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count)
        if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { return $null }
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    } finally {
        $cts.Dispose()
    }
}

function Send-Json {
    param($Conn, [hashtable]$Body)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Compress))
    $seg = [ArraySegment[byte]]::new($bytes)
    $Conn.Socket.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $Conn.Token) | Out-Null
}

function Connect-Rt {
    param([string]$Sid = $sessionId)
    $ticketResp = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $Sid }
    $socket = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.SetRequestHeader('X-Realtime-Ticket', $ticketResp.Json.ticket)
    $token = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(10))
    $socket.ConnectAsync([Uri]($wsBase + '/v1/connect'), $token.Token).GetAwaiter().GetResult()
    $conn = [pscustomobject]@{ Socket = $socket; Token = $token.Token }
    $null = Receive-Json -Conn $conn
    return $conn
}

Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,false,now()+interval '2 hours',now(),'balanced') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null
Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,false,now()+interval '2 hours',now(),'balanced') on conflict (session_id) do nothing" -f $session2, $matchId) | Out-Null

$procs = @()
$sockets = @()
try {
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18681' }
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{
        GATEWAY_ADDR      = '127.0.0.1:18680'
        FACTS_BASE_URL    = $factsBase
        FEATURE_REALTIME  = 'true'
        REALTIME_BASE_URL = $wsBase
    }
    $procs += Start-Svc -Name 'realtime' -Base $realtimeBase -EnvVars @{
        REALTIME_ADDR    = '127.0.0.1:18683'
        FEATURE_REALTIME = 'true'
        GATEWAY_BASE_URL = $gatewayBase
    }

    # V7：旧控制版本写入被拒。
    $sess = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}' -f $sessionId) -Headers @{ 'X-Watch-Session' = $sessionId }
    $staleVersion = [int]$sess.Json.control_version + 5
    $stale = Invoke-Api -Base $gatewayBase -Method PATCH -Path ('/v1/watch-sessions/{0}/controls' -f $sessionId) `
        -Body @{ quiet = $true; expected_version = $staleVersion } -Headers @{ 'X-Watch-Session' = $sessionId }
    Check 'V7 旧控制版本被拒' ($stale.Status -eq 409 -and $stale.Json.code -eq 'version_conflict') `
        ('状态 {0} 码 {1}' -f $stale.Status, $stale.Json.code)

    # 订阅并拿基线。
    $conn = Connect-Rt
    $sockets += $conn
    Send-Json -Conn $conn -Body @{ type = 'subscribe'; request_id = 's1'; watch_session_id = $sessionId; topic = 'watch_session.snapshot_changed' }
    $baseline = Receive-Json -Conn $conn
    $subId = $baseline.subscription_id
    $baseVersion = [int]$baseline.snapshot.snapshot_version
    Send-Json -Conn $conn -Body @{ type = 'snapshot_ack'; subscription_id = $subId; snapshot_version = $baseVersion }

    $v6 = $baseVersion + 1
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', {1}, 'confirmed', 2, 0, {1}, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId, $v6) | Out-Null
    $first = Receive-Json -Conn $conn
    Check '增量序号从 1 开始' ($null -ne $first -and $first.sequence -eq 1) ('seq=' + $first.sequence)

    # 断线：关闭第一条连接，watcher 在 60 秒窗口内继续缓冲。
    $conn.Socket.Dispose()
    Start-Sleep -Seconds 2
    $v7 = $v6 + 1
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', {1}, 'confirmed', 3, 0, {1}, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId, $v7) | Out-Null
    Start-Sleep -Seconds 2

    # 新连接按游标续接：先补发序号 2，再 resume_ok。
    $conn2 = Connect-Rt
    $sockets += $conn2
    Send-Json -Conn $conn2 -Body @{ type = 'resume'; subscription_id = $subId; last_sequence = 1; last_snapshot_version = $v6; control_version = $sess.Json.control_version }
    $replay = Receive-Json -Conn $conn2
    Check '断线缺口被补发' ($null -ne $replay -and $replay.sequence -eq 2) ('seq=' + $replay.sequence)
    $resumed = Receive-Json -Conn $conn2
    Check '续接返回 resume_ok' ($null -ne $resumed -and $resumed.type -eq 'resume_ok') ('type=' + $resumed.type)

    # V8：游标超出窗口。
    Send-Json -Conn $conn2 -Body @{ type = 'resume'; subscription_id = $subId; last_sequence = 999; last_snapshot_version = $v7; control_version = 1 }
    $tooOld = Receive-Json -Conn $conn2
    Check 'V8 游标过期要求快照' ($null -ne $tooOld -and $tooOld.type -eq 'error' -and $tooOld.code -eq 'RESUME_SNAPSHOT_REQUIRED') `
        ('码 ' + $tooOld.code)

    # V11：结束后连接关闭。
    Invoke-Sql ("update app.watch_sessions set state='ended', ended_at=now() where session_id='{0}'" -f $sessionId) | Out-Null
    $ended = Receive-Json -Conn $conn2 -TimeoutSec 10
    Check 'V11 结束发送 SESSION_ENDED' ($null -ne $ended -and $ended.type -eq 'error' -and $ended.code -eq 'SESSION_ENDED') `
        ('码 ' + $ended.code)
    $closedAfterEnd = Receive-Json -Conn $conn2 -TimeoutSec 3
    Check 'V11 结束后连接关闭' ($null -eq $closedAfterEnd) '仍可继续读取'

    # V12：删除后连接关闭（第二个会话）。
    $conn3 = Connect-Rt -Sid $session2
    $sockets += $conn3
    Send-Json -Conn $conn3 -Body @{ type = 'subscribe'; request_id = 's2'; watch_session_id = $session2; topic = 'watch_session.snapshot_changed' }
    $baseline2 = Receive-Json -Conn $conn3
    Send-Json -Conn $conn3 -Body @{ type = 'snapshot_ack'; subscription_id = $baseline2.subscription_id; snapshot_version = $v7 }
    Invoke-Sql ("update app.watch_sessions set state='deleted', ended_at=now() where session_id='{0}'" -f $session2) | Out-Null
    $deleted = Receive-Json -Conn $conn3 -TimeoutSec 10
    Check 'V12 删除发送 SESSION_ENDED' ($null -ne $deleted -and $deleted.type -eq 'error' -and $deleted.code -eq 'SESSION_ENDED') `
        ('码 ' + $deleted.code)
    $closedAfterDelete = Receive-Json -Conn $conn3 -TimeoutSec 3
    Check 'V12 删除后连接关闭' ($null -eq $closedAfterDelete) '仍可继续读取'
} finally {
    foreach ($s in $sockets) { try { $s.Socket.Dispose() } catch { } }
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    foreach ($sid in @($sessionId, $session2)) {
        try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sid) | Out-Null } catch { }
    }
    Remove-Item Env:FEATURE_REALTIME -ErrorAction SilentlyContinue
    Remove-Item Env:REALTIME_BASE_URL -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'rt3' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
