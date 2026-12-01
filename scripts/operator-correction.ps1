#Requires -Version 7.0
<#
.SYNOPSIS
    OC 运营入口：更正一条已确认事实。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Entry,
    [Parameter(Mandatory = $true)][string]$Payload,
    [int]$ExpectedSnapshotVersion = 0,
    [ValidateSet('source_confirmed', 'conflict', 'safety', 'stale', 'permission')]
    [string]$ReasonCategory = 'source_confirmed',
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

$payloadObj = $Payload | ConvertFrom-Json
$body = [ordered]@{
    payload                   = $payloadObj
    reason_category           = $ReasonCategory
    expected_snapshot_version = $ExpectedSnapshotVersion
} | ConvertTo-Json -Compress -Depth 8

$resp = Invoke-WebRequest -Uri ($Base + '/v1/admin/operator/facts/' + $Entry + '/corrections') `
    -Method POST `
    -Headers @{ 'X-Operator-Token' = $Token; 'Idempotency-Key' = $IdempotencyKey } `
    -ContentType 'application/json; charset=utf-8' -Body $body -SkipHttpErrorCheck -TimeoutSec 15

Write-Output $resp.Content
switch ([int]$resp.StatusCode) {
    200 { exit 0 }
    400 { exit 2 }
    403 { exit 3 }
    404 { exit 4 }
    409 { exit 5 }
    422 { exit 6 }
    default { exit 1 }
}
