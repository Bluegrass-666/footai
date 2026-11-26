#Requires -Version 7.0
<#
.SYNOPSIS
    F2 候选输入：读取 fixture，校验并追加到事实账本。

.DESCRIPTION
    · 只接受已登记的 S3 合成来源
    · 无冲突自动确认；互斥建立冲突簇并等待
    · -DryRun 只校验并投影，不写库

.EXAMPLE
    pwsh scripts/apply-candidate.ps1 -Fixture infrastructure/fixtures/events/goal-home.json
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Fixture,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}
$fixtureFull = $Fixture
if (-not [System.IO.Path]::IsPathRooted($fixtureFull)) {
    $fixtureFull = Join-Path $repoRoot $Fixture
}
if (-not (Test-Path -LiteralPath $fixtureFull -PathType Leaf)) {
    Write-Host ('[FAIL] fixture 不存在: {0}' -f $fixtureFull) -ForegroundColor Red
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
    $argv = @('run', './cmd/ledger-apply', '-fixture', $fixtureFull)
    if ($DryRun) { $argv += '-dry-run' }
    & go @argv
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
