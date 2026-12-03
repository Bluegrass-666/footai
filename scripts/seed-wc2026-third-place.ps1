#Requires -Version 7.0
<#
.SYNOPSIS
    为本地开发库写入 2026 世界杯季军赛的场次、来源与映射。

.DESCRIPTION
    · 只执行 seed.sql，不写事实账本；事件用 scripts/replay-stream.ps1 导入
    · 幂等：重复执行不产生重复行
    · 需要 dev-up 后的 postgres 容器与 .env.local

.EXAMPLE
    pwsh scripts/seed-wc2026-third-place.ps1
#>
[CmdletBinding()]
param(
    [string]$ComposeFile,
    [string]$EnvFile
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ComposeFile)) {
    $ComposeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
}
if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $repoRoot '.env.local'
}
if (-not (Test-Path -LiteralPath $EnvFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $ComposeFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 compose 文件' -ForegroundColor Red
    exit 2
}

$sql = Join-Path $PSScriptRoot 'fixtures/wc2026-third-place/seed.sql'
if (-not (Test-Path -LiteralPath $sql -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 seed.sql' -ForegroundColor Red
    exit 2
}

$pgUser = 'app'
$pgDb = 'football_companion'
Push-Location $repoRoot
try {
    Get-Content -LiteralPath $sql -Raw | & docker compose --env-file $EnvFile -f $ComposeFile exec -T postgres psql -U $pgUser -d $pgDb -v ON_ERROR_STOP=1
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[FAIL] 写入失败' -ForegroundColor Red
        exit 1
    }
    Write-Host '[PASS] wc2026-fra-eng 场次与来源已写入'
} finally {
    Pop-Location
}
