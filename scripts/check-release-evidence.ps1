#Requires -Version 7.0
<#
.SYNOPSIS
    RG1 发布证据包结构自检：六条断言，只读、不联网、不启动服务。

.DESCRIPTION
    对应 59 号施工设计 §6.2 与 §7.2。RG1 只断言"证据包结构完整、没有把未验证写成通过"，
    **不断言证据质量**，也不是发布许可。发布由人按 decision.md 作出。

    六条断言（任一失败即非零）：
      (1) manifest.json 存在、合法，candidate 与目录名一致，必需键齐全；
      (2) scope.exclusions 与 platforms / media 不重叠，且不含移动端开放；
      (3) gates 恰好 7 条 PG0–PG6；pass/limited 必须有存在且非空的证据文件；
      (4) scenarios 恰好 15 条 SC1–SC15；covered 必须有证据；pass/limited 的门至少引用一个 covered 场景；
      (5) decision 与 decision.md 一致；有 blocked 门时只能是 limited/paused 且关闭清单非空；
      (6) review_date 晚于 generated，且未过期（早于今天视为过期）。

    decision.md 的可解析约定：文件中必须有一行形如 `决定：controlled`（也接受
    `- 决定: limited`、`**决定**：paused`、`Decision: limited`；加粗标记会被忽略），
    值取 controlled/limited/paused，且与 manifest.decision 相同。

.PARAMETER Candidate
    候选目录名，形如 2026.12.1。相对 -ReleaseRoot。

.PARAMETER ReleaseRoot
    可选。证据包根目录，默认 docs/release。测试时可指向临时目录。

.PARAMETER ReportPath
    可选。给了就额外写一份 Markdown 明细；经 acceptance.ps1 汇总时不必提供。

.NOTES
    退出码：0 = 六条全过；1 = 存在结构错误；3 = 前置缺失（无候选目录 / 无 manifest.json）。
    证据路径一律写成仓库相对路径；绝对路径判失败（避免把个人路径写进档案）。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Candidate,

    [string]$ReleaseRoot = 'docs/release',

    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

$requiredKeys = @('candidate', 'generated', 'scope', 'versions', 'gates', 'scenarios', 'decision', 'closed_capabilities', 'decided_by', 'review_date')
$verdictEnum = @('pass', 'limited', 'blocked', 'unverified')
$statusEnum = @('covered', 'partial', 'missing', 'manual')
$decisionEnum = @('controlled', 'limited', 'paused')
$platformEnum = @('web', 'web-narrow', 'screen-reader', 'reduced-motion')
$mediaEnum = @('text', 'voice', 'stage', 'memory', 'proactive')
# 移动端只能出现在排除项里，不能出现在开放平台里。
$exclusionEnum = $platformEnum + $mediaEnum + @('mobile')
$expectedGates = @('PG0', 'PG1', 'PG2', 'PG3', 'PG4', 'PG5', 'PG6')
$expectedScenarios = @(1..15 | ForEach-Object { 'SC{0}' -f $_ })

$results = New-Object System.Collections.ArrayList

function Add-Check {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    [void]$results.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
}

function Fail-Prerequisite {
    param([string]$Detail)
    Write-Host ('[未配置] RG1：{0}' -f $Detail) -ForegroundColor Yellow
    Write-Host 'RG1 未执行；这不是通过。' -ForegroundColor Yellow
    exit 3
}

# --- 前置 ---------------------------------------------------------------
if ([string]::IsNullOrWhiteSpace($Candidate)) { Fail-Prerequisite '缺少 -Candidate' }
if ($Candidate -notmatch '^\d{4}\.\d{2}\.\d+$') {
    Fail-Prerequisite ('候选名不合法：{0}（应形如 2026.12.1）' -f $Candidate)
}

$releaseFull = if ([System.IO.Path]::IsPathRooted($ReleaseRoot)) { $ReleaseRoot } else { Join-Path $repoRoot ($ReleaseRoot -replace '/', '\') }
$candidateFull = Join-Path $releaseFull $Candidate
if (-not (Test-Path -LiteralPath $candidateFull -PathType Container)) {
    Fail-Prerequisite ('候选目录不存在：{0}/{1}' -f $ReleaseRoot, $Candidate)
}
$manifestPath = Join-Path $candidateFull 'manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    Fail-Prerequisite ('缺少 manifest.json：{0}/{1}/manifest.json' -f $ReleaseRoot, $Candidate)
}

# 相对路径的证据是否存在且非空；绝对路径直接判失败。
function Test-EvidencePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return @{ Ok = $false; Why = '空路径' } }
    if ([System.IO.Path]::IsPathRooted($Path)) { return @{ Ok = $false; Why = ('绝对路径不允许：{0}' -f $Path) } }
    $full = Join-Path $repoRoot ($Path -replace '/', '\')
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return @{ Ok = $false; Why = ('文件不存在：{0}' -f $Path) } }
    if ((Get-Item -LiteralPath $full).Length -le 0) { return @{ Ok = $false; Why = ('文件为空：{0}' -f $Path) } }
    return @{ Ok = $true; Why = '' }
}

# --- (1) manifest 合法 ---------------------------------------------------
$manifest = $null
try {
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
    Add-Check -Name '(1) manifest 合法' -Ok $false -Detail ('JSON 解析失败：{0}' -f $_.Exception.Message)
}
if ($null -ne $manifest) {
    $missingKeys = @($requiredKeys | Where-Object { $null -eq $manifest.PSObject.Properties[$_] })
    if ($missingKeys.Count -gt 0) {
        Add-Check -Name '(1) manifest 合法' -Ok $false -Detail ('缺少必需键：{0}' -f ($missingKeys -join ', '))
    } elseif ($manifest.candidate -ne $Candidate) {
        Add-Check -Name '(1) manifest 合法' -Ok $false -Detail ('candidate 与目录名不一致：{0} ≠ {1}' -f $manifest.candidate, $Candidate)
    } else {
        Add-Check -Name '(1) manifest 合法' -Ok $true -Detail '字段齐全，候选名一致'
    }
}

if ($null -eq $manifest) {
    # 没有 manifest，其余断言无法执行；按结构错误处理，不冒充通过。
    Write-Host '[FAIL] RG1 (1) manifest 合法：无法解析，其余断言未执行' -ForegroundColor Red
    exit 1
}

$gates = @($manifest.gates)
$scenarios = @($manifest.scenarios)

# --- (2) 范围一致性 ------------------------------------------------------
$scopeProblems = New-Object System.Collections.ArrayList
$platforms = @($manifest.scope.platforms)
$media = @($manifest.scope.media)
$exclusions = @($manifest.scope.exclusions)
$badPlatforms = @($platforms | Where-Object { $platformEnum -notcontains $_ })
if ($badPlatforms.Count -gt 0) { [void]$scopeProblems.Add(('未知平台：{0}' -f ($badPlatforms -join ', '))) }
$badMedia = @($media | Where-Object { $mediaEnum -notcontains $_ })
if ($badMedia.Count -gt 0) { [void]$scopeProblems.Add(('未知媒介：{0}' -f ($badMedia -join ', '))) }
$overlap = @($exclusions | Where-Object { $platforms -contains $_ -or $media -contains $_ })
if ($overlap.Count -gt 0) { [void]$scopeProblems.Add(('排除项与开放项重叠：{0}' -f ($overlap -join ', '))) }
$unknownExclusions = @($exclusions | Where-Object { $exclusionEnum -notcontains $_ })
if ($unknownExclusions.Count -gt 0) { [void]$scopeProblems.Add(('未知排除项：{0}' -f ($unknownExclusions -join ', '))) }
if ($platforms -contains 'mobile') { [void]$scopeProblems.Add('移动端默认排除，不得出现在开放平台里') }
Add-Check -Name '(2) 范围一致' -Ok ($scopeProblems.Count -eq 0) -Detail ($(if ($scopeProblems.Count -eq 0) { '排除项与开放项不重叠' } else { $scopeProblems -join '；' }))

# --- (3) 门的证据 --------------------------------------------------------
$gateProblems = New-Object System.Collections.ArrayList
$gateIds = @($gates | ForEach-Object { $_.id })
$missingGates = @($expectedGates | Where-Object { $gateIds -notcontains $_ })
if ($missingGates.Count -gt 0) { [void]$gateProblems.Add(('缺少门：{0}' -f ($missingGates -join ', '))) }
if ($gateIds.Count -ne $expectedGates.Count) { [void]$gateProblems.Add(('门数量应为 7，实际 {0}' -f $gateIds.Count)) }
if (@($gateIds | Sort-Object -Unique).Count -ne $gateIds.Count) { [void]$gateProblems.Add('门编号重复') }
$coveredIds = @($scenarios | Where-Object { $_.status -eq 'covered' } | ForEach-Object { $_.id })
foreach ($g in $gates) {
    if ($verdictEnum -notcontains $g.verdict) {
        [void]$gateProblems.Add(('{0} 结论不在枚举内：{1}' -f $g.id, $g.verdict))
        continue
    }
    if ($g.verdict -eq 'pass' -or $g.verdict -eq 'limited') {
        $ev = @($g.evidence)
        if ($ev.Count -eq 0) { [void]$gateProblems.Add(('{0} 为 {1} 但无证据' -f $g.id, $g.verdict)); continue }
        foreach ($p in $ev) {
            $r = Test-EvidencePath -Path $p
            if (-not $r.Ok) { [void]$gateProblems.Add(('{0}：{1}' -f $g.id, $r.Why)) }
        }
        $refs = @($g.scenarios)
        if ($refs.Count -eq 0) {
            [void]$gateProblems.Add(('{0} 为 {1} 但未引用任何场景' -f $g.id, $g.verdict))
        } else {
            $unknown = @($refs | Where-Object { $expectedScenarios -notcontains $_ })
            if ($unknown.Count -gt 0) { [void]$gateProblems.Add(('{0} 引用未知场景：{1}' -f $g.id, ($unknown -join ', '))) }
            $coveredRefs = @($refs | Where-Object { $coveredIds -contains $_ })
            if ($coveredRefs.Count -eq 0) {
                [void]$gateProblems.Add(('{0} 为 {1}，但引用的场景里没有 covered（partial/missing 不能作为唯一依据）' -f $g.id, $g.verdict))
            }
        }
    }
}
Add-Check -Name '(3) 门的证据' -Ok ($gateProblems.Count -eq 0) -Detail ($(if ($gateProblems.Count -eq 0) { '7 门齐全，证据文件均存在且非空' } else { $gateProblems -join '；' }))

# --- (4) 场景完整性 ------------------------------------------------------
$scenarioProblems = New-Object System.Collections.ArrayList
$scenarioIds = @($scenarios | ForEach-Object { $_.id })
$missingScenarios = @($expectedScenarios | Where-Object { $scenarioIds -notcontains $_ })
if ($missingScenarios.Count -gt 0) { [void]$scenarioProblems.Add(('缺少场景：{0}' -f ($missingScenarios -join ', '))) }
if ($scenarioIds.Count -ne $expectedScenarios.Count) { [void]$scenarioProblems.Add(('场景数量应为 15，实际 {0}' -f $scenarioIds.Count)) }
foreach ($s in $scenarios) {
    if ($statusEnum -notcontains $s.status) {
        [void]$scenarioProblems.Add(('{0} 状态不在枚举内：{1}' -f $s.id, $s.status))
        continue
    }
    if ($s.status -eq 'covered') {
        if (@($s.evidence).Count -eq 0) { [void]$scenarioProblems.Add(('{0} 标为 covered 但无证据' -f $s.id)); continue }
        foreach ($p in @($s.evidence)) {
            $r = Test-EvidencePath -Path $p
            if (-not $r.Ok) { [void]$scenarioProblems.Add(('{0}：{1}' -f $s.id, $r.Why)) }
        }
    }
}
Add-Check -Name '(4) 场景完整' -Ok ($scenarioProblems.Count -eq 0) -Detail ($(if ($scenarioProblems.Count -eq 0) { '15 个场景齐全，covered 均有证据' } else { $scenarioProblems -join '；' }))

# --- (5) 决定一致性 ------------------------------------------------------
$decisionProblems = New-Object System.Collections.ArrayList
if ($decisionEnum -notcontains $manifest.decision) {
    [void]$decisionProblems.Add(('decision 不在枚举内：{0}' -f $manifest.decision))
}
$decisionPath = Join-Path $candidateFull 'decision.md'
if (-not (Test-Path -LiteralPath $decisionPath -PathType Leaf)) {
    [void]$decisionProblems.Add('缺少 decision.md')
} else {
    $text = Get-Content -LiteralPath $decisionPath -Raw -Encoding UTF8
    $m = [regex]::Match($text, '(?im)^[^\r\n]*?\*{0,2}(?:决定|decision)\*{0,2}\s*[:：]\s*(controlled|limited|paused)\s*$')
    if (-not $m.Success) {
        [void]$decisionProblems.Add('decision.md 缺少可解析的一行「决定：controlled|limited|paused」')
    } elseif ($m.Groups[1].Value -ne $manifest.decision) {
        [void]$decisionProblems.Add(('decision.md 写的是 {0}，manifest 是 {1}' -f $m.Groups[1].Value, $manifest.decision))
    }
}
$blocked = @($gates | Where-Object { $_.verdict -eq 'blocked' })
if ($blocked.Count -gt 0) {
    if ($manifest.decision -ne 'limited' -and $manifest.decision -ne 'paused') {
        [void]$decisionProblems.Add(('存在 blocked 门（{0}），决定只能是 limited 或 paused' -f (($blocked | ForEach-Object { $_.id }) -join ', ')))
    }
    if (@($manifest.closed_capabilities).Count -eq 0) {
        [void]$decisionProblems.Add('存在 blocked 门，但 closed_capabilities 为空')
    }
}
Add-Check -Name '(5) 决定一致' -Ok ($decisionProblems.Count -eq 0) -Detail ($(if ($decisionProblems.Count -eq 0) { '决策一致，关闭清单与门结论相符' } else { $decisionProblems -join '；' }))

# --- (6) 有效期 ----------------------------------------------------------
$dateProblems = New-Object System.Collections.ArrayList
$fmt = 'yyyy-MM-dd'
$generated = [datetime]::MinValue
$review = [datetime]::MinValue
if (-not [datetime]::TryParseExact([string]$manifest.generated, $fmt, $null, 'None', [ref]$generated)) {
    [void]$dateProblems.Add(('generated 不是 yyyy-MM-dd：{0}' -f $manifest.generated))
}
if (-not [datetime]::TryParseExact([string]$manifest.review_date, $fmt, $null, 'None', [ref]$review)) {
    [void]$dateProblems.Add(('review_date 不是 yyyy-MM-dd：{0}' -f $manifest.review_date))
}
if ($dateProblems.Count -eq 0) {
    if ($review -le $generated) { [void]$dateProblems.Add('review_date 必须晚于 generated') }
    if ($review -lt (Get-Date).Date) { [void]$dateProblems.Add(('证据包已过期（复核日 {0}），对下一次候选无效' -f $review.ToString($fmt))) }
}
Add-Check -Name '(6) 有效期' -Ok ($dateProblems.Count -eq 0) -Detail ($(if ($dateProblems.Count -eq 0) { ('复核日 {0} 有效' -f $review.ToString($fmt)) } else { $dateProblems -join '；' }))

# --- 输出 ---------------------------------------------------------------
Write-Host ''
Write-Host ('RG1 发布证据包自检：{0}' -f $Candidate) -ForegroundColor Cyan
foreach ($r in $results) {
    $label = if ($r.Ok) { 'PASS' } else { 'FAIL' }
    $color = if ($r.Ok) { 'Green' } else { 'Red' }
    Write-Host ('[{0}] {1}  {2}' -f $label, $r.Name, $r.Detail) -ForegroundColor $color
}

$failedCount = @($results | Where-Object { -not $_.Ok }).Count
$conclusion = if ($failedCount -eq 0) { '结构通过' } else { '阻断' }
Write-Host ''
Write-Host ('结论：{0}（失败 {1} / 共 {2}）' -f $conclusion, $failedCount, $results.Count) -ForegroundColor $(if ($failedCount -eq 0) { 'Green' } else { 'Red' })
Write-Host 'RG1 通过不是发布许可：发布由人按 decision.md 作出。' -ForegroundColor Yellow

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $reportFull = $ReportPath
    if (-not [System.IO.Path]::IsPathRooted($reportFull)) { $reportFull = Join-Path $repoRoot ($reportFull -replace '/', '\') }
    $dir = Split-Path -Parent $reportFull
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine(('# RG1 发布证据包自检：{0}' -f $Candidate)); [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('- 生成时间：{0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    [void]$sb.AppendLine(('- 结论：**{0}**（失败 {1} / 共 {2}）' -f $conclusion, $failedCount, $results.Count)); [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| 断言 | 结果 | 说明 |'); [void]$sb.AppendLine('| --- | --- | --- |')
    foreach ($r in $results) { [void]$sb.AppendLine(('| {0} | {1} | {2} |' -f $r.Name, $(if ($r.Ok) { '通过' } else { '阻断' }), $r.Detail.Replace('|', '\|'))) }
    [void]$sb.AppendLine(''); [void]$sb.AppendLine('> RG1 通过不是发布许可；本报告只证明证据包结构完整。')
    [System.IO.File]::WriteAllText($reportFull, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ('报告已写入：{0}' -f $reportFull) -ForegroundColor DarkGray
}

if ($failedCount -gt 0) { exit 1 }
exit 0
