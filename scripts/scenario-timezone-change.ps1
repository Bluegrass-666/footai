#Requires -Version 7.0
<#
.SYNOPSIS
    I2 场景：时区、原始时间与未知时间。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
Initialize-ScheduleScenario
Reset-SourceHealth

function Format-Utc($v) {
    if ($null -eq $v) { return $null }
    return ([datetime]$v).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
}

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0010'") -ne '1') {
    throw '缺少迁移 0010'
}
Build-Facts
$baseFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $baseFixture
Check '基础 fixture 刷新成功' ($code -eq 0) ("exit=" + $code)

$svc = Start-Facts 18090
try {
    $r = Invoke-Api $svc.Base 'GET' '/v1/matches'
    $m = Find-Match $r.Json.matches '测试主队A' '测试客队B'
    Check '正常场次时间按 UTC 返回' ((Format-Utc $m.kickoff_current) -eq '2026-11-27T11:30:00Z') (Format-Utc $m.kickoff_current)
    Check '正常场次时间状态为 confirmed' ($m.time_status -eq 'confirmed')
    $u = Find-Match $r.Json.matches '测试主队A' '测试客队D'
    Check '缺少时间的场次返回 null' ($null -eq $u.kickoff_current)
    Check '缺少时间的场次状态为 unknown' ($u.time_status -eq 'unknown')

    $v2 = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $variant = Join-Path $env:TEMP 'fixture-tz-v2.json'
    New-FixtureVariant -BasePath $baseFixture -OutPath $variant -Mutate {
        param($fx)
        $fx.source_version = $v2
        $fx.fetched_at = $v2
        ($fx.matches | Where-Object { $_.external_id -eq 'match-demo-001' }).kickoff = '2026-11-27T20:30:00+08:00'
    }
    $code = Invoke-Refresh $variant
    Check '改期 fixture 刷新成功' ($code -eq 0) ("exit=" + $code)

    $r = Invoke-Api $svc.Base 'GET' '/v1/matches'
    $m = Find-Match $r.Json.matches '测试主队A' '测试客队B'
    Check '列表显示新时间 12:30Z' ((Format-Utc $m.kickoff_current) -eq '2026-11-27T12:30:00Z') (Format-Utc $m.kickoff_current)

    $id = Get-MatchID 'match-demo-001'
    $orig = Invoke-Sql ("select to_char(kickoff_original at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    Check '原定时间保留 11:30Z' ($orig -eq '2026-11-27 11:30:00') $orig
    $change = Invoke-Sql ("select count(*) from app.schedule_changes where match_id='$id' and source_id='demo-fixture' and source_version='$v2' and change_type='time_updated' and old_kickoff = '2026-11-27 11:30:00+00' and new_kickoff = '2026-11-27 12:30:00+00'")
    Check '改期审计行正确' ($change -eq '1') ("rows=" + $change)

    $code = Invoke-Refresh $variant
    $again = Invoke-Sql ("select count(*) from app.schedule_changes where match_id='$id' and source_id='demo-fixture' and source_version='$v2' and change_type='time_updated'")
    Check '同版本重复刷新不新增审计' (($code -eq 0) -and ($again -eq '1')) ("rows=" + $again)
    Remove-Item -LiteralPath $variant -ErrorAction SilentlyContinue
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'timezone-change' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
