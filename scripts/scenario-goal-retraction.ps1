#Requires -Version 7.0
<#
.SYNOPSIS
    F4 场景：撤回已确认进球后比分回退，账本保留原条目，回放结果一致。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
Initialize-ScheduleScenario
Reset-FixtureData
Build-Facts

$code = Invoke-Refresh (Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json')
Check '赛程 fixture 就绪' ($code -eq 0) ("exit=" + $code)
Reset-LedgerForMatch 'match-demo-001'
$id = Get-MatchID 'match-demo-001'

$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json')
Check '主队进球确认成功' ($code -eq 0) ("exit=" + $code)
$before = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
Check '撤回前比分 1:0' ((Get-SnapshotField $id 'score_home') -eq '1' -and (Get-SnapshotField $id 'score_away') -eq '0') `
    ("score=" + (Get-SnapshotField $id 'score_home') + ':' + (Get-SnapshotField $id 'score_away'))
$versionBefore = [int](Get-SnapshotField $id 'version')

$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-retract.json')
Check '撤回应用成功' ($code -eq 0) ("exit=" + $code)

$after = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
Check '只追加一条撤回条目' ([int]$after -eq ([int]$before + 1)) ($before + ' -> ' + $after)
$retracted = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='retracted'")
Check '撤回条目指向原确认' ($retracted -eq '1') ("retracted=" + $retracted)
$confirmedKept = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
Check '原确认条目保留' ($confirmedKept -eq '1') ("confirmed=" + $confirmedKept)

Check '撤回后比分回退为 0:0' ((Get-SnapshotField $id 'score_home') -eq '0' -and (Get-SnapshotField $id 'score_away') -eq '0') `
    ("score=" + (Get-SnapshotField $id 'score_home') + ':' + (Get-SnapshotField $id 'score_away'))
Check '快照标 retracted' ((Get-SnapshotField $id 'completeness') -eq 'retracted') (Get-SnapshotField $id 'completeness')
$versionAfter = [int](Get-SnapshotField $id 'version')
Check '快照版本单调递增' ($versionAfter -gt $versionBefore) ($versionBefore.ToString() + ' -> ' + $versionAfter.ToString())

$replay1 = Invoke-Replay -Match 'match-demo-001'
Check '回放可执行' ($null -ne $replay1) 'ledger-replay'
$replay2 = Invoke-Replay -Match 'match-demo-001'
Check '两次回放结果一致' ($null -ne $replay2 -and $replay1.completeness -eq $replay2.completeness -and `
        $replay1.score_home -eq $replay2.score_home -and $replay1.score_away -eq $replay2.score_away -and `
        $replay1.ledger_position -eq $replay2.ledger_position) `
    (('{0} {1}:{2} p{3}' -f $replay1.completeness, $replay1.score_home, $replay1.score_away, $replay1.ledger_position))
Check '回放与已写快照一致' ($replay1.completeness -eq (Get-SnapshotField $id 'completeness') -and `
        $replay1.score_home.ToString() -eq (Get-SnapshotField $id 'score_home')) `
    (('replay={0} stored={1}' -f $replay1.completeness, (Get-SnapshotField $id 'completeness')))

$past = Invoke-Replay -Match 'match-demo-001' -Position ([int64]2)
Check '撤回前位置仍回放出 1:0' ($null -ne $past -and $past.score_home -eq 1 -and $past.score_away -eq 0) `
    ($past.score_home.ToString() + ':' + $past.score_away.ToString())

$svc = Start-Facts 18099
try {
    $r = Invoke-Api $svc.Base 'GET' "/v1/matches/$id/snapshot"
    Check '用户端读到回退后的比分' ($r.Json.score_home -eq 0 -and $r.Json.score_away -eq 0) `
        ("score=" + $r.Json.score_home + ':' + $r.Json.score_away)
    Check '用户端状态为 retracted' ($r.Json.completeness -eq 'retracted') $r.Json.completeness
    Check '用户端 note 说明已撤回' ($r.Json.note -like '*撤回*') $r.Json.note
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'goal-retraction' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
