#Requires -Version 7.0
<#
.SYNOPSIS
    SP2 场景：三项独立开关与场次/全局并集。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

Initialize-ScheduleScenario
Clear-FixtureDependents
Reset-FixtureData
Build-Facts

$fixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $fixture
Check '赛程 fixture 就绪' ($code -eq 0) ('exit=' + $code)
$id = Get-MatchID 'match-demo-001'
if ([string]::IsNullOrWhiteSpace($id)) { Check '演练场次存在' $false; exit 1 }

Reset-OperatorData $id
$null = New-OperatorRoster $id -GlobalSafety

$svc = Start-Facts 18111
try {
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $id -Targets voice -ReasonCategory safety -ReasonText '演练暂停声音' `
        -Base $svc.Base 2>&1 | Out-String
    Check '场次暂停声音成功' ($out -match '"voice"') ('raw=' + $out.Trim())

    $safety = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/safety"
    Check '声音已暂停' ($safety.Json.voice -eq $true) ('voice=' + $safety.Json.voice)
    Check '动作未暂停' ($safety.Json.action -eq $false) ('action=' + $safety.Json.action)
    Check '版本已推进' ($safety.Json.safety_version -ge 1) ('version=' + $safety.Json.safety_version)

    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state, ledger_position, completeness) values ('$id',1,'waiting',0,'waiting') on conflict (match_id, version) do nothing") | Out-Null
    $snap = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/snapshot"
    Check '快照带安全块' ($snap.Status -eq 200 -and $null -ne $snap.Json.safety -and $snap.Json.safety.voice -eq $true) ('status=' + $snap.Status)

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope global -Targets action -ReasonCategory safety -ReasonText '全局停动作' `
        -Base $svc.Base 2>&1 | Out-String
    Check '全局暂停动作成功' ($out -match '"action"') ('raw=' + $out.Trim())

    $safety = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/safety"
    Check '全局与场次取并集' ($safety.Json.voice -eq $true -and $safety.Json.action -eq $true) ('voice=' + $safety.Json.voice + ' action=' + $safety.Json.action)
    $v1 = [int]$safety.Json.safety_version

    $list = Invoke-Operator -Base $svc.Base -Method 'GET' -Path ("/v1/admin/operator/safety-pauses?scope=match&match_id=" + $id) -Token $script:OperatorTokenSafety
    $voicePause = @($list.Json.items | Where-Object { $_.target -eq 'voice' -and $_.status -ne 'released' })[0]
    Check '可读取暂停记录' ($null -ne $voicePause) ('count=' + $list.Json.count)

    if ($null -ne $voicePause) {
        $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
            -PauseID $voicePause.pause_id -Action request -Base $svc.Base 2>&1
        $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
        $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
            -PauseID $voicePause.pause_id -Action confirm -Base $svc.Base 2>&1 | Out-String
        Check '双人确认后解除' ($out -match '"released"') ('raw=' + $out.Trim())
    }

    $safety = Invoke-Api -Base $svc.Base -Method 'GET' -Path "/v1/matches/$id/safety"
    Check '解除后只保留全局动作' ($safety.Json.voice -eq $false -and $safety.Json.action -eq $true) ('voice=' + $safety.Json.voice + ' action=' + $safety.Json.action)
    Check '解除后版本继续推进' ([int]$safety.Json.safety_version -gt $v1) ('before=' + $v1 + ' after=' + $safety.Json.safety_version)
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'pause-scope' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
