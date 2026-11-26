#Requires -Version 7.0
<#
.SYNOPSIS
    F2 场景：同一 operation_id 重复候选只生效一次。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
Initialize-ScheduleScenario
Reset-FixtureData
Build-Facts

$baseFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $baseFixture
Check '赛程 fixture 就绪' ($code -eq 0) ("exit=" + $code)
Reset-LedgerForMatch 'match-demo-001'

$candidate = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json'
$code = Invoke-Candidate $candidate
Check '首次应用成功' ($code -eq 0) ("exit=" + $code)
$id = Get-MatchID 'match-demo-001'
$entriesBefore = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
$snapshotBefore = Invoke-Sql ("select count(*) from app.match_snapshots where match_id='$id'")

$code = Invoke-Candidate $candidate
Check '重复应用不报错' ($code -eq 0) ("exit=" + $code)
$entriesAfter = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
$snapshotAfter = Invoke-Sql ("select count(*) from app.match_snapshots where match_id='$id'")

Check '账本不重复' ($entriesBefore -eq $entriesAfter -and $entriesAfter -eq '2') ($entriesBefore + ' -> ' + $entriesAfter)
Check '快照不重复' ($snapshotBefore -eq $snapshotAfter) ($snapshotBefore + ' -> ' + $snapshotAfter)

$invalid = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/invalid-goal.json'
$code = Invoke-Candidate $invalid
$rejected = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='rejected'")
$snapshotAfterInvalid = Invoke-Sql ("select count(*) from app.match_snapshots where match_id='$id'")
Check '非法候选被拒绝且不投影' (($code -eq 0) -and ($rejected -eq '1') -and ($snapshotAfterInvalid -eq $snapshotBefore)) ("rejected=" + $rejected)

$failed = Write-ScenarioResult -Name 'duplicate-candidate' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
