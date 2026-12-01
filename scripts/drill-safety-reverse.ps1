#Requires -Version 7.0
<#
.SYNOPSIS
    SP3 反向演练：六项"不应该发生"的行为逐项取证。

.DESCRIPTION
    1. 越范围暂停无效（safety_observer 只授权 A，对 B 发起被拒）
    2. 同一人不能确认恢复（同时有复核角色也不能自确认）
    3. 逾期不自动解除（过了补理由时限仍保持暂停，确认要求先补理由）
    4. 解除不覆盖用户安静（用户 quiet / text_only 不被改写）
    5. 暂停不产生用户资料字段（表结构与观察计数都不变）
    6. 无模式 404（不配置名册时运营入口不存在）

    自己启动两个 facts 实例（18481 有 名册 / 18482 无名册），只用临时场次。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

Initialize-ScheduleScenario
Build-Facts

$matchA = 'm-sp-drill-a'
$matchB = 'm-sp-drill-b'
$sessionId = 'ws_sp_drill_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$factsBase = 'http://127.0.0.1:18481'
$plainBase = 'http://127.0.0.1:18482'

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

function Invoke-Op {
    param([string]$Path, [string]$Method = 'POST', [object]$Body = $null, [string]$Token = $script:OperatorTokenSafety, [string]$Base = $factsBase)
    return Invoke-Api -Base $Base -Method $Method -Path $Path -Body $Body -Headers @{
        'X-Operator-Token' = $Token
        'Idempotency-Key'  = [guid]::NewGuid().ToString()
    }
}

function Pause-Body {
    param([string]$MatchID, [string[]]$Targets)
    return @{
        scope = 'match'; match_id = $MatchID; targets = $Targets
        reason_category = 'safety'; reason_text = '反向演练'
    }
}

function Release-Pause {
    param([string]$PauseID)
    $null = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$PauseID/release-requests" -Body @{}
    return Invoke-Op -Path "/v1/admin/operator/safety-pauses/$PauseID/release-confirmations" -Body @{} -Token $script:OperatorTokenReviewer
}

foreach ($m in @($matchA, $matchB)) {
    Invoke-Sql ("insert into app.matches (match_id, home_team, away_team, kickoff_at, status) values ('{0}','甲队','乙队',now(),'live') on conflict (match_id) do nothing" -f $m) | Out-Null
    Invoke-Sql ("delete from app.operator_safety_pause where match_id='{0}'" -f $m) | Out-Null
    Invoke-Sql ("delete from app.operator_safety_version where scope='match' and match_id='{0}'" -f $m) | Out-Null
}

$obsBefore = Invoke-Sql 'select count(*) from app.user_observations'
$procs = @()
try {
    # 演练 6：无模式时运营入口不存在（必须在配置名册之前启动）。
    Remove-Item Env:OPERATOR_ROSTER_FILE -ErrorAction SilentlyContinue
    $plain = Start-Svc -Name 'facts' -Base $plainBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18482' }
    $procs += $plain
    $noMode = Invoke-Op -Base $plainBase -Path '/v1/admin/operator/safety-pauses' -Body (Pause-Body $matchA @('voice'))
    Check '演练6 无模式返回 404' ($noMode.Status -eq 404) ('状态 ' + $noMode.Status)
    Stop-Svc $plain

    # 名册：safety_observer 只覆盖 A；同时给复核角色，用来验证"同一人不能自确认"。
    $null = New-OperatorRoster $matchA -SelfConfirm
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18481' }

    # 演练 1：越范围暂停无效。
    $outOfScope = Invoke-Op -Path '/v1/admin/operator/safety-pauses' -Body (Pause-Body $matchB @('voice'))
    Check '演练1 越范围暂停被拒' ($outOfScope.Status -eq 403 -and $outOfScope.Json.code -eq 'out_of_scope') `
        ('状态 {0} 码 {1}' -f $outOfScope.Status, $outOfScope.Json.code)
    $safetyB = Invoke-Api -Base $factsBase -Method GET -Path "/v1/matches/$matchB/safety"
    Check '演练1 场次 B 未被暂停' ($safetyB.Json.voice -eq $false -and $safetyB.Json.action -eq $false) `
        ('voice={0} action={1}' -f $safetyB.Json.voice, $safetyB.Json.action)

    # 演练 2：同一人不能确认恢复。
    $created = Invoke-Op -Path '/v1/admin/operator/safety-pauses' -Body (Pause-Body $matchA @('voice'))
    $voicePause = $null
    try { $voicePause = (@(($created.Json).items)[0]).pause_id } catch { }
    Check '演练2 暂停创建成功' ($created.Status -eq 201 -and -not [string]::IsNullOrWhiteSpace($voicePause)) `
        ('状态 ' + $created.Status)
    $null = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$voicePause/release-requests" -Body @{}
    $selfConfirm = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$voicePause/release-confirmations" -Body @{}
    Check '演练2 同一人不能确认' ($selfConfirm.Status -eq 403) ('状态 ' + $selfConfirm.Status)
    $otherConfirm = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$voicePause/release-confirmations" -Body @{} -Token $script:OperatorTokenReviewer
    Check '演练2 另一名复核人可确认' ($otherConfirm.Status -eq 200) ('状态 ' + $otherConfirm.Status)

    # 演练 3：逾期不自动解除。
    $actionPause = (@(($(
                    Invoke-Op -Path '/v1/admin/operator/safety-pauses' -Body (Pause-Body $matchA @('action'))).Json).items)[0]).pause_id
    Invoke-Sql ("update app.operator_safety_pause set reason_due_at = now() - interval '1 hour', reason_ok = false where pause_id = '{0}'" -f $actionPause) | Out-Null
    $aged = Invoke-Api -Base $factsBase -Method GET -Path "/v1/matches/$matchA/safety"
    Check '演练3 逾期仍保持暂停' ($aged.Json.action -eq $true) ('action=' + $aged.Json.action)
    $null = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$actionPause/release-requests" -Body @{}
    $lateConfirm = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$actionPause/release-confirmations" -Body @{} -Token $script:OperatorTokenReviewer
    Check '演练3 未补理由不能确认' ($lateConfirm.Status -eq 409 -and $lateConfirm.Json.code -eq 'reason_required') `
        ('状态 {0} 码 {1}' -f $lateConfirm.Status, $lateConfirm.Json.code)
    # 补理由后按正常流程解除，避免残留暂停影响后续演练。
    $null = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$actionPause/reasons" -Body @{ reason_category = 'safety'; reason_text = '补录：演练' }
    $null = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$actionPause/release-requests" -Body @{}
    $null = Invoke-Op -Path "/v1/admin/operator/safety-pauses/$actionPause/release-confirmations" -Body @{} -Token $script:OperatorTokenReviewer

    # 演练 4：解除不覆盖用户安静。
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',true,true,now()+interval '2 hours',now(),'balanced') on conflict (session_id) do nothing" -f $sessionId, $matchA) | Out-Null
    $proactivePause = (@(($(
                Invoke-Op -Path '/v1/admin/operator/safety-pauses' -Body (Pause-Body $matchA @('proactive'))).Json).items)[0]).pause_id
    $released = Release-Pause -PauseID $proactivePause
    Check '演练4 主动表达已解除' ($released.Status -eq 200) ('状态 ' + $released.Status)
    $row = Invoke-Sql ("select quiet::text || ',' || text_only::text from app.watch_sessions where session_id='{0}'" -f $sessionId)
    Check '演练4 用户安静与仅文字未被改写' ($row -eq 'true,true') ('quiet,text_only=' + $row)
    $safetyA = Invoke-Api -Base $factsBase -Method GET -Path "/v1/matches/$matchA/safety"
    Check '演练4 解除后三项均为 false' ($safetyA.Json.voice -eq $false -and $safetyA.Json.action -eq $false -and $safetyA.Json.proactive -eq $false) `
        ('voice={0} action={1} proactive={2}' -f $safetyA.Json.voice, $safetyA.Json.action, $safetyA.Json.proactive)

    # 演练 5：暂停不产生用户资料字段。
    $userCols = Invoke-Sql @"
select count(*) from information_schema.columns
where table_schema='app' and table_name in ('operator_safety_pause','operator_safety_version')
  and (column_name like '%session%' or column_name like '%user%'
       or column_name like '%observation%' or column_name like '%device%')
"@
    Check '演练5 暂停表不含用户资料列' ($userCols -eq '0') ('匹配列数 ' + $userCols)
    $obsAfter = Invoke-Sql 'select count(*) from app.user_observations'
    Check '演练5 暂停未写入用户观察' ($obsAfter -eq $obsBefore) ('{0} -> {1}' -f $obsBefore, $obsAfter)
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    foreach ($m in @($matchA, $matchB)) {
        try { Invoke-Sql ("delete from app.operator_safety_pause where match_id='{0}'" -f $m) | Out-Null } catch { }
        try { Invoke-Sql ("delete from app.operator_safety_version where scope='match' and match_id='{0}'" -f $m) | Out-Null } catch { }
    }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    foreach ($m in @($matchA, $matchB)) {
        try { Invoke-Sql ("delete from app.matches where match_id='{0}'" -f $m) | Out-Null } catch { }
    }
    Clear-OperatorMode
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'safety-reverse' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
