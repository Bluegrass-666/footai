#Requires -Version 7.0
<#
.SYNOPSIS
    I3 场景：许可过期后停止消费。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
Initialize-ScheduleScenario
Reset-SourceHealth
Build-Facts

$baseFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $baseFixture
Check '基础刷新成功' ($code -eq 0) ("exit=" + $code)
$id = Get-MatchID 'match-demo-001'
$kickBefore = Invoke-Sql ("select to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")

$code = Invoke-Refresh $null -LicenseExpired
Check '标记许可过期成功' ($code -eq 0) ("exit=" + $code)
$st = Invoke-Sql "select state||'|'||license_state from app.source_health where source_id='demo-fixture'"
Check '来源进入 stopped/expired' ($st -eq 'stopped|expired') $st

$code = Invoke-Refresh $baseFixture
Check '许可过期后刷新被拒' ($code -ne 0) ("exit=" + $code)

$svc = Start-Facts 18093
try {
    $r = Invoke-Api $svc.Base 'GET' '/v1/matches'
    Check '停止后仍可读已确认场次' ($r.Status -eq 200 -and @($r.Json.matches).Count -ge 3)
    $kickAfter = Invoke-Sql ("select to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    Check '停止不改写既有时间' ($kickBefore -eq $kickAfter) ($kickBefore + ' -> ' + $kickAfter)
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'source-permission-stop' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
