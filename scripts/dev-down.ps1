#Requires -Version 5.1
<#
.SYNOPSIS
    停止本地依赖容器。

.DESCRIPTION
    默认只停止并移除容器，**保留数据卷**（数据卷里是本机演练数据，删除需要显式声明）。
    需要连同数据卷一起清理时，必须同时给出 -Volumes 与 -Force，两者缺一不执行。

    本脚本不会删除其它项目的容器或卷。

.PARAMETER Volumes
    同时删除本项目的数据卷。必须与 -Force 同时使用。

.PARAMETER Force
    确认执行破坏性动作。

.EXAMPLE
    pwsh scripts/dev-down.ps1

.EXAMPLE
    pwsh scripts/dev-down.ps1 -Volumes -Force

.NOTES
    退出码：0 = 完成；1 = 执行失败；2 = 参数不满足安全条件。
#>
[CmdletBinding()]
param(
    [switch]$Volumes,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure\compose\compose.yaml'

if ($Volumes -and -not $Force) {
    Write-Host '[STOP] -Volumes 会删除数据卷，必须同时给出 -Force。' -ForegroundColor Red
    Write-Host '       若只是想停容器，不带参数运行即可。' -ForegroundColor DarkGray
    exit 2
}

if (-not (Test-Path -LiteralPath $composeFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 compose 文件。' -ForegroundColor Red
    exit 2
}

$arguments = @('compose')
if (Test-Path -LiteralPath $envFile -PathType Leaf) {
    $arguments += @('--env-file', $envFile)
}
$arguments += @('-f', $composeFile, 'down')
if ($Volumes) { $arguments += '-v' }

& docker @arguments
if ($LASTEXITCODE -ne 0) {
    Write-Host '[FAIL] docker compose down 失败。' -ForegroundColor Red
    exit 1
}

if ($Volumes) {
    Write-Host '[PASS] 容器与数据卷已移除' -ForegroundColor Green
} else {
    Write-Host '[PASS] 容器已停止，数据卷保留' -ForegroundColor Green
}
exit 0
