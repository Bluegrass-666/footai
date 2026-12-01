#Requires -Version 7.0
<#
.SYNOPSIS
    OC 运营入口：切换场次运营状态。

.DESCRIPTION
    · 只调用 APP_ENV=local 且已配置运营名册的端点；需要 X-Operator-Token 与 Idempotency-Key
    · 只有 match_lead 可执行；收束后不再接受新增事实
    · 退出码：0 成功；2 参数/请求非法；3 无权限或越范围；4 场次不存在；5 版本冲突；1 其他失败

.EXAMPLE
    $env:OPERATOR_TOKEN = 'demo-operator-token-01'
    pwsh scripts/operator-match.ps1 -Match demo-001 -State running
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Match,
    [Parameter(Mandatory = $true)][ValidateSet('running', 'collecting', 'closed')][string]$State,
    [ValidateSet('collected', 'cancelled')][string]$CloseReason,
    [int]$ExpectedVersion = 0,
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
if ([string]::IsNullOrWhiteSpace($Token)) {
    Write-Host '[FAIL] 缺少 OPERATOR_TOKEN（或 -Token）' -ForegroundColor Red
    exit 2
}
if ([string]::IsNullOrWhiteSpace($Base)) {
    $Base = if ([string]::IsNullOrWhiteSpace($env:FACTS_ADDR)) { 'http://127.0.0.1:8081' }
    else { 'http://' + ($env:FACTS_ADDR -replace '^https?://', '') }
}
if ([string]::IsNullOrWhiteSpace($IdempotencyKey)) { $IdempotencyKey = [guid]::NewGuid().ToString() }

$body = [ordered]@{
    match_id        = $Match
    state           = $State
    expected_version = $ExpectedVersion
    reason_category  = $ReasonCategory
}
if (-not [string]::IsNullOrWhiteSpace($CloseReason)) { $body.close_reason = $CloseReason }

$resp = Invoke-WebRequest -Uri ($Base + '/v1/admin/operator/match-state') `
    -Method POST `
    -Headers @{ 'X-Operator-Token' = $Token; 'Idempotency-Key' = $IdempotencyKey } `
    -ContentType 'application/json; charset=utf-8' `
    -Body ($body | ConvertTo-Json -Compress) `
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
