#Requires -Version 7.0
<#
.SYNOPSIS
    OC 保留清理：草稿 / 审计 / 幂等记录，窗口来自配置。

.DESCRIPTION
    默认 dry-run，只报告将要删除的行数；-Apply 才真正删除。
    只删除 app.operator_* 三张表，不触碰账本、快照或用户资料。

    保留窗口（retention-policy）：
      · OPERATOR_RETENTION_DRAFT_DAYS（缺省 30）
      · OPERATOR_RETENTION_AUDIT_DAYS（缺省 90）
      · OPERATOR_RETENTION_IDEMPOTENCY_DAYS（缺省 7）
    进程环境优先于 .env.local；缺省值等于现有行为；非正整数直接失败退出。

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

function Get-WindowDays {
    param([string]$Key, [int]$Default)
    $raw = $null
    if ($envMap.ContainsKey($Key)) { $raw = $envMap[$Key] }
    $proc = [System.Environment]::GetEnvironmentVariable($Key)
    if (-not [string]::IsNullOrWhiteSpace($proc)) { $raw = $proc }
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return [pscustomobject]@{ Days = $Default; Source = '缺省' }
    }
    $n = 0
    if (-not [int]::TryParse($raw, [ref]$n) -or $n -le 0) {
        Write-Host ('[FAIL] {0}={1} 不是正整数；拒绝执行，不回退缺省' -f $Key, $raw) -ForegroundColor Red
        exit 1
    }
    return [pscustomobject]@{ Days = $n; Source = '配置' }
}

$draft = Get-WindowDays 'OPERATOR_RETENTION_DRAFT_DAYS' 30
$audit = Get-WindowDays 'OPERATOR_RETENTION_AUDIT_DAYS' 90
$idem = Get-WindowDays 'OPERATOR_RETENTION_IDEMPOTENCY_DAYS' 7

Write-Host ('生效窗口：草稿 {0} 天（{1}）/ 审计 {2} 天（{3}）/ 幂等记录 {4} 天（{5}）' -f `
    $draft.Days, $draft.Source, $audit.Days, $audit.Source, $idem.Days, $idem.Source) -ForegroundColor DarkGray

$targets = @(
    @{ Name = ('草稿（{0} 天）' -f $draft.Days); Table = 'app.operator_drafts'; Where = ("updated_at < now() - interval '{0} days'" -f $draft.Days) },
    @{ Name = ('审计（{0} 天）' -f $audit.Days); Table = 'app.operator_audit'; Where = ("created_at < now() - interval '{0} days'" -f $audit.Days) },
    @{ Name = ('幂等记录（{0} 天）' -f $idem.Days); Table = 'app.operator_idempotency'; Where = ("created_at < now() - interval '{0} days'" -f $idem.Days) }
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
