#Requires -Version 5.1
<#
.SYNOPSIS
    S0 环境基线核验：工具版本 / 磁盘余量 / 工作区位置与可写性。

.DESCRIPTION
    逐项核验本机是否满足 S0 基线，并与 docs/handover/environment-baseline.txt 比对。

    比对规则：
      · 实际版本必须以基线值开头（`1.27` 接受 `1.27.4`；`7.7` 不接受 `7.6.0`）
      · 基线值为 `*` 时只记录版本、不判定差异（用于"随主 SDK 提供"的组件）
      · 基线文件缺失或不可解析 → 退出码 2，不做任何宽松放行

    本脚本只读：不安装工具、不修改 PATH、不写系统配置、不读取或打印环境变量值。

.PARAMETER BaselinePath
    基线文件路径。默认 docs/handover/environment-baseline.txt。

.PARAMETER ReportPath
    可选。把结果写成 Markdown 报告（用于 docs/acceptance）。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify-env.ps1

.EXAMPLE
    pwsh scripts/verify-env.ps1 -ReportPath docs/acceptance/S0-verify-env.md

.NOTES
    退出码：0 = 全部通过；1 = 存在阻断项；2 = 基线文件缺失或不可解析。
#>
[CmdletBinding()]
param(
    [string]$BaselinePath,
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($BaselinePath)) {
    $BaselinePath = Join-Path $repoRoot 'docs\handover\environment-baseline.txt'
}

$results = New-Object System.Collections.ArrayList

function Add-Result {
    param(
        [string]$Item,
        [string]$Target,
        [string]$Actual,
        [string]$Status,
        [string]$Note
    )
    [void]$results.Add([pscustomobject]@{
        Item   = $Item
        Target = $Target
        Actual = $Actual
        Status = $Status
        Note   = $Note
    })
}

function Get-VersionFrom {
    param([string]$Text, [string]$Pattern)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $m = [regex]::Match($Text, $Pattern)
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Test-VersionSatisfies {
    param([string]$Target, [string]$Actual)
    if ([string]::IsNullOrWhiteSpace($Target)) { return $false }
    if ($Target -eq '*') { return $true }
    if ([string]::IsNullOrWhiteSpace($Actual)) { return $false }
    return $Actual.StartsWith($Target, [System.StringComparison]::OrdinalIgnoreCase)
}

# ---------------------------------------------------------------------------
# 1. 读取基线
# ---------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $BaselinePath -PathType Leaf)) {
    Write-Host "[FAIL] 基线文件不存在：$BaselinePath" -ForegroundColor Red
    Write-Host "       先建立基线（见 docs/handover/README.md），再运行本脚本。" -ForegroundColor DarkGray
    exit 2
}

$baseline = @{}
foreach ($rawLine in [System.IO.File]::ReadAllLines($BaselinePath, [System.Text.Encoding]::UTF8)) {
    $t = $rawLine.Trim()
    if ($t.Length -eq 0) { continue }
    if ($t.StartsWith('#')) { continue }
    $eq = $t.IndexOf('=')
    if ($eq -lt 1) { continue }
    $key = $t.Substring(0, $eq).Trim().ToLowerInvariant()
    $val = $t.Substring($eq + 1).Trim()
    $baseline[$key] = $val
}

if ($baseline.Count -eq 0) {
    Write-Host "[FAIL] 基线文件没有可解析的 key = value 行：$BaselinePath" -ForegroundColor Red
    exit 2
}

# ---------------------------------------------------------------------------
# 2. 工具版本
# ---------------------------------------------------------------------------
$probes = @(
    [pscustomobject]@{
        Key = 'pwsh'; Label = 'PowerShell 7'; Command = 'pwsh'; Arguments = @('--version')
        Pattern = '(\d+\.\d+\.\d+)'
        Hint = 'winget install --id Microsoft.PowerShell -e --source winget'
    },
    [pscustomobject]@{
        Key = 'go'; Label = 'Go'; Command = 'go'; Arguments = @('version')
        Pattern = 'go(\d+\.\d+(?:\.\d+)?)'
        Hint = '解压到 D:\tools\go，并把 D:\tools\go\bin 加入用户 PATH'
    },
    [pscustomobject]@{
        Key = 'flutter'; Label = 'Flutter'; Command = 'flutter'; Arguments = @('--version')
        Pattern = 'Flutter\s+(\d+\.\d+\.\d+)'
        Hint = '解压到 D:\tools\flutter，并把 D:\tools\flutter\bin 加入用户 PATH'
    },
    [pscustomobject]@{
        Key = 'dart'; Label = 'Dart'; Command = 'dart'; Arguments = @('--version')
        Pattern = '(\d+\.\d+\.\d+)'
        Hint = '随 Flutter SDK 提供，不应单独安装'
    }
)

foreach ($p in $probes) {
    $target = ''
    if ($baseline.ContainsKey($p.Key)) { $target = $baseline[$p.Key] }

    $command = Get-Command $p.Command -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        Add-Result -Item $p.Label -Target $target -Actual '(未安装)' -Status 'FAIL' -Note $p.Hint
        continue
    }

    $text = ''
    try { $text = (& $p.Command @($p.Arguments) 2>&1 | Out-String) } catch { $text = '' }
    $version = Get-VersionFrom -Text $text -Pattern $p.Pattern
    if ([string]::IsNullOrWhiteSpace($version)) { $version = '(无法解析)' }

    if (Test-VersionSatisfies -Target $target -Actual $version) {
        $note = ''
        if ($target -eq '*') { $note = '基线未冻结版本，仅记录' }
        Add-Result -Item $p.Label -Target $target -Actual $version -Status 'PASS' -Note $note
    } else {
        Add-Result -Item $p.Label -Target $target -Actual $version -Status 'FAIL' `
            -Note ("基线要求以 {0} 开头" -f $target)
    }
}

# ---------------------------------------------------------------------------
# 3. Docker（存在性 + 服务端可达 + Compose v2）
# ---------------------------------------------------------------------------
$dockerCommand = Get-Command 'docker' -ErrorAction SilentlyContinue
if ($null -eq $dockerCommand) {
    Add-Result -Item 'Docker CLI' -Target '存在即可' -Actual '(未安装)' -Status 'FAIL' `
        -Note 'winget install --id Docker.DockerDesktop -e --source winget'
    Add-Result -Item 'Docker Server' -Target '可连接' -Actual '(不可达)' -Status 'FAIL' `
        -Note '依赖 Docker CLI 先就绪'
    Add-Result -Item 'Docker Compose' -Target 'v2' -Actual '(不可用)' -Status 'FAIL' `
        -Note '依赖 Docker CLI 先就绪'
} else {
    $dockerText = ''
    try { $dockerText = (& docker --version 2>&1 | Out-String) } catch { $dockerText = '' }
    $dockerVersion = Get-VersionFrom -Text $dockerText -Pattern 'Docker version\s+v?(\d+\.\d+\.\d+)'
    if ([string]::IsNullOrWhiteSpace($dockerVersion)) { $dockerVersion = '(无法解析)' }
    Add-Result -Item 'Docker CLI' -Target '存在即可' -Actual $dockerVersion -Status 'PASS' `
        -Note 'Docker Desktop 版本需在 S0 交接记录中人工填写'

    $serverVersion = $null
    try {
        $serverText = (& docker info --format '{{.ServerVersion}}' 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($serverText)) {
            $serverVersion = $serverText
        }
    } catch {
        $serverVersion = $null
    }

    if ($null -eq $serverVersion) {
        Add-Result -Item 'Docker Server' -Target '可连接' -Actual '(不可达)' -Status 'FAIL' `
            -Note '启动 Docker Desktop，确认 CPU 虚拟化已开启（wsl --update）'
    } else {
        Add-Result -Item 'Docker Server' -Target '可连接' -Actual $serverVersion -Status 'PASS' -Note ''
    }

    $composeTarget = '2.'
    if ($baseline.ContainsKey('compose')) { $composeTarget = $baseline['compose'] }

    $composeText = ''
    try { $composeText = (& docker compose version 2>&1 | Out-String) } catch { $composeText = '' }
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($composeText)) {
        Add-Result -Item 'Docker Compose' -Target $composeTarget -Actual '(不可用)' -Status 'FAIL' `
            -Note '需要 Docker Compose v2（docker compose 子命令）'
    } else {
        $composeVersion = Get-VersionFrom -Text $composeText -Pattern 'v?(\d+\.\d+(?:\.\d+)?)'
        if ([string]::IsNullOrWhiteSpace($composeVersion)) { $composeVersion = '(无法解析)' }
        if (Test-VersionSatisfies -Target $composeTarget -Actual $composeVersion) {
            Add-Result -Item 'Docker Compose' -Target $composeTarget -Actual $composeVersion -Status 'PASS' -Note ''
        } else {
            Add-Result -Item 'Docker Compose' -Target $composeTarget -Actual $composeVersion -Status 'FAIL' `
                -Note '需要 Compose v2'
        }
    }
}

# ---------------------------------------------------------------------------
# 4. 磁盘余量
# ---------------------------------------------------------------------------
$minFreeGb = 30
if ($baseline.ContainsKey('min_free_gb')) {
    $parsed = 0
    if ([int]::TryParse($baseline['min_free_gb'], [ref]$parsed)) { $minFreeGb = $parsed }
}

$driveLetter = ([System.IO.Path]::GetPathRoot($repoRoot)).TrimEnd('\').TrimEnd(':')
try {
    $freeGb = [math]::Round(((Get-PSDrive -Name $driveLetter).Free / 1GB), 1)
    if ($freeGb -ge $minFreeGb) {
        Add-Result -Item ("磁盘 {0}: 可用" -f $driveLetter) -Target ("≥ {0} GB" -f $minFreeGb) `
            -Actual ("{0} GB" -f $freeGb) -Status 'PASS' -Note ''
    } else {
        Add-Result -Item ("磁盘 {0}: 可用" -f $driveLetter) -Target ("≥ {0} GB" -f $minFreeGb) `
            -Actual ("{0} GB" -f $freeGb) -Status 'FAIL' `
            -Note '把 SDK、镜像与构建缓存迁到余量更大的盘，清理后再继续'
    }
} catch {
    Add-Result -Item ("磁盘 {0}: 可用" -f $driveLetter) -Target ("≥ {0} GB" -f $minFreeGb) `
        -Actual '(无法读取)' -Status 'FAIL' -Note '无法获取磁盘余量，先确认路径有效'
}

# ---------------------------------------------------------------------------
# 5. 工作区位置与可写性
# ---------------------------------------------------------------------------
$rootLower = $repoRoot.ToLowerInvariant()
$suspectTokens = @('\desktop\', '\downloads\', 'onedrive', '\appdata\')
$hit = $false
foreach ($token in $suspectTokens) {
    if ($rootLower.Contains($token)) { $hit = $true; break }
}
if ($hit) {
    Add-Result -Item '工作区位置' -Target '非桌面/下载/同步盘' -Actual '(位于个人目录)' -Status 'WARN' `
        -Note '44 号 §3.3 要求工作区不在桌面、下载目录或同步盘；迁移后重新核验'
} else {
    Add-Result -Item '工作区位置' -Target '非桌面/下载/同步盘' -Actual '符合' -Status 'PASS' -Note ''
}

$probeFile = Join-Path $repoRoot ('.write-check-' + [guid]::NewGuid().ToString('N'))
$writable = $false
try {
    [System.IO.File]::WriteAllText($probeFile, 'probe')
    $writable = Test-Path -LiteralPath $probeFile
} catch {
    $writable = $false
} finally {
    if (Test-Path -LiteralPath $probeFile) {
        Remove-Item -LiteralPath $probeFile -Force -ErrorAction SilentlyContinue
    }
}
if ($writable -and -not (Test-Path -LiteralPath $probeFile)) {
    Add-Result -Item '工作区可写' -Target '可创建并删除临时文件' -Actual '通过' -Status 'PASS' -Note ''
} else {
    Add-Result -Item '工作区可写' -Target '可创建并删除临时文件' -Actual '失败' -Status 'FAIL' `
        -Note '检查目录权限、是否被同步工具占用'
}

Add-Result -Item '基线文件' -Target '存在且可解析' -Actual (Split-Path -Leaf $BaselinePath) -Status 'PASS' `
    -Note ("{0} 项 key/value" -f $baseline.Count)

# ---------------------------------------------------------------------------
# 6. 输出
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host 'S0 环境基线核验' -ForegroundColor Cyan
Write-Host ('工作区: {0}' -f $repoRoot) -ForegroundColor DarkGray
Write-Host ('基线:   {0}' -f $BaselinePath) -ForegroundColor DarkGray
Write-Host ''

foreach ($r in $results) {
    $color = 'Yellow'
    if ($r.Status -eq 'PASS') { $color = 'Green' }
    if ($r.Status -eq 'FAIL') { $color = 'Red' }
    Write-Host ('[{0}] {1,-14} 基线={2,-10} 实际={3,-16} {4}' -f `
        $r.Status, $r.Item, $r.Target, $r.Actual, $r.Note) -ForegroundColor $color
}

$failCount = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$warnCount = @($results | Where-Object { $_.Status -eq 'WARN' }).Count
$passCount = @($results | Where-Object { $_.Status -eq 'PASS' }).Count

Write-Host ''
Write-Host ('结果: 通过 {0} / 警告 {1} / 阻断 {2}' -f $passCount, $warnCount, $failCount) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $reportFull = $ReportPath
    if (-not [System.IO.Path]::IsPathRooted($reportFull)) {
        $reportFull = Join-Path $repoRoot $reportFull
    }
    $dir = Split-Path -Parent $reportFull
    if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# S0 环境基线核验报告')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('- 生成时间：{0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    [void]$sb.AppendLine(('- 工作区：`{0}`（相对路径，不记录个人绝对路径）' -f (Split-Path -Leaf $repoRoot)))
    [void]$sb.AppendLine(('- 基线：`{0}`' -f (Split-Path -Leaf $BaselinePath)))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| 状态 | 项目 | 基线 | 实际 | 说明 |')
    [void]$sb.AppendLine('| --- | --- | --- | --- | --- |')
    foreach ($r in $results) {
        [void]$sb.AppendLine(('| {0} | {1} | {2} | {3} | {4} |' -f `
            $r.Status, $r.Item, $r.Target, $r.Actual, $r.Note))
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('结果：通过 {0} / 警告 {1} / 阻断 {2}' -f $passCount, $warnCount, $failCount))
    [System.IO.File]::WriteAllText($reportFull, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ('报告已写入: {0}' -f $reportFull) -ForegroundColor DarkGray
}

if ($failCount -gt 0) { exit 1 }
exit 0
