#Requires -Version 7.0
<#
.SYNOPSIS
    OC3 场景：五条发布门槛各自的反例。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

function New-SubmittedDraft {
    param([string]$Base, [string]$Match, [string]$Candidate)
    $env:OPERATOR_TOKEN = $script:OperatorTokenLead
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $Match -Candidate $Candidate -Reason '门槛反例' -Base $Base 2>&1 | Out-String
    $draftID = ($out | ConvertFrom-Json).draft_id
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action submit -DraftID $draftID -ExpectedRevision 1 -Base $Base 2>&1 | Out-String
    return $draftID
}

function Invoke-Publish {
    param([string]$Base, [string]$Draft, [int]$SnapshotVersion = 0, [string]$Token = '')
    $env:OPERATOR_TOKEN = if ([string]::IsNullOrWhiteSpace($Token)) { $script:OperatorTokenReviewer } else { $Token }
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $Draft -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion $SnapshotVersion `
        -ReasonCategory source_confirmed -Base $Base 2>&1 | Out-String
    return $out
}

Initialize-ScheduleScenario
Clear-FixtureDependents
Reset-FixtureData
Build-Facts

$fixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $fixture
Check '赛程 fixture 就绪' ($code -eq 0) ('exit=' + $code)
$id = Get-MatchID 'match-demo-001'
if ([string]::IsNullOrWhiteSpace($id)) { Check '演练场次存在' $false; exit 1 }

Reset-OperatorData $id
$null = New-OperatorRoster $id
$env:OPERATOR_TOKEN = $script:OperatorTokenLead

$candidate = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json'
$code = Invoke-Candidate $candidate
Check '候选应用成功' ($code -eq 0) ('exit=' + $code)
$candidateID = Invoke-Sql ("select entry_id from app.fact_ledger_entries where match_id='$id' and entry_type='candidate' order by position limit 1")

$svc = Start-Facts 18104
try {
    # 1) 场次未运行
    $d1 = New-SubmittedDraft -Base $svc.Base -Match $id -Candidate $candidateID
    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $out = Invoke-Publish -Base $svc.Base -Draft $d1
    Check '未运行时发布被拒（match_collected）' ($out -match 'match_collected') $out

    # 场次进入运行中，供后续门槛使用
    $env:OPERATOR_TOKEN = $script:OperatorTokenLead
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-match.ps1') `
        -Match $id -State running -ExpectedVersion 0 -Base $svc.Base 2>&1

    # 2) 来源被停止
    $d2 = New-SubmittedDraft -Base $svc.Base -Match $id -Candidate $candidateID
    Invoke-Sql "update app.fact_sources set state='stopped' where source_id='demo-events'" | Out-Null
    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $out = Invoke-Publish -Base $svc.Base -Draft $d2
    Check '来源停用时发布被拒（invalid_source）' ($out -match 'invalid_source') $out
    Invoke-Sql "update app.fact_sources set state='active' where source_id='demo-events'" | Out-Null

    # 3) 槽位存在 open 冲突
    $d3 = New-SubmittedDraft -Base $svc.Base -Match $id -Candidate $candidateID
    Invoke-Sql ("insert into app.conflict_clusters (cluster_id, match_id, slot, status, strategy) values ('oc-gate-conflict','$id','goal_event','waiting','manual') on conflict do nothing") | Out-Null
    $out = Invoke-Publish -Base $svc.Base -Draft $d3
    Check '冲突未处理时发布被拒（conflict_open）' ($out -match 'conflict_open') $out
    Invoke-Sql "delete from app.conflict_clusters where cluster_id='oc-gate-conflict'" | Out-Null

    # 4) 快照版本不符
    $d4 = New-SubmittedDraft -Base $svc.Base -Match $id -Candidate $candidateID
    $out = Invoke-Publish -Base $svc.Base -Draft $d4 -SnapshotVersion 99
    Check '快照版本不符时发布被拒（stale_revision）' ($out -match 'stale_revision') $out

    $confirmed = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
    Check '四种反例都未产生确认' ([int]$confirmed -eq 0) ('confirmed=' + $confirmed)
} finally {
    Stop-Facts $svc
}

# 5) 自审自批：同一人同时具备编辑与复核角色
Clear-OperatorMode
$null = New-OperatorRoster $id -SelfReview
$env:OPERATOR_TOKEN = $script:OperatorTokenLead
$selfSvc = Start-Facts 18105
try {
    $d5 = New-SubmittedDraft -Base $selfSvc.Base -Match $id -Candidate $candidateID
    $out = Invoke-Publish -Base $selfSvc.Base -Draft $d5 -Token $script:OperatorTokenLead
    Check '复核人等于创建人时发布被拒（not_authorized）' ($out -match 'not_authorized') $out
} finally {
    Stop-Facts $selfSvc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'publish-gates' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
