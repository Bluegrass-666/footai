#Requires -Version 7.0
<#
.SYNOPSIS
    SP3 场景：舞台动作在暂停时拒绝签发，已排队动作在读取时取消且不补发。

.DESCRIPTION
    stage1  动作暂停后，新的投递与舞台动作签发都被拒（409 safety_paused）
    stage2  暂停前已排队的动作，读取列表时显示为 cancelled，解除后不复活
    stage3  只有声音暂停时，舞台动作照常入队（三项开关独立）

    自己启动 gateway(18180)、facts(18181)、director(18185)，只使用临时场次。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

Initialize-ScheduleScenario

$matchId = 'm-sp-stage'
$sessionId = 'ws_sp_stage_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$adminToken = 'sp-stage-token'
$gatewayBase = 'http://127.0.0.1:18180'
$factsBase = 'http://127.0.0.1:18181'
$directorBase = 'http://127.0.0.1:18185'

# gateway 与 director 不在公共 lib 里构建；这里和 delivery-scenario 一样各自构建。
New-Item -ItemType Directory -Force -Path $script:BinRoot | Out-Null
Push-Location $script:RepoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'director'; pkg = './services/director/cmd/director' })) {
        & go build -o (Join-Path $script:BinRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { throw ('构建 {0} 失败' -f $svc.name) }
    }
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

# 名册必须在 facts 启动前就位：加载器只在启动时读一次。
$null = New-OperatorRoster $matchId

Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','测试主队','测试客队',now(),'live') on conflict (match_id) do nothing" -f $matchId) | Out-Null
# 上一轮若中途失败，残留的暂停会让第一次入队就被拦；先清掉本场次的暂停。
Invoke-Sql ("delete from app.operator_safety_pause where match_id='{0}'" -f $matchId) | Out-Null
Invoke-Sql ("delete from app.operator_safety_version where scope='match' and match_id='{0}'" -f $matchId) | Out-Null
Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, score_home, score_away, ledger_position, completeness) values ('{0}', 5, 'confirmed', 1, 0, 9, 'confirmed') on conflict (match_id, version) do nothing" -f $matchId) | Out-Null
Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,now()+interval '2 hours',now(),'fast') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

$body = @{
    session_id         = $sessionId
    occurred_at        = (Get-Date).ToUniversalTime().ToString('o')
    class              = 'key_fact'
    intent             = 'key_fact'
    level              = 'F1'
    expires_in_seconds = 60
}
$admin = @{ 'X-Admin-Token' = $adminToken }

$procs = @()
try {
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18180'; FACTS_BASE_URL = $factsBase }
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18181' }
    $procs += Start-Svc -Name 'director' -Base $directorBase -EnvVars @{
        DIRECTOR_ADDR      = '127.0.0.1:18185'
        GATEWAY_BASE_URL   = $gatewayBase
        FACTS_BASE_URL     = $factsBase
        LEDGER_ADMIN_TOKEN = $adminToken
    }

    # 未暂停：先造一条排队动作，作为"暂停前已签发"的证据。
    $created = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers ($admin + @{ 'X-Watch-Session' = $sessionId })
    Check '未暂停时动作可入队' ($created.Status -eq 201 -and $created.Json.state -eq 'queued') `
        ('状态 {0} 原因 {1}' -f $created.Status, $created.Json.reason)
    $actionId = $created.Json.action_id

    # 只暂停动作开关。
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $matchId -Targets action -ReasonCategory safety -ReasonText '舞台动作暂停演练' `
        -Base $factsBase 2>&1 | Out-String
    $pauseId = $null
    try { $pauseId = (@(($out | ConvertFrom-Json).items)[0]).pause_id } catch { }
    Check '动作暂停创建成功' (-not [string]::IsNullOrWhiteSpace($pauseId)) ('raw=' + $out.Trim())

    $safety = Invoke-Api -Base $factsBase -Method GET -Path ('/v1/matches/{0}/safety' -f $matchId)
    Check '只停动作，声音仍可用' ($safety.Json.action -eq $true -and $safety.Json.voice -eq $false) `
        ('action={0} voice={1}' -f $safety.Json.action, $safety.Json.voice)

    $blocked = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers ($admin + @{ 'X-Watch-Session' = $sessionId })
    Check '动作暂停后拒绝入队' ($blocked.Status -eq 409 -and $blocked.Json.code -eq 'safety_paused') `
        ('状态 {0} 码 {1}' -f $blocked.Status, $blocked.Json.code)

    $stage = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/stage/actions' -f $sessionId) `
        -Body @{ action_id = 'wave'; fact_snapshot_version = '5' }
    Check '动作暂停后拒绝签发舞台动作' ($stage.Status -eq 409 -and $stage.Json.code -eq 'safety_paused') `
        ('状态 {0} 码 {1}' -f $stage.Status, $stage.Json.code)

    # 3.3：没有推送，读取列表时按当前安全状态收敛。
    $list = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
    $queuedAction = @($list.Json.actions | Where-Object { $_.action_id -eq $actionId })[0]
    Check '已排队动作在列表中为已取消' ($null -ne $queuedAction -and $queuedAction.state -eq 'cancelled') `
        ('状态 {0} 原因 {1}' -f $queuedAction.state, $queuedAction.reason_code)

    # 双人恢复：另一名复核人确认，恢复后旧动作不复活。
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $pauseId -Action request -Base $factsBase 2>&1
    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $confirm = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $pauseId -Action confirm -Base $factsBase 2>&1 | Out-String
    $safety2 = Invoke-Api -Base $factsBase -Method GET -Path ('/v1/matches/{0}/safety' -f $matchId)
    Check '双人确认后动作开关关闭' ($safety2.Json.action -eq $false) ('action={0} raw={1}' -f $safety2.Json.action, $confirm.Trim())

    $after = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
    $still = @($after.Json.actions | Where-Object { $_.action_id -eq $actionId })[0]
    Check '解除后已取消动作不复活' ($null -ne $still -and $still.state -eq 'cancelled') `
        ('状态 {0}' -f $still.state)

    # 独立性：只停声音时，动作照常入队且不被取消。
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $matchId -Targets voice -ReasonCategory safety -ReasonText '只停声音' `
        -Base $factsBase 2>&1 | Out-String
    $allowed = Invoke-Api -Base $directorBase -Method POST -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId) -Body $body -Headers ($admin + @{ 'X-Watch-Session' = $sessionId })
    Check '只有声音暂停时动作仍可入队' ($allowed.Status -eq 201 -and $allowed.Json.state -eq 'queued') `
        ('状态 {0} 码 {1}' -f $allowed.Status, $allowed.Json.code)

    $list2 = Invoke-Api -Base $directorBase -Method GET -Path ('/v1/watch-sessions/{0}/deliveries' -f $sessionId)
    $kept = @($list2.Json.actions | Where-Object { $_.action_id -eq $allowed.Json.action_id })[0]
    Check '声音暂停不取消舞台动作' ($null -ne $kept -and $kept.state -eq 'queued') `
        ('状态 {0}' -f $kept.state)
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    try { Invoke-Sql ("delete from app.delivery_actions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.decision_record where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.operator_safety_pause where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.operator_safety_version where scope='match' and match_id='{0}'" -f $matchId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.match_snapshots where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.matches where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    Clear-OperatorMode
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'pause-stage' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
