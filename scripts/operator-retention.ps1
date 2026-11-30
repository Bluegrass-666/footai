#Requires -Version 7.0
<#
.SYNOPSIS
    OC 保留清理：草稿 30 天、审计 90 天、幂等记录 7 天。

.DESCRIPTION
    默认 dry-run，只报告将要删除的行数；-Apply 才真正删除。
    只删除 app.operator_* 三张表，不触碰账本、快照或用户资料。

.EXAMPLE
    pwsh scripts/operator-retention.ps1
    pwsh scripts/operator-retention.ps1 -Apply
#>
[CmdletBinding()]
param([switch]$Apply)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}

$envMap = @{}
foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    $envMap[$t.Substring(0, $i).Trim()] = $t.Substring($i + 1).Trim()
}
$user = if ($envMap.ContainsKey('POSTGRES_USER')) { $envMap['POSTGRES_USER'] } else { 'app' }
$db = if ($envMap.ContainsKey('POSTGRES_DB')) { $envMap['POSTGRES_DB'] } else { 'football_companion' }

$targets = @(
    @{ Name = '草稿（30 天）'; Table = 'app.operator_drafts'; Where = "updated_at < now() - interval '30 days'" },
    @{ Name = '审计（90 天）'; Table = 'app.operator_audit'; Where = "created_at < now() - interval '90 days'" },
    @{ Name = '幂等记录（7 天）'; Table = 'app.operator_idempotency'; Where = "created_at < now() - interval '7 days'" }
)

function Invoke-Psql {
    param([string]$Sql)
    $out = & docker compose --env-file $envFile -f $composeFile exec -T postgres `
        psql -U $user -d $db -v ON_ERROR_STOP=1 -tAc $Sql 2>&1
    if ($LASTEXITCODE -ne 0) { throw ('psql 失败: ' + ($out | Out-String)) }
    return (($out | Out-String).Trim())
}

foreach ($t in $targets) {
    $count = [int](Invoke-Psql ("select count(*) from {0} where {1}" -f $t.Table, $t.Where))
    if ($Apply) {
        Invoke-Psql ("delete from {0} where {1}" -f $t.Table, $t.Where) | Out-Null
        Write-Host ('[APPLY] {0}：删除 {1} 行' -f $t.Name, $count) -ForegroundColor Yellow
    } else {
        Write-Host ('[DRY-RUN] {0}：将删除 {1} 行' -f $t.Name, $count) -ForegroundColor Cyan
    }
}

if (-not $Apply) {
    Write-Host '未删除任何数据；确认后加 -Apply。' -ForegroundColor DarkGray
}
exit 0
