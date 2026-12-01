#Requires -Version 7.0
<#
.SYNOPSIS
    OC 运营入口：创建草稿或提交复核。

.DESCRIPTION
    · 需要 fact_editor 角色与 Idempotency-Key
    · 草稿必须引用已存在的候选条目
    · 退出码：0 成功；2 参数/请求非法；3 无权限或越范围；4 草稿不存在；5 版本冲突；6 对象不可处理；1 其他失败

.EXAMPLE
    pwsh scripts/operator-draft.ps1 -Action create -Match demo-001 -Candidate 01J... -Reason '单一来源进球'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateSet('create', 'submit')][string]$Action,
    [string]$Match,
    [string]$Candidate,
    [string]$ClientDraftID,
    [string]$Reason = '',
    [string]$DraftID,
    [int]$ExpectedRevision = 0,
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

$headers = @{ 'X-Operator-Token' = $Token; 'Idempotency-Key' = $IdempotencyKey }

if ($Action -eq 'create') {
    if ([string]::IsNullOrWhiteSpace($Match) -or [string]::IsNullOrWhiteSpace($Candidate)) {
        Write-Host '[FAIL] create 需要 -Match 与 -Candidate' -ForegroundColor Red
        exit 2
    }
    if ([string]::IsNullOrWhiteSpace($ClientDraftID)) { $ClientDraftID = [guid]::NewGuid().ToString() }
    $body = [ordered]@{
        match_id           = $Match
        candidate_entry_id = $Candidate
        client_draft_id    = $ClientDraftID
        reason_summary     = $Reason
    } | ConvertTo-Json -Compress
    $uri = $Base + '/v1/admin/operator/drafts'
} else {
    if ([string]::IsNullOrWhiteSpace($DraftID) -or $ExpectedRevision -lt 1) {
        Write-Host '[FAIL] submit 需要 -DraftID 与 -ExpectedRevision' -ForegroundColor Red
        exit 2
    }
    $body = [ordered]@{ expected_revision = $ExpectedRevision } | ConvertTo-Json -Compress
    $uri = $Base + '/v1/admin/operator/drafts/' + $DraftID + '/submit'
}

$resp = Invoke-WebRequest -Uri $uri -Method POST -Headers $headers `
    -ContentType 'application/json; charset=utf-8' -Body $body -SkipHttpErrorCheck -TimeoutSec 15

Write-Output $resp.Content
switch ([int]$resp.StatusCode) {
    200 { exit 0 }
    201 { exit 0 }
    400 { exit 2 }
    403 { exit 3 }
    404 { exit 4 }
    409 { exit 5 }
    422 { exit 6 }
    default { exit 1 }
}
