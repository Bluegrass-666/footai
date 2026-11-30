#Requires -Version 7.0
<#
.SYNOPSIS
    OC3 场景：等待中的草稿不改变快照，也不产生公共可见结果。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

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
Check '运营模式下候选应用成功' ($code -eq 0) ('exit=' + $code)
$candidateID = Invoke-Sql ("select entry_id from app.fact_ledger_entries where match_id='$id' and entry_type='candidate' order by position limit 1")

$svc = Start-Facts 18101
try {
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '资料不足，先等待' -Base $svc.Base 2>&1 | Out-String
    $draftID = ($out | ConvertFrom-Json).draft_id
    Check '草稿创建成功' (-not [string]::IsNullOrWhiteSpace($draftID)) $out

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action submit -DraftID $draftID -ExpectedRevision 1 -Base $svc.Base 2>&1 | Out-String
    Check '提交复核成功' (($out | ConvertFrom-Json).status -eq 'awaiting_review') $out

    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision wait -ExpectedRevision 2 -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    Check '决定等待成功' (($out | ConvertFrom-Json).draft.status -eq 'waiting') $out

    $snapVersion = Invoke-Sql ("select coalesce(max(version),0) from app.match_snapshots where match_id='$id'")
    Check '等待不产生快照版本' ([int]$snapVersion -eq 0) ('version=' + $snapVersion)

    $confirmed = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
    Check '等待不产生确认条目' ([int]$confirmed -eq 0) ('confirmed=' + $confirmed)

    $snap = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/snapshot"
    Check '用户端读取不到新状态' ($snap.Status -eq 404) ('status=' + $snap.Status)
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'draft-no-event' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
