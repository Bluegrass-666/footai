#Requires -Version 7.0
<#
.SYNOPSIS
    I3 场景：来源延迟与受限降级。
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

$svc = Start-Facts 18092
try {
    $before = Invoke-Api $svc.Base 'GET' '/v1/matches'
    Check '刷新后列表可用' ($before.Status -eq 200 -and @($before.Json.matches).Count -ge 3)
    $id = Get-MatchID 'match-demo-001'
    $kickBefore = Invoke-Sql ("select to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")

    $code = Invoke-Refresh $null -SimulateFailures 2
    $st = Invoke-Sql "select state from app.source_health where source_id='demo-fixture'"
    Check '两次失败进入 observing' (($code -eq 0) -and ($st -eq 'observing')) ("state=" + $st)

    $code = Invoke-Refresh $null -SimulateFailures 1
    $st = Invoke-Sql "select state from app.source_health where source_id='demo-fixture'"
    Check '第三次失败进入 restricted' (($code -eq 0) -and ($st -eq 'restricted')) ("state=" + $st)

    $code = Invoke-Refresh $baseFixture
    Check '受限后刷新被拒' ($code -ne 0) ("exit=" + $code)

    $after = Invoke-Api $svc.Base 'GET' '/v1/matches'
    Check '受限时列表仍可读最后确认' ($after.Status -eq 200 -and @($after.Json.matches).Count -ge 3)
    $kickAfter = Invoke-Sql ("select to_char(kickoff_current at time zone 'UTC','YYYY-MM-DD HH24:MI:SS') from app.matches where match_id='$id'")
    Check '受限不覆盖既有时间' ($kickBefore -eq $kickAfter) ($kickBefore + ' -> ' + $kickAfter)
} finally {
    Stop-Facts $svc
}

$failed = Write-ScenarioResult -Name 'source-lag' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
