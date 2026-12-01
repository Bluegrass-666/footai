#Requires -Version 5.1
<#
.SYNOPSIS
    校验黄金集用例是否符合作者 Schema（集合 0.2.0）。

.DESCRIPTION
    只读、离线：不修改文件、不启动服务、不访问网络、不读取 .env.local。

    检查顺序：
      1. 旧字段（id / steps / expect / forbid）——命中即拒绝，不猜测映射；
      2. 14 个必填字段；
      3. 枚举取值；
      4. tolerance 形状，以及 P0 的 free 必须为空；
      5. trace.doc 指向的文件存在；
      6. trace.section 能在该文件标题中定位。

    规则来源：57 号施工设计 §5、§9；附录 I §3.1。

.PARAMETER CasesDir
    用例目录，默认 packages/evaluation/cases。

.PARAMETER RepoRoot
    仓库根，用于解析 trace.doc 的相对路径，默认脚本上一级目录。

.NOTES
    退出码：0 = 全部通过；1 = 存在阻断项或目录不可读。
#>
[CmdletBinding()]
param(
    [string]$CasesDir,
    [string]$RepoRoot
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = Split-Path -Parent $PSScriptRoot
}
if ([string]::IsNullOrWhiteSpace($CasesDir)) {
    $CasesDir = Join-Path $RepoRoot 'packages\evaluation\cases'
}

$requiredFields = @(
    'case_id', 'title', 'asset_version', 'domain', 'risk_level', 'source_type',
    'capabilities', 'preconditions', 'events', 'expected', 'forbidden',
    'judgement', 'tolerance', 'trace'
)
$domains = @('facts', 'control', 'relationship', 'privacy', 'media', 'operations')
$riskLevels = @('P0', 'P1', 'P2')
$semanticValues = @('not_required', 'pending_review', 'reviewed')
$reviewValues = @('approved', 'pending')
$legacyKeys = @('id', 'steps', 'expect', 'forbid')
$boundaryChars = @(' ', "`t", '　', '.', '．', '、', '，', ',', '：', ':', '（', '(', '·', '—', '-')

$failures = New-Object System.Collections.ArrayList

function Add-Failure {
    param([string]$File, [string]$CaseId, [string]$Field, [string]$Message)
    $who = if ([string]::IsNullOrWhiteSpace($CaseId)) { $File } else { "$File $CaseId" }
    [void]$failures.Add(('[FAIL] {0} {1}: {2}' -f $who, $Field, $Message))
}

function Test-StringArray {
    param($Value)
    if ($null -eq $Value) { return $false }
    if ($Value -is [string]) { return $false }
    if (-not ($Value -is [System.Array])) { return $false }
    foreach ($item in $Value) {
        if (-not ($item -is [string])) { return $false }
    }
    return $true
}

function Get-SectionToken {
    param([string]$Section)
    $sec = $Section.Trim()
    if ($sec.StartsWith('§')) { $sec = $sec.Substring(1).Trim() }
    if (-not $sec.StartsWith('附录') -and $sec -match '\s') {
        $sec = ($sec -split '\s+')[0]
    }
    return $sec
}

function Test-SectionInFile {
    param([string]$DocPath, [string]$Section)
    $token = Get-SectionToken -Section $Section
    if ([string]::IsNullOrWhiteSpace($token)) { return $false }
    $lines = [System.IO.File]::ReadAllLines($DocPath, [System.Text.Encoding]::UTF8)
    foreach ($line in $lines) {
        if ($line -notmatch '^#{1,6}\s+(.+?)\s*$') { continue }
        $heading = $Matches[1].Trim()
        if (-not $heading.StartsWith($token)) { continue }
        if ($heading.Length -eq $token.Length) { return $true }
        $next = $heading.Substring($token.Length, 1)
        if ($boundaryChars -contains $next) { return $true }
    }
    return $false
}

if (-not (Test-Path -LiteralPath $CasesDir -PathType Container)) {
    Write-Host ('[FAIL] 用例目录不可读：{0}' -f $CasesDir) -ForegroundColor Red
    exit 1
}

$files = Get-ChildItem -LiteralPath $CasesDir -Filter '*.json' -File | Sort-Object Name
if ($files.Count -eq 0) {
    Write-Host ('[FAIL] 用例目录为空：{0}' -f $CasesDir) -ForegroundColor Red
    exit 1
}

$caseCount = 0
foreach ($file in $files) {
    try {
        $doc = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Add-Failure -File $file.Name -CaseId '' -Field 'json' -Message ('无法解析：{0}' -f $_.Exception.Message)
        continue
    }

    if ($null -eq $doc.collection_version -or -not ($doc.collection_version -is [string])) {
        Add-Failure -File $file.Name -CaseId '' -Field 'collection_version' -Message '缺失或不是字符串'
    }
    if ($null -eq $doc.domain -or -not ($doc.domain -is [string]) -or -not ($domains -contains $doc.domain)) {
        Add-Failure -File $file.Name -CaseId '' -Field 'domain' -Message ('缺失或不在枚举内：{0}' -f ($domains -join '/'))
    }
    if ($null -eq $doc.cases -or -not ($doc.cases -is [System.Array])) {
        Add-Failure -File $file.Name -CaseId '' -Field 'cases' -Message '缺失或不是数组'
        continue
    }

    foreach ($case in $doc.cases) {
        $caseCount++
        $caseId = ''
        if ($null -ne $case.PSObject.Properties['case_id']) { $caseId = [string]$case.case_id }

        # 1. 旧字段：先于任何映射判断，错误信息直接指向迁移动作。
        $legacyHit = @()
        foreach ($key in $legacyKeys) {
            if ($null -ne $case.PSObject.Properties[$key]) { $legacyHit += $key }
        }
        if ($legacyHit.Count -gt 0) {
            Add-Failure -File $file.Name -CaseId $caseId -Field ($legacyHit -join ',') -Message '旧格式字段，集合 0.2.0 不再接受；按作者 Schema 迁移'
            continue
        }

        # 2. 必填字段
        $missing = @()
        foreach ($field in $requiredFields) {
            if ($null -eq $case.PSObject.Properties[$field]) { $missing += $field }
        }
        if ($missing.Count -gt 0) {
            Add-Failure -File $file.Name -CaseId $caseId -Field ($missing -join ',') -Message '缺少必填字段'
            continue
        }

        # 3. 枚举与基本类型
        if (-not ($domains -contains $case.domain)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'domain' -Message ('不在枚举内：{0}' -f $case.domain)
        }
        if (-not ($riskLevels -contains $case.risk_level)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'risk_level' -Message ('不在枚举内：{0}' -f $case.risk_level)
        }
        if ($case.source_type -ne 'synthetic') {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'source_type' -Message '本轮只允许 synthetic'
        }
        if ($case.case_id -notmatch '^[A-Z][A-Z0-9]*(-[A-Z0-9]+)*-\d{3}$') {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'case_id' -Message '不符合 域-风险-序号'
        }
        if ($case.asset_version -notmatch '^\d+\.\d+\.\d+$') {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'asset_version' -Message '不是语义化版本'
        }
        if (-not (Test-StringArray -Value $case.capabilities)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'capabilities' -Message '必须是字符串数组'
        }
        if (-not ($case.events -is [System.Array]) -or $case.events.Count -eq 0) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'events' -Message '必须是非空数组'
        } else {
            $i = 0
            foreach ($ev in $case.events) {
                $i++
                if ($null -eq $ev.PSObject.Properties['type'] -or [string]::IsNullOrWhiteSpace([string]$ev.type)) {
                    Add-Failure -File $file.Name -CaseId $caseId -Field ("events[{0}].type" -f ($i - 1)) -Message '缺失或为空'
                }
            }
        }
        if (-not (Test-StringArray -Value $case.forbidden)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'forbidden' -Message '必须是字符串数组'
        }
        if ($null -eq $case.judgement -or $case.judgement.deterministic -ne 'required') {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'judgement.deterministic' -Message '必须是 required'
        }
        if ($null -eq $case.judgement -or -not ($semanticValues -contains $case.judgement.semantic_review)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'judgement.semantic_review' -Message ('不在枚举内：{0}' -f ($semanticValues -join '/'))
        }

        # 4. tolerance
        if ($null -eq $case.tolerance) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'tolerance' -Message '缺失'
        } else {
            foreach ($key in @('fixed', 'free')) {
                if (-not (Test-StringArray -Value $case.tolerance.$key)) {
                    Add-Failure -File $file.Name -CaseId $caseId -Field ("tolerance.{0}" -f $key) -Message '必须是字符串数组'
                }
            }
            if ($case.risk_level -eq 'P0' -and $case.tolerance.free -is [System.Array] -and $case.tolerance.free.Count -gt 0) {
                Add-Failure -File $file.Name -CaseId $caseId -Field 'tolerance.free' -Message 'P0 用例不允许声明可变字段'
            }
        }

        # 5/6. trace
        if ($null -eq $case.trace) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'trace' -Message '缺失'
            continue
        }
        if ([string]::IsNullOrWhiteSpace([string]$case.trace.risk_id)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'trace.risk_id' -Message '缺失或为空'
        }
        if (-not ($reviewValues -contains $case.trace.review_status)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'trace.review_status' -Message ('不在枚举内：{0}' -f ($reviewValues -join '/'))
        }
        if ([string]::IsNullOrWhiteSpace([string]$case.trace.retire_condition)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'trace.retire_condition' -Message '缺失或为空'
        }
        if ([string]::IsNullOrWhiteSpace([string]$case.trace.doc)) {
            Add-Failure -File $file.Name -CaseId $caseId -Field 'trace.doc' -Message '缺失或为空'
        } else {
            $docPath = Join-Path $RepoRoot ($case.trace.doc -replace '/', '\')
            if (-not (Test-Path -LiteralPath $docPath -PathType Leaf)) {
                Add-Failure -File $file.Name -CaseId $caseId -Field 'trace.doc' -Message ('文件不存在：{0}' -f $case.trace.doc)
            } elseif ([string]::IsNullOrWhiteSpace([string]$case.trace.section)) {
                Add-Failure -File $file.Name -CaseId $caseId -Field 'trace.section' -Message '缺失或为空'
            } elseif (-not (Test-SectionInFile -DocPath $docPath -Section ([string]$case.trace.section))) {
                Add-Failure -File $file.Name -CaseId $caseId -Field 'trace.section' -Message ('标题无法定位：{0}' -f $case.trace.section)
            }
        }
    }
}

if ($failures.Count -gt 0) {
    foreach ($line in $failures) { Write-Host $line -ForegroundColor Red }
    Write-Host ('[FAIL] 校验 {0} 条用例，发现 {1} 个阻断项' -f $caseCount, $failures.Count) -ForegroundColor Red
    exit 1
}

Write-Host ('[PASS] 校验 {0} 条用例，全部符合作者 Schema' -f $caseCount) -ForegroundColor Green
exit 0
