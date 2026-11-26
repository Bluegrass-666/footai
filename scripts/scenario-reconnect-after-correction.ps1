#Requires -Version 7.0
<#
.SYNOPSIS
    F4 场景：进球更正后快照标 corrected，重连读取不复活旧值。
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
$versionBefore = [int](Get-SnapshotField $id 'version')

$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-correct.json')
Check '更正应用成功' ($code -eq 0) ("exit=" + $code)

$corrected = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='corrected'")
Check '追加一条更正条目' ($corrected -eq '1') ("corrected=" + $corrected)
$related = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='corrected' and related_entry_id is not null")
Check '更正条目关联原确认' ($related -eq '1') ("related=" + $related)
$payloadMinute = Invoke-Sql ("select payload->>'minute' from app.fact_ledger_entries where match_id='$id' and entry_type='corrected'")
Check '更正条目载荷为新值' ($payloadMinute -eq '64') ("minute=" + $payloadMinute)
$confirmedPayloadMinute = Invoke-Sql ("select payload->>'minute' from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
Check '原确认条目未被改写' ($confirmedPayloadMinute -eq '63') ("minute=" + $confirmedPayloadMinute)

Check '更正后比分仍为 1:0' ((Get-SnapshotField $id 'score_home') -eq '1' -and (Get-SnapshotField $id 'score_away') -eq '0') `
    ("score=" + (Get-SnapshotField $id 'score_home') + ':' + (Get-SnapshotField $id 'score_away'))
Check '快照标 corrected' ((Get-SnapshotField $id 'completeness') -eq 'corrected') (Get-SnapshotField $id 'completeness')
$versionAfter = [int](Get-SnapshotField $id 'version')
Check '快照版本单调递增' ($versionAfter -gt $versionBefore) ($versionBefore.ToString() + ' -> ' + $versionAfter.ToString())
$oldVersions = Invoke-Sql ("select count(*) from app.match_snapshots where match_id='$id'")
Check '旧版本快照保留' ([int]$oldVersions -ge 2) ("versions=" + $oldVersions)

$replay = Invoke-Replay -Match 'match-demo-001'
Check '回放结果与已写快照一致' ($null -ne $replay -and $replay.completeness -eq 'corrected' -and `
        $replay.score_home -eq 1 -and $replay.score_away -eq 0) `
    (('{0} {1}:{2}' -f $replay.completeness, $replay.score_home, $replay.score_away))

# 重连：重启服务后重新读取，旧值不得复活
$svc = Start-Facts 18100
try {
    $r = Invoke-Api $svc.Base 'GET' "/v1/matches/$id/snapshot"
    Check '重连后比分仍为 1:0' ($r.Json.score_home -eq 1 -and $r.Json.score_away -eq 0) `
        ("score=" + $r.Json.score_home + ':' + $r.Json.score_away)
    Check '重连后状态为 corrected' ($r.Json.completeness -eq 'corrected') $r.Json.completeness
    Check '重连后 note 说明已更正' ($r.Json.note -like '*更正*') $r.Json.note
    Check '重连返回最新版本' ($r.Json.version -eq $versionAfter) ("version=" + $r.Json.version)
} finally {
    Stop-Facts $svc
}

# 再启动一次，模拟第二次重连
$svc2 = Start-Facts 18101
try {
    $r2 = Invoke-Api $svc2.Base 'GET' "/v1/matches/$id/snapshot"
    Check '二次重连不复活旧值' ($r2.Json.completeness -eq 'corrected' -and $r2.Json.score_home -eq 1) `
        ("{0} {1}:{2}" -f $r2.Json.completeness, $r2.Json.score_home, $r2.Json.score_away)
} finally {
    Stop-Facts $svc2
}

$failed = Write-ScenarioResult -Name 'reconnect-after-correction' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
