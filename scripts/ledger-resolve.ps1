#Requires -Version 7.0
<#
.SYNOPSIS
    F3 裁决入口：对本机冲突簇执行 accept / reject / wait。

.DESCRIPTION
    · 只调用 APP_ENV=local 的管理端点，需要 X-Admin-Token 与 Idempotency-Key
    · 未指定 -EntryID 时，自动取簇内第一个 candidate 成员
    · 退出码：0 成功；2 参数/请求非法；3 冲突已被裁决；4 簇不存在；1 其他失败

.EXAMPLE
    pwsh scripts/ledger-resolve.ps1 -ClusterID 01J... -Decision accept -Reason '演练裁决'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ClusterID,
    [ValidateSet('accept', 'reject', 'wait')][string]$Decision = 'accept',
    [string]$EntryID,
    [string]$Reason = '',
    [string]$IdempotencyKey,
    [string]$Base,
    [string]$Token
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}
foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

if ([string]::IsNullOrWhiteSpace($Token)) { $Token = $env:LEDGER_ADMIN_TOKEN }
if ([string]::IsNullOrWhiteSpace($Token)) {
    Write-Host '[FAIL] 缺少 LEDGER_ADMIN_TOKEN' -ForegroundColor Red
    exit 2
}
if ([string]::IsNullOrWhiteSpace($Base)) {
    $Base = if ([string]::IsNullOrWhiteSpace($env:FACTS_ADDR)) { 'http://127.0.0.1:8081' } else { 'http://' + ($env:FACTS_ADDR -replace '^https?://', '') }
}
if ([string]::IsNullOrWhiteSpace($IdempotencyKey)) { $IdempotencyKey = [guid]::NewGuid().ToString() }

$headers = @{ 'X-Admin-Token' = $Token; 'Idempotency-Key' = $IdempotencyKey }

# 未指定成员时，从簇里取第一个候选
if ([string]::IsNullOrWhiteSpace($EntryID)) {
    try {
        $cluster = Invoke-RestMethod -Uri ($Base + '/v1/admin/fact-conflicts/' + $ClusterID) `
            -Headers @{ 'X-Admin-Token' = $Token } -Method GET -TimeoutSec 10
    } catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        if ($code -eq 404) { Write-Host '[FAIL] 冲突簇不存在或无权限' -ForegroundColor Red; exit 4 }
        Write-Host ('[FAIL] 读取冲突簇失败: {0}' -f $_.Exception.Message) -ForegroundColor Red
        exit 1
    }
    $candidate = @($cluster.members | Where-Object { $_.role -eq 'candidate' })[0]
    if ($null -eq $candidate) {
        Write-Host '[FAIL] 冲突簇没有候选成员，无法裁决' -ForegroundColor Red
        exit 2
    }
    $EntryID = $candidate.entry_id
}

$body = @{ decision = $Decision; entry_id = $EntryID } | ConvertTo-Json -Compress
if (-not [string]::IsNullOrWhiteSpace($Reason)) {
    $body = @{ decision = $Decision; entry_id = $EntryID; reason = $Reason } | ConvertTo-Json -Compress
}

$resp = Invoke-WebRequest -Uri ($Base + '/v1/admin/fact-conflicts/' + $ClusterID + '/decisions') `
    -Method POST -Headers $headers -ContentType 'application/json; charset=utf-8' -Body $body `
    -SkipHttpErrorCheck -TimeoutSec 15

Write-Output $resp.Content
switch ([int]$resp.StatusCode) {
    200 { exit 0 }
    400 { exit 2 }
    404 { exit 4 }
    409 { exit 3 }
    default { exit 1 }
}
