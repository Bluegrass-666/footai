#Requires -Version 7.0
<#
.SYNOPSIS
    TG12 场景：结束本场时，声音、舞台投递、实时推送三路同时在场，必须一起失效。

.DESCRIPTION
    对应 59 号 SC5 / 任务卡 TG12。步骤：
      1. 建会话，开语音回合并上送 3 个分帧（声音在途）；
      2. 经 director 排一个投递动作（queued，代表舞台/投递在途）；
      3. 连实时通道并订阅本场主题（实时在途）；
      4. 结束本场；
      5. 逐路断言：迟到帧被拒、送达被拒、实时收到 SESSION_ENDED、之后没有迟到快照。

    脚本自己启动 facts(18681) / gateway(18680) / director(18685) / realtime(18683) / voice(18686)。
    只使用临时场次与临时会话。

.PARAMETER ReportPath
    可选。把结果写成 JSON 报告。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'

$factsBase = 'http://127.0.0.1:18681'
$gatewayBase = 'http://127.0.0.1:18680'
$directorBase = 'http://127.0.0.1:18685'
$realtimeBase = 'http://127.0.0.1:18683'
$wsBase = 'ws://127.0.0.1:18683'
$voiceBase = 'http://127.0.0.1:18686'
$adminToken = 'tg12-admin-token'

$matchId = 'm-tg12'
$sessionId = 'ws_tg12_' + [guid]::NewGuid().ToString('N').Substring(0, 10)
$newOp = { [guid]::NewGuid().ToString() }

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 go' -ForegroundColor Red; exit 2 }
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 docker' -ForegroundColor Red; exit 2 }

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim(); if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('='); if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value ($t.Substring($i + 1).Trim().Trim('"').Trim("'"))
}

function Invoke-Sql {
    param([string]$Sql)
    $out = & docker compose --env-file $envFile -f $composeFile exec -T postgres `
        psql -U $env:POSTGRES_USER -d $env:POSTGRES_DB -v ON_ERROR_STOP=1 -tAc $Sql 2>&1
    if ($LASTEXITCODE -ne 0) { throw ("psql 失败: " + ($out | Out-String)) }
    return (($out | Out-String).Trim())
}

Write-Host '准备依赖 ...' -ForegroundColor Cyan
try { Invoke-Sql 'select 1' | Out-Null } catch { Write-Host '[FAIL] 数据库不可达' -ForegroundColor Red; exit 2 }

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
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; ContentRaw = $resp.Content }
}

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
    $p = Start-Process -FilePath (Join-Path $binRoot ($Name + '.exe')) -PassThru -WindowStyle Hidden
    Wait-Healthy -Base $Base -Name $Name
    return $p
}

function Send-Json {
    param($Conn, [hashtable]$Body)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Compress))
    $seg = [ArraySegment[byte]]::new($bytes)
    $Conn.Socket.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $Conn.Token) | Out-Null
}

function Receive-Json {
    param($Conn, [int]$TimeoutSec = 6)
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSec))
    try {
        $buf = New-Object byte[] 32768
        $seg = [ArraySegment[byte]]::new($buf)
        $res = $Conn.Socket.ReceiveAsync($seg, $cts.Token).GetAwaiter().GetResult()
        $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count)
        if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { return $null }
        return ($text | ConvertFrom-Json)
    } catch { return $null } finally { $cts.Dispose() }
}

function Connect-Rt {
    param([string]$Sid)
    $ticket = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/realtime/tickets' -Body @{ watch_session_id = $Sid }
    if ($ticket.Status -ne 201) { throw ('取票失败：{0}' -f $ticket.Status) }
    $socket = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.SetRequestHeader('X-Realtime-Ticket', $ticket.Json.ticket)
    $token = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(10))
    $socket.ConnectAsync([Uri]($wsBase + '/v1/connect'), $token.Token).GetAwaiter().GetResult()
    $conn = [pscustomobject]@{ Socket = $socket; Token = $token.Token }
    $null = Receive-Json -Conn $conn
    return $conn
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'director'; pkg = './services/director/cmd/director' },
            @{ name = 'realtime'; pkg = './services/realtime/cmd/realtime' },
            @{ name = 'voice'; pkg = './services/voice/cmd/voice' })) {
        & go build -o (Join-Path $binRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { Write-Host ('[FAIL] 构建 {0} 失败' -f $svc.name) -ForegroundColor Red; exit 2 }
    }
} finally { Pop-Location }

Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','演练主队','演练客队',now(),'live') on conflict (match_id) do nothing" -f $matchId) | Out-Null
Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', 3, 'confirmed', 1, 0, 3, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId) | Out-Null
Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,false,now()+interval '2 hours',now(),'fast') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

$procs = @()
$sockets = @()
try {
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18681' }
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{
        GATEWAY_ADDR = '127.0.0.1:18680'; FACTS_BASE_URL = $factsBase
        FEATURE_REALTIME = 'true'; REALTIME_BASE_URL = $wsBase
    }
    $procs += Start-Svc -Name 'director' -Base $directorBase -EnvVars @{
        DIRECTOR_ADDR = '127.0.0.1:18685'; GATEWAY_BASE_URL = $gatewayBase
        FACTS_BASE_URL = $factsBase; LEDGER_ADMIN_TOKEN = $adminToken
    }
    $procs += Start-Svc -Name 'realtime' -Base $realtimeBase -EnvVars @{
        REALTIME_ADDR = '127.0.0.1:18683'; FEATURE_REALTIME = 'true'; GATEWAY_BASE_URL = $gatewayBase
    }
    $procs += Start-Svc -Name 'voice' -Base $voiceBase -EnvVars @{
        VOICE_ADDR = '127.0.0.1:18686'; VOICE_ASR_MODE = 'final_fixed'
    }

    $hdr = @{ 'X-Watch-Session' = $sessionId }

    # 1 声音在途：开回合、开始、上送 3 帧
    $turn = Invoke-Api -Base $voiceBase -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{
            operation_id = (& $newOp); session_id = $sessionId; mode = 'push_to_talk'; retain_transcript = $false
        })
    $turnId = $turn.Json.turn_id
    $start = Invoke-Api -Base $voiceBase -Method POST -Path ('/v1/voice-turns/{0}/start' -f $turnId) -Body ([ordered]@{ operation_id = (& $newOp) })
    $framesOk = 0
    for ($seq = 1; $seq -le 3; $seq++) {
        $f = Invoke-Api -Base $voiceBase -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turnId) -Body ([ordered]@{
                segment_id = ('seg_{0:d4}' -f $seq); sequence = $seq
                audio_offset_ms = (($seq - 1) * 20); duration_ms = 20
                format_version = 'v1'; capture_state = 'speech_active'
            })
        if ($f.Status -eq 200) { $framesOk++ }
    }

    # 2 舞台/投递在途：排一个动作
    $deliveryBody = @{
        session_id = $sessionId
        occurred_at = (Get-Date).ToUniversalTime().ToString('o')
        class = 'key_fact'; intent = 'key_fact'; level = 'F1'; expires_in_seconds = 60
    }
    $action = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) `
        -Body $deliveryBody -Headers @{ 'X-Admin-Token' = $adminToken; 'X-Watch-Session' = $sessionId }
    $actionId = $action.Json.action_id

    # 3 实时在途：连上并订阅
    $conn = Connect-Rt -Sid $sessionId
    $sockets += $conn
    Send-Json -Conn $conn -Body @{ type = 'subscribe'; request_id = 's1'; watch_session_id = $sessionId; topic = 'watch_session.snapshot_changed' }
    $baseline = Receive-Json -Conn $conn
    if ($null -ne $baseline -and $null -ne $baseline.subscription_id) {
        Send-Json -Conn $conn -Body @{ type = 'snapshot_ack'; subscription_id = $baseline.subscription_id; snapshot_version = [int]$baseline.snapshot.snapshot_version }
    }

    Check '三路都在途（前置）' ($turn.Status -eq 201 -and $start.Status -eq 200 -and $framesOk -eq 3 -and $action.Status -eq 201 -and $action.Json.state -eq 'queued' -and $null -ne $baseline) `
        ('turn={0} start={1} frames={2} action={3}/{4} code={5} ws={6}' -f $turn.Status, $start.Status, $framesOk, $action.Status, $action.Json.state, $action.Json.code, ($null -ne $baseline))

    # 4 结束
    $end = Invoke-Api -Base $gatewayBase -Method POST -Path ('/v1/watch-sessions/{0}/end' -f $sessionId) -Headers $hdr
    Check '结束一次生效' ($end.Status -eq 200 -and $end.Json.state -eq 'ended') ('状态 {0} state {1}' -f $end.Status, $end.Json.state)

    # 5a 声音：结束后迟到帧被拒
    $late = Invoke-Api -Base $voiceBase -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turnId) -Body ([ordered]@{
            segment_id = 'seg_0004'; sequence = 4; audio_offset_ms = 60; duration_ms = 20
            format_version = 'v1'; capture_state = 'speech_active'
        })
    Check '声音：结束后迟到帧被拒' ($late.Status -eq 409 -and @('VOICE_TURN_CANCELLED', 'session_not_active') -contains $late.Json.code) `
        ('状态 {0} 码 {1}' -f $late.Status, $late.Json.code)

    # 5b 舞台/投递：结束后尝试送达被拒
    $deliver = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries/{1}/deliver' -f $sessionId, $actionId) `
        -Body @{ reason = 'n/a' } -Headers $hdr
    $deliveredState = [string]$deliver.Json.state
    Check '投递：结束后尝试送达被拒（未呈现）' ($deliver.Status -ge 400 -or $deliveredState -eq 'cancelled' -or $deliveredState -eq 'expired') `
        ('状态 {0} state {1} reason {2}' -f $deliver.Status, $deliveredState, $deliver.Json.reason_code)

    # 5c 实时：收到 SESSION_ENDED
    $ended = $null
    for ($i = 0; $i -lt 6; $i++) {
        $m = Receive-Json -Conn $conn -TimeoutSec 2
        if ($null -eq $m) { continue }
        if ($m.type -eq 'error' -and $m.code -eq 'SESSION_ENDED') { $ended = $m; break }
    }
    Check '实时：结束后收到 SESSION_ENDED' ($null -ne $ended) ('收到 {0}' -f ($null -ne $ended))

    # 5d 实时：结束后没有迟到快照
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', 4, 'confirmed', 2, 0, 4, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId) | Out-Null
    $lateMsg = $null
    for ($i = 0; $i -lt 3; $i++) {
        $m = Receive-Json -Conn $conn -TimeoutSec 1
        if ($null -ne $m -and $m.type -ne 'error') { $lateMsg = $m; break }
        if ($null -eq $m) { break }
    }
    Check '实时：结束后没有迟到快照' ($null -eq $lateMsg) ('迟到消息 {0}' -f ($null -ne $lateMsg))
} finally {
    foreach ($s in $sockets) { try { $s.Socket.Dispose() } catch { } }
    foreach ($p in $procs) { if ($null -ne $p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
    try { Invoke-Sql ("delete from app.delivery_actions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.voice_turns where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    [pscustomobject]@{
        Case = 'TG12'; Session = $sessionId; Checks = $script:checks
        Passed = ($script:checks.Count - $failed.Count); Failed = $failed.Count
        At = (Get-Date).ToString('o')
        Limitations = '本地五服务、演示数据；只证明"结束后三路都失效"，不覆盖真实设备与网络抖动。'
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
    Write-Host ('报告：{0}' -f $ReportPath) -ForegroundColor DarkGray
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
