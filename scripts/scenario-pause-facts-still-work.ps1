#Requires -Version 7.0
<#
.SYNOPSIS
    SP3 场景：暂停期间事实发布、更正与用户文字路径仍可用。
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

$svc = Start-Facts 18114
try {
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $id -Targets voice,action -ReasonCategory safety -ReasonText '暂停事实不受影响' `
        -Base $svc.Base 2>&1 | Out-String
    Check '暂停请求成功' ($out -match '"voice"') ('raw=' + $out.Trim())
    $safety = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/safety"
    Check '声音与动作已暂停' ($safety.Json.voice -eq $true -and $safety.Json.action -eq $true) 'ok'

    $env:OPERATOR_TOKEN = $script:OperatorTokenLead
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '暂停期间发布' -Base $svc.Base 2>&1 | Out-String
    $draftID = ($out | ConvertFrom-Json).draft_id
    Check '暂停期间仍可建草稿' (-not [string]::IsNullOrWhiteSpace($draftID)) $out

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action submit -DraftID $draftID -ExpectedRevision 1 -Base $svc.Base 2>&1 | Out-String
    Check '暂停期间仍可提交复核' (($out | ConvertFrom-Json).status -eq 'awaiting_review') $out

    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-match.ps1') `
        -Match $id -State running -ExpectedVersion 0 -Base $svc.Base 2>&1
    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion 0 `
        -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    Check '暂停期间仍可发布' (($out | ConvertFrom-Json).draft.status -eq 'published') $out

    $snap = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/snapshot"
    Check '快照照常推进' ($snap.Status -eq 200 -and $snap.Json.score_home -eq 1) ('status=' + $snap.Status + ' score=' + $snap.Json.score_home)
    Check '发布不解除暂停' ($snap.Json.safety.voice -eq $true) ('voice=' + $snap.Json.safety.voice)

    $entryID = Invoke-Sql ("select entry_id from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed' order by position desc limit 1")
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-correction.ps1') `
        -Entry $entryID -Payload '{"team":"home","minute":65,"player":"测试前锋","event_key":"evt-goal-1"}' `
        -ExpectedSnapshotVersion $snap.Json.version -ReasonCategory source_confirmed -Base $svc.Base 2>&1 | Out-String
    Check '暂停期间仍可更正' ($out -match 'corrected') ('raw=' + $out.Trim())
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'pause-facts-still-work' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
