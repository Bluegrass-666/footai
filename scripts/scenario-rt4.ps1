#Requires -Version 7.0
<#
.SYNOPSIS
    RT4 场景：健康摘要、会话隔离、限频与开关关闭回落。

.DESCRIPTION
    rt4  V13 其它会话主题被拒；V14 订阅过密返回 RATE_LIMITED 且 HTTP 快照仍可用；
         V15 开关关闭时票据 404，快照与文字路径照常；健康摘要只有元数据。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')

Initialize-ScheduleScenario

$matchId = 'm-rt4'
$sessionA = 'ws_rt4a_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$sessionB = 'ws_rt4b_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$gatewayBase = 'http://127.0.0.1:18780'
$realtimeBase = 'http://127.0.0.1:18783'
$wsBase = 'ws://127.0.0.1:18783'
$offBase = 'http://127.0.0.1:18784'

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

function Receive-Json {
    param($Conn, [int]$TimeoutSec = 6)
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSec))
    try {
        $buf = New-Object byte[] 32768
        $seg = [ArraySegment[byte]]::new($buf)
        $res = $Conn.Socket.ReceiveAsync($seg, $cts.Token).GetAwaiter().GetResult()
        if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { return $null }
        $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count)
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    } finally {
        $cts.Dispose()
    }
}

Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','甲队','乙队',now(),'live') on conflict (match_id) do nothing" -f $matchId) | Out-Null
foreach ($sid in @($sessionA, $sessionB)) {
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,false,now()+interval '2 hours',now(),'balanced') on conflict (session_id) do nothing" -f $sid, $matchId) | Out-Null
}

$procs = @()
$sockets = @()
try {
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{
        GATEWAY_ADDR      = '127.0.0.1:18780'
        FEATURE_REALTIME  = 'true'
        REALTIME_BASE_URL = $wsBase
    }
    $procs += Start-Svc -Name 'realtime' -Base $realtimeBase -EnvVars @{
        REALTIME_ADDR    = '127.0.0.1:18783'
        FEATURE_REALTIME = 'true'
        GATEWAY_BASE_URL = $gatewayBase
    }

    $ticketResp = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $sessionA }
    $socket = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.SetRequestHeader('X-Realtime-Ticket', $ticketResp.Json.ticket)
    $token = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(10))
    $socket.ConnectAsync([Uri]($wsBase + '/v1/connect'), $token.Token).GetAwaiter().GetResult()
    $conn = [pscustomobject]@{ Socket = $socket; Token = $token.Token }
    $sockets += $conn
    $null = Receive-Json -Conn $conn

    # V13：用其它会话标识订阅被拒。
    $bytes = [System.Text.Encoding]::UTF8.GetBytes((@{ type = 'subscribe'; request_id = 'x'; watch_session_id = $sessionB; topic = 'watch_session.snapshot_changed' } | ConvertTo-Json -Compress))
    $conn.Socket.SendAsync([ArraySegment[byte]]::new($bytes), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $conn.Token) | Out-Null
    $denied = Receive-Json -Conn $conn
    Check 'V13 其它会话主题被拒' ($null -ne $denied -and $denied.code -eq 'TOPIC_NOT_ALLOWED') ('码 ' + $denied.code)

    # V14：订阅过密被限流，HTTP 快照仍可用。
    $limited = $null
    for ($i = 0; $i -lt 10; $i++) {
        $payload = @{ type = 'subscribe'; request_id = "f$i"; watch_session_id = $sessionA; topic = 'watch_session.snapshot_changed' } | ConvertTo-Json -Compress
        $data = [System.Text.Encoding]::UTF8.GetBytes($payload)
        try {
            $conn.Socket.SendAsync([ArraySegment[byte]]::new($data), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $conn.Token).GetAwaiter().GetResult() | Out-Null
        } catch { }
        $msg = Receive-Json -Conn $conn -TimeoutSec 2
        if ($null -ne $msg -and $msg.type -eq 'error' -and $msg.code -eq 'RATE_LIMITED') { $limited = $msg; break }
    }
    Check 'V14 订阅过密被限流' ($null -ne $limited) '未收到 RATE_LIMITED'
    $snap = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $sessionA)
    Check 'V14 限流后快照仍可用' ($snap.Status -eq 200) ('状态 ' + $snap.Status)

    # 健康摘要只含元数据。
    $health = Invoke-Api -Base $realtimeBase -Method GET -Path '/v1/realtime/health'
    $hasFields = $null -ne $health.Json.connections_total -and $null -ne $health.Json.resume_ok -and $null -ne $health.Json.sessions_closed
    Check '健康摘要含关键计数' ($health.Status -eq 200 -and $hasFields) ('状态 ' + $health.Status)
    $keys = @($health.Json.PSObject.Properties.Name)
    Check '健康摘要不含消息内容字段' (-not ($keys -contains 'messages') -and -not ($keys -contains 'payload')) ($keys -join ',')

    # V15：开关关闭时回落轮询与快照。
    $procs += Start-Svc -Name 'gateway' -Base $offBase -EnvVars @{
        GATEWAY_ADDR     = '127.0.0.1:18784'
        FEATURE_REALTIME = 'false'
    }
    $offTicket = Invoke-Api -Base $offBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $sessionA }
    Check 'V15 关闭时票据 404' ($offTicket.Status -eq 404) ('状态 ' + $offTicket.Status)
    $offSnap = Invoke-Api -Base $offBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $sessionA)
    Check 'V15 关闭时快照仍可用' ($offSnap.Status -eq 200) ('状态 ' + $offSnap.Status)
} finally {
    foreach ($s in $sockets) { try { $s.Socket.Dispose() } catch { } }
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    foreach ($sid in @($sessionA, $sessionB)) {
        try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sid) | Out-Null } catch { }
    }
    try { Invoke-Sql ("delete from app.matches where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    Remove-Item Env:FEATURE_REALTIME -ErrorAction SilentlyContinue
    Remove-Item Env:REALTIME_BASE_URL -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'rt4' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
