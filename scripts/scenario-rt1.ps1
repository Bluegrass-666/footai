#Requires -Version 7.0
<#
.SYNOPSIS
    RT1 场景：票据、握手、主题授权与快照基线。

.DESCRIPTION
    rt1  无票据握手被拒；票据申请与一次性消费；越权主题被拒；订阅返回快照基线；
         票据重放失败；结束会话不能再申请；开关关闭时票据路由 404。

    自己启动 gateway(18080)、realtime(18083) 与一个关闭开关的 gateway(18480)，
    只使用临时场次与会话。不启动 facts：基线快照允许降级为 unavailable。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')

Initialize-ScheduleScenario

$matchId = 'm-rt1'
$sessionId = 'ws_rt1_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$gatewayBase = 'http://127.0.0.1:18080'
$realtimeBase = 'http://127.0.0.1:18083'
$wsBase = 'ws://127.0.0.1:18083'
$offBase = 'http://127.0.0.1:18480'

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
    $p = Start-Process -FilePath (Join-Path $script:BinRoot ($Name + '.exe')) -PassThru -WindowStyle Hidden
    Wait-Healthy -Base $Base -Name $Name
    return $p
}

function Stop-Svc { param($Proc) if ($null -ne $Proc -and -not $Proc.HasExited) { Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 300 } }

function Connect-Ws {
    param([string]$Url, [string]$Ticket)
    $ws = [System.Net.WebSockets.ClientWebSocket]::new()
    if (-not [string]::IsNullOrWhiteSpace($Ticket)) { $ws.Options.SetRequestHeader('X-Realtime-Ticket', $Ticket) }
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(8))
    $ws.ConnectAsync([Uri]$Url, $cts.Token).GetAwaiter().GetResult()
    return [pscustomobject]@{ Socket = $ws; Cts = $cts }
}

function Receive-Ws {
    param($Conn)
    $buf = New-Object byte[] 16384
    $seg = [ArraySegment[byte]]::new($buf)
    $res = $Conn.Socket.ReceiveAsync($seg, $Conn.Cts.Token).GetAwaiter().GetResult()
    $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count)
    return ($text | ConvertFrom-Json)
}

function Send-Ws {
    param($Conn, [string]$Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $seg = [ArraySegment[byte]]::new($bytes)
    $null = $Conn.Socket.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $Conn.Cts.Token).GetAwaiter().GetResult()
}

Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','甲队','乙队',now(),'live') on conflict (match_id) do nothing" -f $matchId) | Out-Null
Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,false,now()+interval '2 hours',now(),'balanced') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

$procs = @()
$conns = @()
try {
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{
        GATEWAY_ADDR      = '127.0.0.1:18080'
        FEATURE_REALTIME  = 'true'
        REALTIME_BASE_URL = $wsBase
    }
    $procs += Start-Svc -Name 'realtime' -Base $realtimeBase -EnvVars @{
        REALTIME_ADDR     = '127.0.0.1:18083'
        FEATURE_REALTIME  = 'true'
        GATEWAY_BASE_URL  = $gatewayBase
    }

    # V1：没有票据，握手直接拒绝。
    $noTicket = Invoke-Api -Base $realtimeBase -Method GET -Path '/v1/connect'
    Check 'V1 无票据握手被拒' ($noTicket.Status -eq 401 -and $noTicket.Json.code -eq 'TICKET_EXPIRED') `
        ('状态 {0} 码 {1}' -f $noTicket.Status, $noTicket.Json.code)

    # 申请票据。
    $ticketResp = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $sessionId }
    $ticket = $ticketResp.Json.ticket
    Check '票据申请成功且绑定会话' ($ticketResp.Status -eq 201 -and -not [string]::IsNullOrWhiteSpace($ticket) -and $ticketResp.Json.watch_session_id -eq $sessionId) `
        ('状态 {0}' -f $ticketResp.Status)
    Check '票据只给四个主题' (@($ticketResp.Json.allowed_topics).Count -eq 4) ('主题数 ' + @($ticketResp.Json.allowed_topics).Count)

    # 握手与连接就绪。
    $c1 = Connect-Ws -Url ($wsBase + '/v1/connect') -Ticket $ticket
    $conns += $c1
    $ready = Receive-Ws -Conn $c1
    Check '握手返回 connection_ready' ($ready.type -eq 'connection_ready' -and $ready.watch_session_id -eq $sessionId) ('type=' + $ready.type)

    # V2：越权主题被拒。
    Send-Ws -Conn $c1 -Text (@{ type = 'subscribe'; request_id = 'r1'; watch_session_id = $sessionId; topic = 'watch_session.evil' } | ConvertTo-Json -Compress)
    $denied = Receive-Ws -Conn $c1
    Check 'V2 越权主题被拒' ($denied.type -eq 'error' -and $denied.code -eq 'TOPIC_NOT_ALLOWED') ('码 ' + $denied.code)

    # 其它会话的主题同样被拒。
    Send-Ws -Conn $c1 -Text (@{ type = 'subscribe'; request_id = 'r1b'; watch_session_id = 'ws_other'; topic = 'watch_session.snapshot_changed' } | ConvertTo-Json -Compress)
    $wrongSession = Receive-Ws -Conn $c1
    Check '其它会话主题被拒' ($wrongSession.type -eq 'error' -and $wrongSession.code -eq 'TOPIC_NOT_ALLOWED') ('码 ' + $wrongSession.code)

    # 授权主题返回快照基线。
    Send-Ws -Conn $c1 -Text (@{ type = 'subscribe'; request_id = 'r2'; watch_session_id = $sessionId; topic = 'watch_session.snapshot_changed' } | ConvertTo-Json -Compress)
    $baseline = Receive-Ws -Conn $c1
    Check '订阅返回快照基线' ($baseline.type -eq 'snapshot' -and $baseline.snapshot.session_id -eq $sessionId) ('type=' + $baseline.type)

    # 票据重放失败。
    $replayFailed = $false
    try {
        $c2 = Connect-Ws -Url ($wsBase + '/v1/connect') -Ticket $ticket
        $conns += $c2
    } catch {
        $replayFailed = $true
    }
    Check '票据不可重放' $replayFailed '第二次握手未被拒绝'

    # 限速：同一会话一分钟内最多 6 次。
    $limited = $false
    for ($i = 0; $i -lt 8; $i++) {
        $r = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $sessionId }
        if ($r.Status -eq 429) { $limited = $true; break }
    }
    Check '票据申请按会话限速' $limited '未命中 429'

    # 结束会话后不能再申请。
    Invoke-Sql ("update app.watch_sessions set state='ended', ended_at=now() where session_id='{0}'" -f $sessionId) | Out-Null
    $endedTicket = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $sessionId }
    Check '结束后不能申请票据' ($endedTicket.Status -eq 410 -and $endedTicket.Json.code -eq 'session_ended') `
        ('状态 {0} 码 {1}' -f $endedTicket.Status, $endedTicket.Json.code)

    # 开关关闭时票据路由不存在。
    $procs += Start-Svc -Name 'gateway' -Base $offBase -EnvVars @{
        GATEWAY_ADDR     = '127.0.0.1:18480'
        FEATURE_REALTIME = 'false'
    }
    $off = Invoke-Api -Base $offBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $sessionId }
    Check '开关关闭时票据路由 404' ($off.Status -eq 404) ('状态 ' + $off.Status)
} finally {
    foreach ($c in $conns) {
        try { $c.Socket.Dispose() } catch { }
        try { $c.Cts.Dispose() } catch { }
    }
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.matches where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    Remove-Item Env:FEATURE_REALTIME -ErrorAction SilentlyContinue
    Remove-Item Env:REALTIME_BASE_URL -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'rt1' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
