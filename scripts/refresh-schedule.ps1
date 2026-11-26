#Requires -Version 7.0
<#
.SYNOPSIS
    I2 静态赛程刷新：读取 fixture，校验并写入 facts 库。

.DESCRIPTION
    · 只支持合成来源 demo-fixture（S1 静态赛程）
    · 不发起任何网络请求
    · -DryRun 只校验并输出将发生的变更，不写库
    · 同一 source_version 的重复刷新不产生重复场次或变更

.EXAMPLE
    pwsh scripts/refresh-schedule.ps1 -Source fixture -DryRun
    pwsh scripts/refresh-schedule.ps1 -Source fixture

.NOTES
    退出码：0 = 成功；1 = 刷新失败；2 = 前置或输入不合法。
#>
[CmdletBinding()]
param(
    [ValidateSet('fixture')]
    [string]$Source = 'fixture',
    [string]$Fixture,
    [switch]$DryRun,
    [int]$SimulateFailures = 0,
    [switch]$LicenseExpired
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}
if ([string]::IsNullOrWhiteSpace($Fixture)) {
    $Fixture = Join-Path $repoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
}
if ($SimulateFailures -le 0 -and -not $LicenseExpired -and -not (Test-Path -LiteralPath $Fixture -PathType Leaf)) {
    Write-Host ('[FAIL] fixture 不存在: {0}' -f $Fixture) -ForegroundColor Red
    exit 2
}

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

Push-Location (Join-Path $repoRoot 'services/facts')
try {
    $args = @('run', './cmd/refresh', '-source', $Source)
    if ($SimulateFailures -gt 0) { $args += @('-simulate-failure', $SimulateFailures) }
    if ($LicenseExpired) { $args += '-license-expired' }
    if ($SimulateFailures -le 0 -and -not $LicenseExpired) { $args += @('-fixture', $Fixture) }
    if ($DryRun) { $args += '-dry-run' }
    & go @args
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
