#Requires -Version 7.0
<#
.SYNOPSIS
    OC5 场景：更正已发布事实，快照更新且旧值不再有效。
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

$svc = Start-Facts 18108
try {
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '更正演练' -Base $svc.Base 2>&1 | Out-String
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
    Check '已发布确认条目存在' (-not [string]::IsNullOrWhiteSpace($entryID)) ('entry=' + $entryID)

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-correction.ps1') `
        -Entry $entryID -Payload '{"team":"home","minute":65,"player":"测试前锋","event_key":"evt-goal-1"}' `
        -ExpectedSnapshotVersion 1 -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    $change = $out | ConvertFrom-Json
    Check '更正成功' ($change.completeness -eq 'corrected') $out

    $snap = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/snapshot"
    Check '更正后版本递增' ($snap.Json.version -ge 2) ('version=' + $snap.Json.version)
    Check '更正后比分仍为 1:0' ($snap.Json.score_home -eq 1 -and $snap.Json.score_away -eq 0) ('score=' + $snap.Json.score_home + ':' + $snap.Json.score_away)

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-correction.ps1') `
        -Entry $entryID -Payload '{"team":"home","minute":66,"player":"测试前锋","event_key":"evt-goal-1"}' `
        -ExpectedSnapshotVersion $snap.Json.version -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    Check '同一目标二次更正被拒' ($out -match 'transition_not_allowed') ('raw=' + $out.Trim())
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'correction-invalidates' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
