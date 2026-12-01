#Requires -Version 7.0
<#
.SYNOPSIS
    DB1 持久化门禁：迁移元数据完整、版本连续唯一、登记行存在。

.DESCRIPTION
    对应 56 号施工设计 §5 与 §7：

      · 0025 及以后的迁移 MUST 在 BEGIN 之前写八项 @ 键值头块；
      · 0001–0024 在 scripts/migration-baseline.txt 内，只报告缺口、不判失败；
      · 版本号 MUST 单调递增且不重复；
      · 新迁移 MUST 在文件内写登记行（INSERT INTO app.schema_migrations）。

    脚本只读：不连接数据库、不修改任何文件、不打印密钥。
    登记行检查只能回答"文件里有没有写"，不能证明数据库里真的存在——
    数据库对账属于运行器修复，不在本脚本范围。

.PARAMETER MigrationsDir
    可选。迁移目录，默认 infrastructure/database/migrations。

.PARAMETER BaselinePath
    可选。基线清单，默认 scripts/migration-baseline.txt。

.NOTES
    退出码：0 = 无失败（允许存在基线内缺口）；1 = 存在失败；2 = 工作区不完整。
#>
[CmdletBinding()]
param(
    [string]$MigrationsDir,
    [string]$BaselinePath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

if ([string]::IsNullOrWhiteSpace($MigrationsDir)) {
    $MigrationsDir = Join-Path $repoRoot 'infrastructure/database/migrations'
}
if ([string]::IsNullOrWhiteSpace($BaselinePath)) {
    $BaselinePath = Join-Path $repoRoot 'scripts/migration-baseline.txt'
}

if (-not (Test-Path -LiteralPath $MigrationsDir -PathType Container)) {
    Write-Host ('[FAIL] 工作区不完整：缺少迁移目录 {0}' -f $MigrationsDir) -ForegroundColor Red
    exit 2
}

$RequiredKeys = @('domain', 'retention', 'purpose', 'data-impact', 'compat', 'rollback', 'deletion', 'verify')
$EnforcedFrom = 25   # 0025 起强制
$failures = New-Object System.Collections.ArrayList
$gaps = New-Object System.Collections.ArrayList

function Add-Failure {
    param([string]$Text)
    [void]$failures.Add($Text)
}

function Add-Gap {
    param([string]$Text)
    [void]$gaps.Add($Text)
}

# ---------------------------------------------------------------------------
# 基线清单
# ---------------------------------------------------------------------------
$baseline = @{}
if (Test-Path -LiteralPath $BaselinePath -PathType Leaf) {
    foreach ($line in [System.IO.File]::ReadAllLines($BaselinePath, [System.Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $baseline[$t] = $true
        if ($t -match '^(\d{4})_') {
            if ([int]$matches[1] -ge $EnforcedFrom) {
                Add-Failure ('基线清单包含受强制检查的迁移：{0}（该清单只用于历史豁免）' -f $t)
            }
        } else {
            Add-Failure ('基线清单出现无法解析的文件名：{0}' -f $t)
        }
    }
} else {
    Add-Gap ('未找到基线清单：{0}（全部迁移按强制检查处理）' -f $BaselinePath)
}

# ---------------------------------------------------------------------------
# 扫描迁移
# ---------------------------------------------------------------------------
$files = @(Get-ChildItem -LiteralPath $MigrationsDir -Filter '*.sql' -File | Sort-Object Name)
if ($files.Count -eq 0) {
    Add-Failure ('迁移目录为空：{0}' -f $MigrationsDir)
}

$versions = @{}
$maxVersion = 0
$keyPattern = [regex]'^--\s*@([A-Za-z][A-Za-z-]*)\s*:\s*(.*)$'
$registryPattern = [regex]'(?i)insert\s+into\s+app\.schema_migrations'

foreach ($f in $files) {
    $name = $f.Name
    if ($name -notmatch '^(\d{4})_') {
        Add-Failure ('文件名不符合 NNNN_短名.sql：{0}' -f $name)
        continue
    }
    $version = [int]$matches[1]
    if ($versions.ContainsKey($version)) {
        Add-Failure ('版本号重复：{0} 与 {1} 都是 {2:D4}' -f $versions[$version], $name, $version)
    } else {
        $versions[$version] = $name
    }
    if ($version -gt $maxVersion) { $maxVersion = $version }

    $lines = [System.IO.File]::ReadAllLines($f.FullName, [System.Text.Encoding]::UTF8)
    $headerEnd = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].TrimStart().StartsWith('BEGIN', [System.StringComparison]::OrdinalIgnoreCase)) {
            $headerEnd = $i
            break
        }
    }

    $found = @{}
    for ($i = 0; $i -lt $headerEnd; $i++) {
        $m = $keyPattern.Match($lines[$i].Trim())
        if (-not $m.Success) { continue }
        $key = $m.Groups[1].Value.ToLowerInvariant()
        $value = $m.Groups[2].Value.Trim()
        if ($value -ne '') { $found[$key] = $value }
    }

    $missing = @($RequiredKeys | Where-Object { -not $found.ContainsKey($_) })
    $hasRegistry = $registryPattern.IsMatch(($lines -join "`n"))

    $inBaseline = $baseline.ContainsKey($name)
    if ($inBaseline) {
        $notes = @()
        if ($missing.Count -gt 0) { $notes += ('缺元数据键：' + ($missing -join ', ')) }
        if (-not $hasRegistry) { $notes += '无登记行' }
        if ($notes.Count -gt 0) {
            Add-Gap ('{0} —— {1}' -f $name, ($notes -join '；'))
        }
    } else {
        if ($version -lt $EnforcedFrom) {
            Add-Gap ('{0} —— 新文件但版本早于 {1:D4}，未在基线清单中' -f $name, $EnforcedFrom)
        }
        if ($missing.Count -gt 0) {
            Add-Failure ('{0} 缺少元数据键：{1}' -f $name, ($missing -join ', '))
        }
        if (-not $hasRegistry) {
            Add-Failure ('{0} 未写登记行（INSERT INTO app.schema_migrations）' -f $name)
        }
    }
}

# 版本连续性
for ($v = 1; $v -le $maxVersion; $v++) {
    if (-not $versions.ContainsKey($v)) {
        Add-Failure ('版本号缺口：缺少 {0:D4}' -f $v)
    }
}

# 基线清单指向不存在的文件
foreach ($b in $baseline.Keys) {
    $hit = $files | Where-Object { $_.Name -eq $b }
    if (-not $hit) {
        Add-Gap ('基线清单列出的文件不存在：{0}' -f $b)
    }
}

# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host 'DB1 迁移元数据检查' -ForegroundColor Cyan
Write-Host ('迁移目录：{0}' -f (Split-Path -Leaf $MigrationsDir)) -ForegroundColor DarkGray
Write-Host ('强制起点：{0:D4}；基线内：{1} 个' -f $EnforcedFrom, $baseline.Count) -ForegroundColor DarkGray
Write-Host ''

if ($gaps.Count -gt 0) {
    Write-Host ('基线内缺口（只报告，不计失败）：{0} 处' -f $gaps.Count) -ForegroundColor Yellow
    foreach ($g in $gaps) { Write-Host ('  - ' + $g) -ForegroundColor Yellow }
    Write-Host ''
}

if ($failures.Count -gt 0) {
    Write-Host ('[FAIL] 元数据检查失败：{0} 项' -f $failures.Count) -ForegroundColor Red
    foreach ($x in $failures) { Write-Host ('  - ' + $x) -ForegroundColor Red }
    exit 1
}

Write-Host ('[PASS] 强制范围内的迁移均有完整元数据（{0} 个文件）' -f $files.Count) -ForegroundColor Green
exit 0
