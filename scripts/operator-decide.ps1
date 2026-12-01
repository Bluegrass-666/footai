#Requires -Version 7.0
<#
.SYNOPSIS
    OC 运营入口：对草稿作出发布 / 等待 / 退回 / 拒绝决定。

.DESCRIPTION
    · 需要 publish_reviewer 角色与 Idempotency-Key；复核人不能是草稿创建人
    · publish 需要 expected_snapshot_version 与五条门槛同时满足
    · 退出码：0 成功；2 参数/请求非法；3 无权限（含自审）；4 对象不存在；5 版本/状态冲突；6 对象不可处理；1 其他失败

.EXAMPLE
    pwsh scripts/operator-decide.ps1 -Draft 01J... -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion 0 -ReasonCategory source_confirmed
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Draft,
    [Parameter(Mandatory = $true)][ValidateSet('publish', 'wait', 'return', 'reject')][string]$Decision,
    [Parameter(Mandatory = $true)][int]$ExpectedRevision,
    [int]$ExpectedSnapshotVersion = 0,
    [ValidateSet('source_confirmed', 'conflict', 'safety', 'stale', 'permission')]
    [string]$ReasonCategory = 'source_confirmed',
    [string]$Note = '',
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

$body = [ordered]@{
    action                    = $Decision
    expected_revision         = $ExpectedRevision
    expected_snapshot_version = $ExpectedSnapshotVersion
    reason_category           = $ReasonCategory
}
if (-not [string]::IsNullOrWhiteSpace($Note)) { $body.note = $Note }

$resp = Invoke-WebRequest -Uri ($Base + '/v1/admin/operator/drafts/' + $Draft + '/decisions') `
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
    422 { exit 6 }
    default { exit 1 }
}
