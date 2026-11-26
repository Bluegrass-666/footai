#Requires -Version 7.0
<#
.SYNOPSIS
    I2 回归：旧 source_version 不得覆盖新状态；反复刷新不增加映射行。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
Initialize-ScheduleScenario
Reset-FixtureData
Build-Facts

$baseFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $baseFixture
Check '基础刷新成功' ($code -eq 0) ("exit=" + $code)

$v3 = Join-Path $env:TEMP 'fixture-stale-v3.json'
New-FixtureVariant -BasePath $baseFixture -OutPath $v3 -Mutate {
    param($fx)
    $fx.source_version = '2026-11-26T22:00:00Z'
    $fx.fetched_at = '2026-11-26T22:00:00Z'
    ($fx.matches | Where-Object { $_.external_id -eq 'match-demo-001' }).kickoff = '2026-11-27T22:00:00+08:00'
}
$code = Invoke-Refresh $v3
Check '较新版本刷新成功' ($code -eq 0) ("exit=" + $code)

$id = Get-MatchID 'match-demo-001'
$cur = Invoke-Sql ("select source_version||'|'||to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
Check '新版本时间生效' ($cur -eq '2026-11-26T22:00:00Z|2026-11-27 14:00:00') $cur

$refsBefore = Invoke-Sql "select count(*) from app.fact_source_refs where source_id='demo-fixture'"
$code = Invoke-Refresh $baseFixture
$refsAfter = Invoke-Sql "select count(*) from app.fact_source_refs where source_id='demo-fixture'"
Check '旧版本刷新不报错' ($code -eq 0) ("exit=" + $code)

$curAfter = Invoke-Sql ("select source_version||'|'||to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
Check '旧版本不覆盖新时间' ($curAfter -eq '2026-11-26T22:00:00Z|2026-11-27 14:00:00') $curAfter
Check '反复刷新不增加映射行' ($refsBefore -eq $refsAfter) ($refsBefore + ' -> ' + $refsAfter)

$backwards = Invoke-Sql ("select count(*) from app.schedule_changes where match_id='$id' and source_version='2026-11-26T21:30:00Z' and change_type='time_updated'")
Check '旧版本不产生倒退审计' ($backwards -eq '0') ("rows=" + $backwards)
Remove-Item -LiteralPath $v3 -ErrorAction SilentlyContinue

$failed = Write-ScenarioResult -Name 'stale-version' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
