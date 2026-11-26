#Requires -Version 7.0
<#
.SYNOPSIS
    I4 场景：列表时间、状态、更新时间与待确认字段。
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

$svc = Start-Facts 18095
try {
    $r = Invoke-Api $svc.Base 'GET' '/v1/matches'
    Check '列表可读' ($r.Status -eq 200)

    $confirmed = Find-Match $r.Json.matches '测试主队A' '测试客队B'
    Check '已确认场次含当前时间' ($null -ne $confirmed.kickoff_current)
    Check '已确认场次 time_status=confirmed' ($confirmed.time_status -eq 'confirmed')
    Check '场次含最后更新时间' ($null -ne $confirmed.updated_at)
    Check '场次含 stale 标记' ($confirmed.PSObject.Properties.Name -contains 'stale')

    $unknown = Find-Match $r.Json.matches '测试主队A' '测试客队D'
    Check '未知时间场次 kickoff_current 为 null' ($null -eq $unknown.kickoff_current)
    Check '未知时间场次 time_status=unknown' ($unknown.time_status -eq 'unknown')

    $postponed = Find-Match $r.Json.matches '测试主队C' '测试客队D'
    Check '改期场次状态可读' ($postponed.status -eq 'postponed')
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'user-visibility' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
