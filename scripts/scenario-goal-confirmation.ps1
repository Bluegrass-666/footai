#Requires -Version 7.0
<#
.SYNOPSIS
    F2 场景：已确认进球生成 1:0 快照。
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
Check '候选应用成功' ($code -eq 0) ("exit=" + $code)

$id = Get-MatchID 'match-demo-001'
$entries = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
Check '账本追加候选与确认两条' ($entries -eq '2') ("rows=" + $entries)

$svc = Start-Facts 18096
try {
    $r = Invoke-Api $svc.Base 'GET' "/v1/matches/$id/snapshot"
    Check '快照可读' ($r.Status -eq 200)
    Check '比分为 1:0' ($r.Json.score_home -eq 1 -and $r.Json.score_away -eq 0) ("score=" + $r.Json.score_home + ':' + $r.Json.score_away)
    Check '完整性为 confirmed' ($r.Json.completeness -eq 'confirmed') $r.Json.completeness
    Check '快照带账本位置' ($r.Json.ledger_position -ge 1) ("pos=" + $r.Json.ledger_position)
    Check '状态为 confirmed' ($r.Json.state -eq 'confirmed') $r.Json.state
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'goal-confirmation' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
