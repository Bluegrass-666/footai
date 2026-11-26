#Requires -Version 7.0
<#
.SYNOPSIS
    F3 场景：互斥进球建立冲突簇，用户只看到确认中，裁决后比分归属改变。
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
$id = Get-MatchID 'match-demo-001'

$homeFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json'
$code = Invoke-Candidate $homeFixture
Check '主队进球确认成功' ($code -eq 0) ("exit=" + $code)
Check '初始比分为 1:0' ((Get-SnapshotField $id 'score_home') -eq '1' -and (Get-SnapshotField $id 'score_away') -eq '0') `
    ("score=" + (Get-SnapshotField $id 'score_home') + ':' + (Get-SnapshotField $id 'score_away'))

# 同一 event_key、不同队伍 = 互斥解释
$conflict = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-conflict.json'
$code = Invoke-Candidate $conflict
Check '互斥候选应用成功' ($code -eq 0) ("exit=" + $code)

$clusters = Invoke-Sql ("select count(*) from app.conflict_clusters where match_id='$id' and status='waiting'")
Check '建立等待中的冲突簇' ($clusters -eq '1') ("clusters=" + $clusters)
$clusterID = Get-OpenCluster $id
$members = Invoke-Sql ("select count(*) from app.conflict_members where cluster_id='$clusterID'")
Check '簇内引用两名成员' ($members -eq '2') ("members=" + $members)
$confirmed = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and slot='goal_event' and entry_type='confirmed'")
Check '冲突时不追加确认' ($confirmed -eq '1') ("confirmed=" + $confirmed)

Check '快照标记 conflicted' ((Get-SnapshotField $id 'completeness') -eq 'conflicted') (Get-SnapshotField $id 'completeness')
Check '快照保留最后确认比分' ((Get-SnapshotField $id 'score_home') -eq '1' -and (Get-SnapshotField $id 'score_away') -eq '0') `
    ("score=" + (Get-SnapshotField $id 'score_home') + ':' + (Get-SnapshotField $id 'score_away'))
Check 'note 已写入' ((Invoke-Sql ("select count(*) from app.match_snapshots where match_id='$id' and note is not null and length(note) > 0")) -eq '1') (Get-SnapshotField $id 'note')

Set-AdminToken | Out-Null
$svc = Start-Facts 18097
try {
    $r = Invoke-Api $svc.Base 'GET' "/v1/matches/$id/snapshot"
    Check '用户端可读冲突快照' ($r.Status -eq 200) ("status=" + $r.Status)
    Check '用户端状态为 conflicted' ($r.Json.completeness -eq 'conflicted') $r.Json.completeness
    Check '用户端比分不采用互斥候选' ($r.Json.score_home -eq 1 -and $r.Json.score_away -eq 0) `
        ("score=" + $r.Json.score_home + ':' + $r.Json.score_away)
    Check '用户端不暴露候选与来源' ($r.Raw -notmatch 'candidate' -and $r.Raw -notmatch 'source_id' -and $r.Raw -notmatch 'members') '公开快照字段'
    Check '用户端 note 说明确认中' ($r.Json.note -like '*确认中*') $r.Json.note

    $entryID = Get-ClusterCandidate $clusterID
    $code = Invoke-Resolve -ClusterID $clusterID -Decision 'accept' -EntryID $entryID -Base $svc.Base `
        -Reason '演练：接受客队解释' -IdempotencyKey 'drill-conflict-accept-1'
    Check '裁决接口返回 200' ($code -eq 0) ("exit=" + $code)

    $r2 = Invoke-Api $svc.Base 'GET' "/v1/matches/$id/snapshot"
    Check '裁决后比分归到客队' ($r2.Json.score_home -eq 0 -and $r2.Json.score_away -eq 1) `
        ("score=" + $r2.Json.score_home + ':' + $r2.Json.score_away)
    Check '裁决后状态回到 confirmed' ($r2.Json.completeness -eq 'confirmed') $r2.Json.completeness
    $retracted = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='retracted'")
    Check '被取代的旧确认已撤回' ($retracted -eq '1') ("retracted=" + $retracted)

    $clusterStatus = Invoke-Sql ("select status from app.conflict_clusters where cluster_id='$clusterID'")
    Check '冲突簇已关闭' ($clusterStatus -eq 'resolved') $clusterStatus

    $before = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
    $code = Invoke-Resolve -ClusterID $clusterID -Decision 'accept' -EntryID $entryID -Base $svc.Base `
        -Reason '演练：接受客队解释' -IdempotencyKey 'drill-conflict-accept-1'
    $after = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
    Check '同幂等键重放不新增条目' (($code -eq 0) -and ($before -eq $after)) ($before + ' -> ' + $after)

    $bad = Invoke-Admin -Base $svc.Base -Method 'POST' -Path ("/v1/admin/fact-conflicts/$clusterID/decisions") `
        -Body @{ decision = 'reject'; entry_id = $entryID } -IdempotencyKey 'drill-conflict-reject-after' -Token 'wrong-token'
    Check '错误 token 返回 404' ($bad.Status -eq 404) ("status=" + $bad.Status)

    $twice = Invoke-Admin -Base $svc.Base -Method 'POST' -Path ("/v1/admin/fact-conflicts/$clusterID/decisions") `
        -Body @{ decision = 'reject'; entry_id = $entryID } -IdempotencyKey 'drill-conflict-second'
    Check '重复裁决返回 409' ($twice.Status -eq 409) ("status=" + $twice.Status)
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'score-conflict' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
