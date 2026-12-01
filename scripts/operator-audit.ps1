#Requires -Version 7.0
<#
.SYNOPSIS
    OC 运营入口：按场次/对象/时间窗查询最小责任线索。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Match,
    [string]$ObjectID,
    [string]$From,
    [string]$To,
    [int]$Limit = 100,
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

$query = @('match_id=' + [uri]::EscapeDataString($Match))
if (-not [string]::IsNullOrWhiteSpace($ObjectID)) { $query += ('object_id=' + [uri]::EscapeDataString($ObjectID)) }
if (-not [string]::IsNullOrWhiteSpace($From)) { $query += ('from=' + [uri]::EscapeDataString($From)) }
if (-not [string]::IsNullOrWhiteSpace($To)) { $query += ('to=' + [uri]::EscapeDataString($To)) }
$query += ('limit=' + $Limit)

$resp = Invoke-WebRequest -Uri ($Base + '/v1/admin/operator/audit?' + ($query -join '&')) `
    -Method GET -Headers @{ 'X-Operator-Token' = $Token } -SkipHttpErrorCheck -TimeoutSec 15

Write-Output $resp.Content
switch ([int]$resp.StatusCode) {
    200 { exit 0 }
    400 { exit 2 }
    403 { exit 3 }
    404 { exit 4 }
    default { exit 1 }
}
