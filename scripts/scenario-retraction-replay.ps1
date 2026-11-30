#Requires -Version 7.0
<#
.SYNOPSIS
    OC5 场景：撤回已发布进球后，回放与读取路径都不再出现旧值。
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

$svc = Start-Facts 18109
try {
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '撤回演练' -Base $svc.Base 2>&1 | Out-String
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
    $snapBefore = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/snapshot"
    Check '撤回前比分为 1:0' ($snapBefore.Json.score_home -eq 1) ('score=' + $snapBefore.Json.score_home)

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-retraction.ps1') `
        -Entry $entryID -ExpectedSnapshotVersion $snapBefore.Json.version `
        -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    $change = $out | ConvertFrom-Json
    Check '撤回成功' ($change.completeness -eq 'retracted') $out

    $snap = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/snapshot"
    Check '撤回后比分回退为 0:0' ($snap.Json.score_home -eq 0 -and $snap.Json.score_away -eq 0) ('score=' + $snap.Json.score_home + ':' + $snap.Json.score_away)
    Check '撤回后完整性为 retracted' ($snap.Json.completeness -eq 'retracted') $snap.Json.completeness

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-retraction.ps1') `
        -Entry $entryID -ExpectedSnapshotVersion $snap.Json.version `
        -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    Check '重复撤回被拒' ($out -match 'already_retracted') ('raw=' + $out.Trim())
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'retraction-replay' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
