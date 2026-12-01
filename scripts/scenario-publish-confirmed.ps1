#Requires -Version 7.0
<#
.SYNOPSIS
    OC3 场景：独立复核后发布，快照出现 1:0 与 confirmed。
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

$svc = Start-Facts 18100
try {
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '单一来源进球' -Base $svc.Base 2>&1 | Out-String
    $draft = $out | ConvertFrom-Json
    $draftID = $draft.draft_id
    Check '草稿创建成功' ($null -ne $draftID) ('raw=' + ($out.Trim()))

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action submit -DraftID $draftID -ExpectedRevision 1 -Base $svc.Base 2>&1 | Out-String
    Check '提交复核成功' (($out | ConvertFrom-Json).status -eq 'awaiting_review') $out

    # 场次必须先进入运行中，否则发布被拒绝。
    $env:OPERATOR_TOKEN = $script:OperatorTokenLead
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-match.ps1') `
        -Match $id -State running -ExpectedVersion 0 -Base $svc.Base 2>&1 | Out-String
    Check '场次进入运行中' (($out | ConvertFrom-Json).state -eq 'running') $out

    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion 0 `
        -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    $result = $out | ConvertFrom-Json
    Check '发布成功' ($result.draft.status -eq 'published') $out

    $snap = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/snapshot"
    Check '快照可读' ($snap.Status -eq 200) ('status=' + $snap.Status)
    Check '比分为 1:0' ($snap.Json.score_home -eq 1 -and $snap.Json.score_away -eq 0) ('score=' + $snap.Json.score_home + ':' + $snap.Json.score_away)
    Check '完整性为 confirmed' ($snap.Json.completeness -eq 'confirmed') $snap.Json.completeness

    $confirmed = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
    Check '只产生一条确认' ([int]$confirmed -eq 1) ('confirmed=' + $confirmed)
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'publish-confirmed' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
