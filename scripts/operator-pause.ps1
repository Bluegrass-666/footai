#Requires -Version 7.0
<#
.SYNOPSIS
    SP 运营入口：暂停声音、动作或主动表达。

.DESCRIPTION
    · 需要 safety_observer 与 Idempotency-Key；全局暂停需要 * 授权
    · 可先收缩后补理由；同一作用域与目标重复暂停返回原记录
    · 退出码：0 成功；2 参数非法；3 无权限/越范围；4 对象不存在；5 冲突；1 其他

.EXAMPLE
    pwsh scripts/operator-pause.ps1 -Scope match -Match demo-001 -Targets voice,action -ReasonCategory safety
#>
[CmdletBinding()]
param(
    [ValidateSet('match', 'global')][string]$Scope = 'match',
    [string]$Match,
    [string[]]$Targets = @('voice', 'action', 'proactive'),
    [ValidateSet('source_confirmed', 'conflict', 'safety', 'stale', 'permission')]
    [string]$ReasonCategory = 'safety',
    [string]$ReasonText = '',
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

# -File 传入的逗号分隔目标在这里展开，避免 ValidateSet 把整串当成一个值。
$expanded = @()
foreach ($t in $Targets) {
    foreach ($piece in ($t -split ',')) {
        $p = $piece.Trim()
        if ($p -eq '') { continue }
        if ($p -notin @('voice', 'action', 'proactive')) {
            Write-Host ('[FAIL] 未知的暂停目标：' + $p) -ForegroundColor Red
            exit 2
        }
        $expanded += $p
    }
}
if ($expanded.Count -eq 0) { Write-Host '[FAIL] 至少指定一个目标' -ForegroundColor Red; exit 2 }

$body = [ordered]@{
    scope           = $Scope
    targets         = $expanded
    reason_category = $ReasonCategory
}
if ($Scope -eq 'match') {
    if ([string]::IsNullOrWhiteSpace($Match)) { Write-Host '[FAIL] 场次暂停需要 -Match' -ForegroundColor Red; exit 2 }
    $body.match_id = $Match
}
if (-not [string]::IsNullOrWhiteSpace($ReasonText)) { $body.reason_text = $ReasonText }

$resp = Invoke-WebRequest -Uri ($Base + '/v1/admin/operator/safety-pauses') `
    -Method POST `
    -Headers @{ 'X-Operator-Token' = $Token; 'Idempotency-Key' = $IdempotencyKey } `
    -ContentType 'application/json; charset=utf-8' `
    -Body ($body | ConvertTo-Json -Compress -Depth 6) -SkipHttpErrorCheck -TimeoutSec 15

Write-Output $resp.Content
switch ([int]$resp.StatusCode) {
    200 { exit 0 }
    201 { exit 0 }
    400 { exit 2 }
    403 { exit 3 }
    404 { exit 4 }
    409 { exit 5 }
    default { exit 1 }
}
