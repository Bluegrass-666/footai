#Requires -Version 7.0
<#
.SYNOPSIS
    SP 运营入口：发起或确认恢复暂停。

.DESCRIPTION
    · request 需要 safety_observer；confirm 需要另一名 publish_reviewer
    · 全局暂停需要 * 授权；未补理由时确认返回 409 reason_required
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$PauseID,
    [ValidateSet('request', 'confirm')][string]$Action = 'request',
    [string]$IdempotencyKey,
    [string]$Base,
    [string]$Token
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'

if (Test-Path -LiteralPath $envFile -PathType Leaf) {
    foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
    }
}

if ([string]::IsNullOrWhiteSpace($Token)) { $Token = $env:OPERATOR_TOKEN }
if ([string]::IsNullOrWhiteSpace($Token)) { Write-Host '[FAIL] 缺少 OPERATOR_TOKEN（或 -Token）' -ForegroundColor Red; exit 2 }
if ([string]::IsNullOrWhiteSpace($Base)) {
    $Base = if ([string]::IsNullOrWhiteSpace($env:FACTS_ADDR)) { 'http://127.0.0.1:8081' }
    else { 'http://' + ($env:FACTS_ADDR -replace '^https?://', '') }
}
if ([string]::IsNullOrWhiteSpace($IdempotencyKey)) { $IdempotencyKey = [guid]::NewGuid().ToString() }

$path = if ($Action -eq 'request') { '/release-requests' } else { '/release-confirmations' }
$resp = Invoke-WebRequest -Uri ($Base + '/v1/admin/operator/safety-pauses/' + $PauseID + $path) `
    -Method POST `
    -Headers @{ 'X-Operator-Token' = $Token; 'Idempotency-Key' = $IdempotencyKey } `
    -ContentType 'application/json; charset=utf-8' -Body '{}' `
    -SkipHttpErrorCheck -TimeoutSec 15

Write-Output $resp.Content
switch ([int]$resp.StatusCode) {
    200 { exit 0 }
    400 { exit 2 }
    403 { exit 3 }
    404 { exit 4 }
    409 { exit 5 }
    default { exit 1 }
}
