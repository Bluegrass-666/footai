#Requires -Version 7.0
<#
.SYNOPSIS
    OC5 场景：审计能重建一次发布与更正的责任链，且不含用户资料。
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
Check '候选应用成功' ($code -eq 0) ('exit=' + $code)
$candidateID = Invoke-Sql ("select entry_id from app.fact_ledger_entries where match_id='$id' and entry_type='candidate' order by position limit 1")

$svc = Start-Facts 18110
try {
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '审计演练' -Base $svc.Base 2>&1 | Out-String
    $draftID = ($out | ConvertFrom-Json).draft_id
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action submit -DraftID $draftID -ExpectedRevision 1 -Base $svc.Base 2>&1
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-match.ps1') `
        -Match $id -State running -ExpectedVersion 0 -Base $svc.Base 2>&1

    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion 0 `
        -ReasonCategory source_confirmed -Base $svc.Base 2>&1
    $entryID = Invoke-Sql ("select entry_id from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed' order by position desc limit 1")
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-correction.ps1') `
        -Entry $entryID -Payload '{"team":"home","minute":65,"player":"测试前锋","event_key":"evt-goal-1"}' `
        -ExpectedSnapshotVersion 1 -ReasonCategory source_confirmed -Base $svc.Base 2>&1

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-audit.ps1') `
        -Match $id -Base $svc.Base 2>&1 | Out-String
    $audit = $out | ConvertFrom-Json
    Check '审计可读取' ($audit.count -ge 2) ('count=' + $audit.count)

    $actions = @($audit.items | ForEach-Object { $_.action })
    Check '包含发布记录' ($actions -contains 'review.publish') ($actions -join ',')
    Check '包含更正记录' ($actions -contains 'fact.correct') ($actions -join ',')

    $first = @($audit.items | Where-Object { $_.action -eq 'review.publish' })[0]
    Check '记录操作者与角色' (-not [string]::IsNullOrWhiteSpace($first.operator_id) -and -not [string]::IsNullOrWhiteSpace($first.operator_role)) ($first.operator_id + '/' + $first.operator_role)
    Check '记录责任对象与理由' (-not [string]::IsNullOrWhiteSpace($first.object_id) -and -not [string]::IsNullOrWhiteSpace($first.reason_category)) ($first.object_id + '/' + $first.reason_category)

    Check '不含用户会话字段' ($out -notmatch 'session_id' -and $out -notmatch 'user_id' -and $out -notmatch 'transcript') 'ok'
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'audit-reconstruct' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
