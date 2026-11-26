#Requires -Version 5.1
<#
.SYNOPSIS
    启动本地最小依赖：PostgreSQL 与 Redis。

.DESCRIPTION
    只启动 compose 中声明的 postgres 与 redis，等待健康后输出状态。
    不启动 migrate（一次性任务，由 dev-migrate 或手动 run 触发），
    不接触任何外部地址或真实账号。

    行为约束：
      · 固定使用 infrastructure/compose/compose.yaml 与 --env-file .env.local
      · .env.local 缺失时拒绝启动，提示从 .env.example 复制
      · 只读 .env.local 的键做校验，不打印任何值
      · 等待健康超时后返回非零退出码，不静默成功

.PARAMETER TimeoutSeconds
    等待健康的最长秒数，默认 90。

.EXAMPLE
    pwsh scripts/dev-up.ps1

.NOTES
    退出码：0 = 两个依赖均 healthy；1 = 启动或健康检查失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [int]$TimeoutSeconds = 90
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure\compose\compose.yaml'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host "[FAIL] 缺少 .env.local" -ForegroundColor Red
    Write-Host "       执行：Copy-Item .env.example .env.local" -ForegroundColor DarkGray
    exit 2
}
if (-not (Test-Path -LiteralPath $composeFile -PathType Leaf)) {
    Write-Host "[FAIL] 缺少 compose 文件：infrastructure/compose/compose.yaml" -ForegroundColor Red
    exit 2
}

Write-Host '启动 postgres / redis ...' -ForegroundColor Cyan
& docker compose --env-file $envFile -f $composeFile up -d postgres redis
if ($LASTEXITCODE -ne 0) {
    Write-Host '[FAIL] docker compose up 失败，未启动任何上层能力。' -ForegroundColor Red
    exit 1
}

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$healthy = $false
while ((Get-Date) -lt $deadline) {
    $rows = & docker compose --env-file $envFile -f $composeFile ps --format "{{.Service}}`t{{.State}}`t{{.Health}}"
    $pgLine = $rows | Where-Object { $_ -like 'postgres*' }
    $rdLine = $rows | Where-Object { $_ -like 'redis*' }
    if ($pgLine -match 'healthy' -and $rdLine -match 'healthy') {
        $healthy = $true
        break
    }
    Start-Sleep -Seconds 2
}

if (-not $healthy) {
    Write-Host "[FAIL] 在 $TimeoutSeconds 秒内未全部 healthy。" -ForegroundColor Red
    & docker compose --env-file $envFile -f $composeFile ps
    exit 1
}

Write-Host ''
& docker compose --env-file $envFile -f $composeFile ps
Write-Host ''
Write-Host '[PASS] postgres 与 redis 均 healthy' -ForegroundColor Green
Write-Host '       下一步：docker compose --env-file .env.local -f infrastructure/compose/compose.yaml run --rm migrate' -ForegroundColor DarkGray
exit 0
