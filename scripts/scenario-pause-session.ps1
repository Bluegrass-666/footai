#Requires -Version 7.0
<#
.SYNOPSIS
    SP3 场景：gateway 会话快照透传安全开关与安全版本。

.DESCRIPTION
    session1  未暂停时会话快照带 safety 块，三项为 false、版本为 0
    session2  暂停声音后，下一次读取 voice=true，事实版本不变、安全版本递增
    session3  再加动作，三项独立；只解除声音后 action 仍为 true
    session4  safety 只含四个字段，不含人员、理由或候选

    自己启动 facts(18281) 与 gateway(18280)，只使用临时场次与会话。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

Initialize-ScheduleScenario

$matchId = 'm-sp-session'
$sessionId = 'ws_sp_session_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$gatewayBase = 'http://127.0.0.1:18280'
$factsBase = 'http://127.0.0.1:18281'

New-Item -ItemType Directory -Force -Path $script:BinRoot | Out-Null
Push-Location $script:RepoRoot
try {
    & go build -o (Join-Path $script:BinRoot 'gateway.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) { throw '构建 gateway 失败' }
} finally { Pop-Location }
Build-Facts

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

function Resume-Pause {
    param([string]$PauseID)
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $PauseID -Action request -Base $factsBase 2>&1
    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $PauseID -Action confirm -Base $factsBase 2>&1
}

# 名册必须在 facts 启动前就位。
$null = New-OperatorRoster $matchId

Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','测试主队','测试客队',now(),'live') on conflict (match_id) do nothing" -f $matchId) | Out-Null
# 上一轮若中途失败，残留暂停会把第一份快照带偏。
Invoke-Sql ("delete from app.operator_safety_pause where match_id='{0}'" -f $matchId) | Out-Null
Invoke-Sql ("delete from app.operator_safety_version where scope='match' and match_id='{0}'" -f $matchId) | Out-Null
Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', 5, 'confirmed', 1, 0, 9, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId) | Out-Null
Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,now()+interval '2 hours',now(),'fast') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

$procs = @()
try {
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18281' }
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18280'; FACTS_BASE_URL = $factsBase }

    $snap0 = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $sessionId)
    Check '会话快照可读' ($snap0.Status -eq 200 -and $snap0.Json.fact_status -eq 'confirmed') `
        ('状态 {0} 事实 {1}' -f $snap0.Status, $snap0.Json.fact_status)
    Check '未暂停时三项皆为 false' ($snap0.Json.safety.voice -eq $false -and $snap0.Json.safety.action -eq $false -and $snap0.Json.safety.proactive -eq $false) `
        ('voice={0} action={1} proactive={2}' -f $snap0.Json.safety.voice, $snap0.Json.safety.action, $snap0.Json.safety.proactive)
    $baseSafetyVersion = [int64]$snap0.Json.safety.safety_version
    $baseFactVersion = [int]$snap0.Json.snapshot_version

    # 暂停声音：下次轮询必须带出来，且不推进事实版本。
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $matchId -Targets voice -ReasonCategory safety -ReasonText '会话快照断言' `
        -Base $factsBase 2>&1 | Out-String
    $voicePauseId = $null
    try { $voicePauseId = (@(($out | ConvertFrom-Json).items)[0]).pause_id } catch { }
    Check '声音暂停创建成功' (-not [string]::IsNullOrWhiteSpace($voicePauseId)) ('raw=' + $out.Trim())

    $snap1 = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $sessionId)
    Check '快照带出声音暂停' ($snap1.Json.safety.voice -eq $true -and $snap1.Json.safety.action -eq $false) `
        ('voice={0} action={1}' -f $snap1.Json.safety.voice, $snap1.Json.safety.action)
    Check '安全版本递增' ([int64]$snap1.Json.safety.safety_version -gt $baseSafetyVersion) `
        ('{0} -> {1}' -f $baseSafetyVersion, $snap1.Json.safety.safety_version)
    Check '事实版本不受暂停影响' ([int]$snap1.Json.snapshot_version -eq $baseFactVersion) `
        ('{0} -> {1}' -f $baseFactVersion, $snap1.Json.snapshot_version)
    Check '快照安全块只有四个字段' (
        (@($snap1.Json.safety.PSObject.Properties.Name) | Sort-Object) -join ',' -eq 'action,proactive,safety_version,voice') `
        ((@($snap1.Json.safety.PSObject.Properties.Name) | Sort-Object) -join ',')

    # 再加动作：三项独立，声音与动作同时为 true。
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $matchId -Targets action -ReasonCategory safety -ReasonText '会话快照断言' `
        -Base $factsBase 2>&1 | Out-String
    $snap2 = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $sessionId)
    Check '动作暂停独立生效' ($snap2.Json.safety.voice -eq $true -and $snap2.Json.safety.action -eq $true) `
        ('voice={0} action={1}' -f $snap2.Json.safety.voice, $snap2.Json.safety.action)

    # 只解除声音：声音回到 false，动作仍为 true。
    Resume-Pause -PauseID $voicePauseId
    $snap3 = Invoke-Api -Base $gatewayBase -Method GET -Path ('/v1/watch-sessions/{0}/snapshot' -f $sessionId)
    Check '解除声音不影响动作' ($snap3.Json.safety.voice -eq $false -and $snap3.Json.safety.action -eq $true) `
        ('voice={0} action={1}' -f $snap3.Json.safety.voice, $snap3.Json.safety.action)
    Check '解除后安全版本继续递增' ([int64]$snap3.Json.safety.safety_version -gt [int64]$snap2.Json.safety.safety_version) `
        ('{0} -> {1}' -f $snap2.Json.safety.safety_version, $snap3.Json.safety.safety_version)
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.operator_safety_pause where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.operator_safety_version where scope='match' and match_id='{0}'" -f $matchId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.match_snapshots where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.matches where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    Clear-OperatorMode
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'pause-session' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
