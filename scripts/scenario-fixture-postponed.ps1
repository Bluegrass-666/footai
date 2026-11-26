#Requires -Version 7.0
<#
.SYNOPSIS
    I2 场景：改期与旧时间失效。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
Initialize-ScheduleScenario
Reset-SourceHealth

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0010'") -ne '1') {
    throw '缺少迁移 0010'
}
Build-Facts
$baseFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $baseFixture
Check '基础 fixture 刷新成功' ($code -eq 0) ("exit=" + $code)

$svc = Start-Facts 18091
try {
    $r = Invoke-Api $svc.Base 'GET' '/v1/matches'
    $m = Find-Match $r.Json.matches '测试主队C' '测试客队D'
    Check '改期场次状态为 postponed' ($m.status -eq 'postponed')

    $id = Get-MatchID 'match-demo-002'
    $orig = Invoke-Sql ("select to_char(kickoff_original at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    Check '首次原定时间 02:00Z' ($orig -eq '2026-11-28 02:00:00') $orig

    $v2 = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $variant = Join-Path $env:TEMP 'fixture-postponed-v2.json'
    New-FixtureVariant -BasePath $baseFixture -OutPath $variant -Mutate {
        param($fx)
        $fx.source_version = $v2
        $fx.fetched_at = $v2
        $t = $fx.matches | Where-Object { $_.external_id -eq 'match-demo-002' }
        $t.previous_kickoff = $t.kickoff
        $t.kickoff = '2026-11-28T04:00:00Z'
        $t.status = 'postponed'
    }
    $code = Invoke-Refresh $variant
    Check '改期刷新成功' ($code -eq 0) ("exit=" + $code)

    $cur = Invoke-Sql ("select to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    Check '当前计划更新为 04:00Z' ($cur -eq '2026-11-28 04:00:00') $cur
    $orig2 = Invoke-Sql ("select to_char(kickoff_original at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    Check '首次原定时间不被覆盖' ($orig2 -eq '2026-11-28 02:00:00') $orig2

    $change = Invoke-Sql ("select count(*) from app.schedule_changes where match_id='$id' and source_id='demo-fixture' and source_version='$v2' and change_type='postponed' and old_kickoff = '2026-11-28 03:00:00+00' and new_kickoff = '2026-11-28 04:00:00+00'")
    Check '改期审计 old→new 正确' ($change -eq '1') ("rows=" + $change)

    $r = Invoke-Api $svc.Base 'GET' '/v1/matches'
    $m = Find-Match $r.Json.matches '测试主队C' '测试客队D'
    $shown = ([datetime]$m.kickoff_current).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    Check '列表显示新时间 04:00Z' ($shown -eq '2026-11-28T04:00:00Z') $shown

    $code = Invoke-Refresh $variant
    $again = Invoke-Sql ("select count(*) from app.schedule_changes where match_id='$id' and source_id='demo-fixture' and source_version='$v2' and change_type='postponed'")
    Check '同版本重复刷新不新增审计' (($code -eq 0) -and ($again -eq '1')) ("rows=" + $again)
    Remove-Item -LiteralPath $variant -ErrorAction SilentlyContinue
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'fixture-postponed' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
