#Requires -Version 7.0
<#
.SYNOPSIS
    SP2 场景：补理由时限、双人恢复与自确认拒绝。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

function Get-ActivePause {
    param([string]$Base, [string]$Token, [string]$Match, [string]$Target)
    $list = Invoke-Operator -Base $Base -Method 'GET' -Token $Token `
        -Path ("/v1/admin/operator/safety-pauses?scope=match&match_id=" + $Match)
    return @($list.Json.items | Where-Object { $_.target -eq $Target -and $_.status -ne 'released' })[0]
}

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
$null = New-OperatorRoster $id

$svc = Start-Facts 18112
try {
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $id -Targets voice -ReasonCategory safety -Base $svc.Base 2>&1
    $p = Get-ActivePause -Base $svc.Base -Token $script:OperatorTokenSafety -Match $id -Target voice
    Check '可先收缩后补理由' ($null -ne $p -and $p.reason_ok -eq $false) ('reason_ok=' + $p.reason_ok)

    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $p.pause_id -Action request -Base $svc.Base 2>&1
    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $p.pause_id -Action confirm -Base $svc.Base 2>&1 | Out-String
    Check '未补理由不能确认' ($out -match 'reason_required') ('raw=' + $out.Trim())

    $body = @{ reason_category = 'safety'; reason_text = '补充：来源冲突已确认' }
    $r = Invoke-Operator -Base $svc.Base -Path ("/v1/admin/operator/safety-pauses/" + $p.pause_id + "/reasons") `
        -Token $script:OperatorTokenSafety -IdempotencyKey ([guid]::NewGuid().ToString()) -Body $body
    Check '补理由成功' ($r.Status -eq 200 -and $r.Json.reason_ok -eq $true) ('status=' + $r.Status)

    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $p.pause_id -Action confirm -Base $svc.Base 2>&1 | Out-String
    Check '另一名复核人确认后解除' ($out -match '"released"') ('raw=' + $out.Trim())
} finally {
    Stop-Facts $svc
}

# 自确认：同一人同时具备 safety_observer 与 publish_reviewer
Clear-OperatorMode
$null = New-OperatorRoster $id -SelfConfirm
$selfSvc = Start-Facts 18113
try {
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $id -Targets action -ReasonCategory safety -ReasonText '自确认演练' `
        -Base $selfSvc.Base 2>&1
    $p = Get-ActivePause -Base $selfSvc.Base -Token $script:OperatorTokenSafety -Match $id -Target action
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $p.pause_id -Action request -Base $selfSvc.Base 2>&1
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-resume.ps1') `
        -PauseID $p.pause_id -Action confirm -Base $selfSvc.Base 2>&1 | Out-String
    Check '发起人不能自己确认' ($out -match 'not_authorized') ('raw=' + $out.Trim())
} finally {
    Stop-Facts $selfSvc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'pause-release' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
