#Requires -Version 7.0
<#
.SYNOPSIS
    RT2 场景：快照基线、增量信封、确认与控制变化。

.DESCRIPTION
    rt2  V3 订阅先拿快照；ack 后事实版本变化产生序号 1 的增量；
         重复确认不破坏连接；再次变化序号递增；控制版本变化走独立主题。
         缺口与重复消息的客户端判定由 flutter test 覆盖，服务端不制造缺口。

    自己启动 facts(18581)、gateway(18580)、realtime(18583)。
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

$sessionId = 'ws_rt2_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$factsBase = 'http://127.0.0.1:18581'
$gatewayBase = 'http://127.0.0.1:18580'
$realtimeBase = 'http://127.0.0.1:18583'
$wsBase = 'ws://127.0.0.1:18583'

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
    param($Conn, [int]$TimeoutSec = 6)
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSec))
    try {
        $buf = New-Object byte[] 32768
        $seg = [ArraySegment[byte]]::new($buf)
        $res = $Conn.Socket.ReceiveAsync($seg, $cts.Token).GetAwaiter().GetResult()
        $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count)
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
    $null = $Conn.Socket.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $Conn.Token).GetAwaiter().GetResult()
}

Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,false,now()+interval '2 hours',now(),'balanced') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

$procs = @()
$socket = $null
try {
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18581' }
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{
        GATEWAY_ADDR      = '127.0.0.1:18580'
        FACTS_BASE_URL    = $factsBase
        FEATURE_REALTIME  = 'true'
        REALTIME_BASE_URL = $wsBase
    }
    $procs += Start-Svc -Name 'realtime' -Base $realtimeBase -EnvVars @{
        REALTIME_ADDR    = '127.0.0.1:18583'
        FEATURE_REALTIME = 'true'
        GATEWAY_BASE_URL = $gatewayBase
    }

    $ticketResp = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $sessionId }
    $ticket = $ticketResp.Json.ticket
    Check '票据申请成功' ($ticketResp.Status -eq 201) ('状态 ' + $ticketResp.Status)

    $socket = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.SetRequestHeader('X-Realtime-Ticket', $ticket)
    $token = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(10))
    $socket.ConnectAsync([Uri]($wsBase + '/v1/connect'), $token.Token).GetAwaiter().GetResult()
    $conn = [pscustomobject]@{ Socket = $socket; Token = $token.Token }

    $ready = Receive-Json -Conn $conn
    Check '握手就绪' ($ready.type -eq 'connection_ready') ('type=' + $ready.type)

    Send-Json -Conn $conn -Body @{ type = 'subscribe'; request_id = 's1'; watch_session_id = $sessionId; topic = 'watch_session.snapshot_changed' }
    $baseline = Receive-Json -Conn $conn
    Check 'V3 先收到快照基线' ($baseline.type -eq 'snapshot' -and $baseline.snapshot.session_id -eq $sessionId) ('type=' + $baseline.type)
    $subSnap = $baseline.subscription_id
    $baseVersion = [int]$baseline.snapshot.snapshot_version
    Send-Json -Conn $conn -Body @{ type = 'snapshot_ack'; subscription_id = $subSnap; snapshot_version = $baseVersion }

    # 事实版本推进：写入一条更新的比赛快照行，watcher 应在秒级发现。
    $nextVersion = $baseVersion + 1
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', {1}, 'confirmed', 2, 0, {1}, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId, $nextVersion) | Out-Null
    $update = Receive-Json -Conn $conn -TimeoutSec 8
    Check 'V3 确认后收到增量' ($null -ne $update -and $update.sequence -eq 1 -and $update.snapshot_version -eq $nextVersion) `
        ('seq={0} version={1}' -f $update.sequence, $update.snapshot_version)
    Check '增量带最小可显示结果' ($null -ne $update.payload -and $update.payload.score.home -eq 2) `
        ('score=' + $update.payload.score.home)

    # 重复确认不应破坏连接；下一次变化序号继续递增。
    Send-Json -Conn $conn -Body @{ type = 'ack'; subscription_id = $subSnap; highest_contiguous_sequence = 1; snapshot_version = $nextVersion; control_version = 1 }
    Send-Json -Conn $conn -Body @{ type = 'ack'; subscription_id = $subSnap; highest_contiguous_sequence = 1; snapshot_version = $nextVersion; control_version = 1 }
    $nextVersion2 = $nextVersion + 1
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', {1}, 'confirmed', 3, 0, {1}, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId, $nextVersion2) | Out-Null
    $update2 = Receive-Json -Conn $conn -TimeoutSec 8
    Check '重复确认后序号继续递增' ($null -ne $update2 -and $update2.sequence -eq 2) ('seq=' + $update2.sequence)

    # 控制变化走独立主题。
    Send-Json -Conn $conn -Body @{ type = 'subscribe'; request_id = 's2'; watch_session_id = $sessionId; topic = 'watch_session.control_changed' }
    $controlBaseline = Receive-Json -Conn $conn
    Check '控制主题也有基线' ($controlBaseline.type -eq 'snapshot') ('type=' + $controlBaseline.type)
    Send-Json -Conn $conn -Body @{ type = 'snapshot_ack'; subscription_id = $controlBaseline.subscription_id; snapshot_version = $baseVersion }
    Invoke-Sql ("update app.watch_sessions set control_version = control_version + 1 where session_id='{0}'" -f $sessionId) | Out-Null
    $controlEvent = Receive-Json -Conn $conn -TimeoutSec 8
    Check '控制变化走独立主题' ($null -ne $controlEvent -and $controlEvent.topic -eq 'watch_session.control_changed' -and $controlEvent.sequence -eq 1) `
        ('topic={0} seq={1}' -f $controlEvent.topic, $controlEvent.sequence)
} finally {
    if ($null -ne $socket) { try { $socket.Dispose() } catch { } }
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    Remove-Item Env:FEATURE_REALTIME -ErrorAction SilentlyContinue
    Remove-Item Env:REALTIME_BASE_URL -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'rt2' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
