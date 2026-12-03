#Requires -Version 7.0
<#
.SYNOPSIS
    F-REPLAY-1 回放入口：把合成事实流脚本按比赛分钟推进到账本。

.DESCRIPTION
    · 只调用既有候选入口；不直连确认、冲突或快照写入
    · 默认读取仓库根目录 .env.local；文件不存在时使用当前进程环境（例如远端已 source 的 .env.staging）
    · 退出码：0 成功；2 参数/脚本/配置非法；1 数据库或写入失败

.EXAMPLE
    pwsh scripts/replay-stream.ps1 -Script packages/evaluation/cases/fixtures/replay-demo-001.json -Speed 60

.EXAMPLE
    pwsh scripts/replay-stream.ps1 -Script packages/evaluation/cases/fixtures/replay-demo-001.json -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Script,
    [double]$Speed = 0,
    [switch]$DryRun,
    [string]$EnvFile
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $repoRoot '.env.local'
}
if (Test-Path -LiteralPath $EnvFile -PathType Leaf) {
    foreach ($line in [System.IO.File]::ReadAllLines($EnvFile, [System.Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
    }
    Write-Host ("[INFO] 已加载环境文件 {0}" -f $EnvFile)
} else {
    Write-Host '[INFO] 未找到环境文件，使用当前进程环境'
}

if (-not (Test-Path -LiteralPath $Script -PathType Leaf)) {
    Write-Host ('[FAIL] 脚本不存在: {0}' -f $Script) -ForegroundColor Red
    exit 2
}

$goArgs = @('run', './services/facts/cmd/replay-stream', '-script', (Resolve-Path -LiteralPath $Script).Path)
if ($Speed -gt 0) { $goArgs += @('-speed', $Speed) }
if ($DryRun) { $goArgs += '-dry-run' }

Push-Location $repoRoot
try {
    & go @goArgs
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
