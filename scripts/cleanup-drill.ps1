#Requires -Version 5.1
<#
.SYNOPSIS
    本机数据清理演练：默认只读，不做任何删除。

.DESCRIPTION
    清点是"清理时会动到什么"，而不是"一键清干净"。默认 -DryRun 只列出：

      · 本项目的容器（compose 项目 football-companion）
      · 本项目的具名数据卷（名称必须以 football_companion 开头）
      · 本项目构建出的镜像（名称包含 football-companion）

    只有显式给出 -Execute 才会真正停止容器；只有同时给出 -Execute -IncludeVolumes
    才会删除数据卷。删除前会再次校验卷名前缀，任何不匹配的卷都会导致整体中止。

    本脚本永不触碰：其它项目的容器／卷／镜像、Docker 系统级对象、宿主机文件。

.PARAMETER Execute
    真正执行清理。缺省时为演练模式。

.PARAMETER IncludeVolumes
    连数据卷一起删除。必须与 -Execute 同时使用。

.EXAMPLE
    pwsh scripts/cleanup-drill.ps1

.EXAMPLE
    pwsh scripts/cleanup-drill.ps1 -Execute

.EXAMPLE
    pwsh scripts/cleanup-drill.ps1 -Execute -IncludeVolumes

.NOTES
    退出码：0 = 完成（含演练）；1 = 执行失败；2 = 安全校验不通过。
#>
[CmdletBinding()]
param(
    [switch]$Execute,
    [switch]$IncludeVolumes
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure\compose\compose.yaml'

$projectName = 'football-companion'
$volumePrefix = 'football_companion'

$mode = '演练（只读）'
if ($Execute) { $mode = '执行' }
if ($Execute -and $IncludeVolumes) { $mode = '执行（含数据卷）' }

Write-Host ('清理演练 —— 模式：{0}' -f $mode) -ForegroundColor Cyan
Write-Host ('工作区：{0}' -f (Split-Path -Leaf $repoRoot)) -ForegroundColor DarkGray
Write-Host ''

# ---------- 清点：容器 ----------
$containerIds = @(& docker ps -a `
    --filter ('label=com.docker.compose.project=' + $projectName) `
    --format '{{.ID}}|{{.Names}}|{{.Status}}' 2>$null)
Write-Host ('容器（项目 {0}）：{1} 个' -f $projectName, $containerIds.Count) -ForegroundColor White
foreach ($c in $containerIds) {
    if ([string]::IsNullOrWhiteSpace($c)) { continue }
    $parts = $c -split '\|'
    Write-Host ('  - {0}  [{1}]' -f $parts[1], $parts[2]) -ForegroundColor DarkGray
}

# ---------- 清点：数据卷 ----------
$allVolumes = @(& docker volume ls --format '{{.Name}}' 2>$null)
$projectVolumes = @($allVolumes | Where-Object { $_ -like ($volumePrefix + '*') })
Write-Host ('数据卷（前缀 {0}*）：{1} 个' -f $volumePrefix, $projectVolumes.Count) -ForegroundColor White
foreach ($v in $projectVolumes) {
    Write-Host ('  - {0}' -f $v) -ForegroundColor DarkGray
}

$foreignVolumes = @($allVolumes | Where-Object { $_ -like ('*' + $volumePrefix + '*') -and $_ -notlike ($volumePrefix + '*') })
if ($foreignVolumes.Count -gt 0) {
    Write-Host '[STOP] 发现名称相似但不属于本项目的卷，已中止。' -ForegroundColor Red
    $foreignVolumes | ForEach-Object { Write-Host ('  - {0}' -f $_) -ForegroundColor Red }
    exit 2
}

# ---------- 清点：镜像 ----------
$images = @(& docker images --format '{{.Repository}}:{{.Tag}}' 2>$null |
    Where-Object { $_ -like ('*' + $projectName + '*') })
Write-Host ('镜像（名称含 {0}）：{1} 个' -f $projectName, $images.Count) -ForegroundColor White
foreach ($i in $images) { Write-Host ('  - {0}' -f $i) -ForegroundColor DarkGray }

Write-Host ''
Write-Host '不会触碰：其它项目的容器／卷／镜像、Docker 系统对象、宿主机文件。' -ForegroundColor DarkGray
Write-Host ''

if (-not $Execute) {
    Write-Host '[DRY-RUN] 未执行任何删除。确认无误后加 -Execute；需要删卷再加 -IncludeVolumes。' -ForegroundColor Yellow
    exit 0
}

if ($IncludeVolumes) {
    if ($projectVolumes.Count -eq 0) {
        Write-Host '没有匹配的数据卷，跳过卷删除。' -ForegroundColor DarkGray
    } else {
        # 二次校验：只允许删除前缀匹配的卷
        foreach ($v in $projectVolumes) {
            if (-not $v.StartsWith($volumePrefix)) {
                Write-Host ('[STOP] 卷名不符合项目前缀，已中止：{0}' -f $v) -ForegroundColor Red
                exit 2
            }
        }
        foreach ($v in $projectVolumes) {
            & docker volume rm $v | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Host ('[FAIL] 删除数据卷失败：{0}' -f $v) -ForegroundColor Red
                exit 1
            }
            Write-Host ('已删除数据卷：{0}' -f $v) -ForegroundColor Yellow
        }
    }
}

if ($containerIds.Count -gt 0) {
    $args = @('compose')
    if (Test-Path -LiteralPath $envFile -PathType Leaf) { $args += @('--env-file', $envFile) }
    $args += @('-f', $composeFile, 'down')
    & docker @args
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[FAIL] 停止容器失败。' -ForegroundColor Red
        exit 1
    }
    Write-Host '已停止并移除本项目容器' -ForegroundColor Yellow
}

Write-Host ''
Write-Host '[PASS] 清理完成' -ForegroundColor Green
exit 0
