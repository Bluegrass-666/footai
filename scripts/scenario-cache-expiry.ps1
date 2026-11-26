#Requires -Version 7.0
<#
.SYNOPSIS
    I3 场景：最后确认信息过期后不触发新状态。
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

# 把最后抓取时间退到 8 小时前，模拟过期缓存
Invoke-Sql "update app.matches set fetched_at = now() - interval '8 hours' where source_id='demo-fixture'" | Out-Null

$svc = Start-Facts 18094
try {
    $before = Invoke-Api $svc.Base 'GET' '/v1/matches'
    $fixtureMatches = @($before.Json.matches | Where-Object { $_.match_id.Length -gt 10 })
    Check '过期场次标记 stale' (($before.Status -eq 200) -and ($fixtureMatches.Count -ge 3) -and (@($fixtureMatches | Where-Object { $_.stale -ne $true }).Count -eq 0))
    $id = Get-MatchID 'match-demo-001'
    $kickBefore = Invoke-Sql ("select to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    $changesBefore = Invoke-Sql "select count(*) from app.schedule_changes"

    $again = Invoke-Api $svc.Base 'GET' '/v1/matches'
    $changesAfter = Invoke-Sql "select count(*) from app.schedule_changes"
    Check '读取不产生新变更' (($again.Status -eq 200) -and ($changesBefore -eq $changesAfter)) ("changes=" + $changesAfter)
    $kickAfter = Invoke-Sql ("select to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    Check '过期不改变当前计划' ($kickBefore -eq $kickAfter)

    $v2 = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $variant = Join-Path $env:TEMP 'fixture-cache-v2.json'
    New-FixtureVariant -BasePath $baseFixture -OutPath $variant -Mutate {
        param($fx)
        $fx.source_version = $v2
        $fx.fetched_at = $v2
    }
    $code = Invoke-Refresh $variant
    Check '重新刷新成功' ($code -eq 0) ("exit=" + $code)
    $after = Invoke-Api $svc.Base 'GET' '/v1/matches'
    $fixtureMatches = @($after.Json.matches | Where-Object { $_.match_id.Length -gt 10 })
    Check '刷新后 stale 清除' (@($fixtureMatches | Where-Object { $_.stale -ne $false }).Count -eq 0)
    Remove-Item -LiteralPath $variant -ErrorAction SilentlyContinue
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'cache-expiry' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
