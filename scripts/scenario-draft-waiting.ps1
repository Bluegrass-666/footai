#Requires -Version 7.0
<#
.SYNOPSIS
    OC3 场景：单一来源进球停在草稿与等待，用户端无变化。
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

$confirmed = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
Check '运营模式不自动确认' ([int]$confirmed -eq 0) ('confirmed=' + $confirmed)
$entries = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='candidate'")
Check '候选已记录' ([int]$entries -eq 1) ('candidates=' + $entries)

$candidateID = Invoke-Sql ("select entry_id from app.fact_ledger_entries where match_id='$id' and entry_type='candidate' order by position limit 1")

$svc = Start-Facts 18099
try {
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '单一来源进球，等待复核' -Base $svc.Base 2>&1 | Out-String
    $draft = $out | ConvertFrom-Json
    Check '草稿创建成功' ($null -ne $draft.draft_id) ('raw=' + ($out.Trim()))
    $draftID = $draft.draft_id

    $snapBefore = Invoke-Sql ("select coalesce(max(version),0) from app.match_snapshots where match_id='$id'")
    Check '草稿未改变快照' ([int]$snapBefore -eq 0) ('version=' + $snapBefore)

    # 重复创建：同一 (场次, client_draft_id) 返回原草稿
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -ClientDraftID 'dup-1' -Reason '重复创建' -Base $svc.Base 2>&1 | Out-String
    $first = ($out | ConvertFrom-Json).draft_id
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -ClientDraftID 'dup-1' -Reason '重复创建' -Base $svc.Base 2>&1 | Out-String
    $second = ($out | ConvertFrom-Json).draft_id
    Check '重复创建返回原草稿' ($first -eq $second -and -not [string]::IsNullOrWhiteSpace($first)) ('first=' + $first + ' second=' + $second)

    # 无候选条目：422 invalid_source
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate 'no-such-candidate' -Reason '非法候选' -Base $svc.Base 2>&1 | Out-String
    Check '无候选条目被拒绝' ($out -match 'invalid_source') ('raw=' + $out.Trim())

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action submit -DraftID $draftID -ExpectedRevision 1 -Base $svc.Base 2>&1 | Out-String
    $submitted = $out | ConvertFrom-Json
    Check '提交后进入待复核' ($submitted.status -eq 'awaiting_review') ('status=' + $submitted.status)

    $published = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
    Check '待复核仍无确认条目' ([int]$published -eq 0) ('confirmed=' + $published)

    $snapAfter = Invoke-Sql ("select coalesce(max(version),0) from app.match_snapshots where match_id='$id'")
    Check '待复核未改变快照' ([int]$snapAfter -eq 0) ('version=' + $snapAfter)
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'draft-waiting' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
