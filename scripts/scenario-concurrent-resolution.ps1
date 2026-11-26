#Requires -Version 7.0
<#
.SYNOPSIS
    F3 场景：两个裁决并发提交，只有一个生效，另一个收到 409。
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

$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json')
Check '主队进球确认成功' ($code -eq 0) ("exit=" + $code)
$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-conflict.json')
Check '互斥候选进入等待' ($code -eq 0) ("exit=" + $code)

$clusterID = Get-OpenCluster $id
Check '存在等待中的冲突簇' (-not [string]::IsNullOrWhiteSpace($clusterID)) ("cluster=" + $clusterID)
$entryID = Get-ClusterCandidate $clusterID

Set-AdminToken | Out-Null
$token = $env:LEDGER_ADMIN_TOKEN
$svc = Start-Facts 18098
try {
    $baseUrl = $svc.Base
    $results = @('accept', 'reject') | ForEach-Object -ThrottleLimit 2 -Parallel {
        $decision = $_
        $body = @{ decision = $decision; entry_id = $using:entryID } | ConvertTo-Json -Compress
        $uri = $using:baseUrl + '/v1/admin/fact-conflicts/' + $using:clusterID + '/decisions'
        try {
            $resp = Invoke-WebRequest -Uri $uri -Method POST `
                -Headers @{ 'X-Admin-Token' = $using:token; 'Idempotency-Key' = ('drill-concurrent-' + $decision) } `
                -ContentType 'application/json; charset=utf-8' -Body $body `
                -SkipHttpErrorCheck -TimeoutSec 20
            [pscustomobject]@{ Decision = $decision; Status = [int]$resp.StatusCode }
        } catch {
            [pscustomobject]@{ Decision = $decision; Status = -1 }
        }
    }

    $ok = @($results | Where-Object { $_.Status -eq 200 })
    $blocked = @($results | Where-Object { $_.Status -eq 409 })
    Check '只有一个裁决生效' ($ok.Count -eq 1) (($results | ForEach-Object { $_.Decision + '=' + $_.Status }) -join ', ')
    Check '另一个收到 409' ($blocked.Count -eq 1) (($results | ForEach-Object { $_.Decision + '=' + $_.Status }) -join ', ')
    Check '没有请求异常退出' (@($results | Where-Object { $_.Status -eq -1 }).Count -eq 0) (($results | ForEach-Object { $_.Decision + '=' + $_.Status }) -join ', ')

    $decisions = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='decision'")
    Check '只追加一条裁决条目' ($decisions -eq '1') ("decisions=" + $decisions)
    $clusterStatus = Invoke-Sql ("select status from app.conflict_clusters where cluster_id='$clusterID'")
    Check '冲突簇收敛为 resolved' ($clusterStatus -eq 'resolved') $clusterStatus

    $r = Invoke-Api $svc.Base 'GET' "/v1/matches/$id/snapshot"
    $winner = $ok[0].Decision
    if ($winner -eq 'accept') {
        Check '用户端只有一个连续状态（接受：客队得分）' `
            ($r.Json.completeness -eq 'confirmed' -and $r.Json.score_home -eq 0 -and $r.Json.score_away -eq 1) `
            ("score=" + $r.Json.score_home + ':' + $r.Json.score_away + ' ' + $r.Json.completeness)
    } else {
        Check '用户端只有一个连续状态（拒绝：主队得分）' `
            ($r.Json.completeness -eq 'confirmed' -and $r.Json.score_home -eq 1 -and $r.Json.score_away -eq 0) `
            ("score=" + $r.Json.score_home + ':' + $r.Json.score_away + ' ' + $r.Json.completeness)
    }
    Check '快照版本单调递增' ($r.Json.ledger_position -ge 3) ("pos=" + $r.Json.ledger_position)
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'concurrent-resolution' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
