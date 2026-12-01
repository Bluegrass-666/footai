#Requires -Version 5.1
<#
.SYNOPSIS
    D1–D7 阶段门禁汇总：执行检查、汇总结果、生成验收报告。

.DESCRIPTION
    对应 45 号施工设计 §9：

      · 每个阶段先跑契约与红线两项基线检查；
      · D1 额外检查三处词汇一致、无新增迁移、决策记录存在；
      · D2–D6 运行该阶段的场景脚本；脚本缺失判定为“阶段未实现”，不是跳过；
      · D7 复跑全部场景脚本与评估回归。

    报告写入 docs/acceptance/<阶段>-<YYYYMMDD>.md，含执行命令、原始输出摘要与
    **未验证项**。脚本只读：不修改业务文件、不联网、不打印密钥。

.PARAMETER Stage
    D1..D7，及 SEC1/DR1 等既有阶段；RG1 需要配合 -Candidate。

.PARAMETER Candidate
    可选。仅 RG1 使用：发布候选目录名，形如 2026.12.1。
    缺省时 RG1 判为“未配置”并阻断，不冒充通过。

.PARAMETER ProductDocsRoot
    可选。产品文档 docs 目录（含 8.附录）。也可用环境变量 FOOTBALL_PRODUCT_DOCS。
    未提供时，三处词汇一致性检查判定为“未配置”，阶段不放行。

.PARAMETER ReportPath
    可选。默认 docs/acceptance/<阶段>-<YYYYMMDD>.md。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败/未实现/未配置；2 = 工作区不完整。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('D1', 'D2', 'D3', 'D4', 'D5', 'D6', 'D7', 'I1', 'I2', 'I3', 'I4', 'I5', 'F1', 'F2', 'F3', 'F4', 'F5', 'E1', 'VP1', 'VP2', 'VP3', 'CP1', 'CP2', 'CP3', 'CP4a', 'CP4b', 'CP4c', 'CP4d', 'CP4-closeout', 'CP5a', 'CP5b', 'CP5c', 'CP5d', 'CP6a', 'CP6b', 'CP6c', 'CP6d', 'DA1', 'DA2', 'DA3', 'OC1', 'OC2', 'OC3', 'OC4', 'OC5', 'SP1', 'SP2', 'SP3', 'RT1', 'RT2', 'RT3', 'RT4', 'DB1', 'DB2', 'DB3', 'DB4', 'SEC1', 'SEC2', 'DR1', 'RG1')]
    [string]$Stage,

    [string]$Candidate,

    [string]$ProductDocsRoot,

    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path -LiteralPath (Join-Path $repoRoot 'packages\contracts') -PathType Container)) {
    Write-Host '[FAIL] 工作区不完整：缺少 packages/contracts' -ForegroundColor Red
    exit 2
}

if ([string]::IsNullOrWhiteSpace($ProductDocsRoot)) {
    $ProductDocsRoot = $env:FOOTBALL_PRODUCT_DOCS
}

$results = New-Object System.Collections.ArrayList
$outputs = New-Object System.Collections.ArrayList

function Add-Result {
    param(
        [string]$Name,
        [string]$Status,
        [string]$Detail,
        [string]$Command
    )
    [void]$results.Add([pscustomobject]@{
        Name    = $Name
        Status  = $Status
        Detail  = $Detail
        Command = $Command
    })
}

function Invoke-ChildScript {
    param([string]$RelativePath, [string[]]$ScriptArgs = @())
    $full = Join-Path $repoRoot ($RelativePath -replace '/', '\')
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        return [pscustomobject]@{ Missing = $true; Ok = $false; Code = -1; Output = '' }
    }
    $output = & pwsh -NoProfile -File $full @ScriptArgs 2>&1
    $code = $LASTEXITCODE
    return [pscustomobject]@{
        Missing = $false
        Ok      = ($code -eq 0)
        Code    = $code
        Output  = (($output | Out-String).Trim())
    }
}

function Get-TableTermNames {
    param([string]$Path)
    $set = @{}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    foreach ($line in [System.IO.File]::ReadAllLines($Path, (New-Object System.Text.UTF8Encoding($false)))) {
        $trimmed = $line.Trim()
        if (-not $trimmed.StartsWith('|')) { continue }
        $cells = @($trimmed.Trim('|') -split '\|')
        if ($cells.Count -lt 2) { continue }
        $name = $cells[0].Trim().Trim('`')
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        if ($name -match '^-+$') { continue }
        if ($name -eq '术语' -or $name -eq '中文') { continue }
        $set[$name] = $true
    }
    return $set
}

function Get-AppendixTermNames {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $text = [System.IO.File]::ReadAllText($Path, (New-Object System.Text.UTF8Encoding($false)))
    $set = @{}
    foreach ($m in [regex]::Matches($text, '(?m)^\*\*术语：(.+?)\*\*\s*$')) {
        $set[$m.Groups[1].Value.Trim()] = $true
    }
    return $set
}

function Test-VocabularyConsistency {
    $terms = @('身份主体', '访客主体', '观看会话', '设备环境', '授权', '删除请求', '共同记录', '关系状态', '许可卡', '记忆对象')
    $mirrors = @(
        [pscustomobject]@{ Label = 'CONTEXT.md'; Path = (Join-Path $repoRoot 'CONTEXT.md'); Mode = 'table' },
        [pscustomobject]@{ Label = 'packages/contracts/domain/glossary.md'; Path = (Join-Path $repoRoot 'packages\contracts\domain\glossary.md'); Mode = 'table' }
    )

    if ([string]::IsNullOrWhiteSpace($ProductDocsRoot)) {
        return [pscustomobject]@{
            Status = 'NOT_CONFIGURED'
            Detail = '未设置 -ProductDocsRoot 或 FOOTBALL_PRODUCT_DOCS，无法核对附录A'
        }
    }

    $appendix = Join-Path $ProductDocsRoot '8.附录\附录A-领域术语与统一语言.md'
    if (-not (Test-Path -LiteralPath $appendix -PathType Leaf)) {
        return [pscustomobject]@{
            Status = 'NOT_CONFIGURED'
            Detail = '附录A 不存在于给定的产品文档根（期望 8.附录/附录A-领域术语与统一语言.md）'
        }
    }
    $mirrors += [pscustomobject]@{ Label = '附录A-领域术语与统一语言.md'; Path = $appendix; Mode = 'appendix' }

    $problems = @()
    foreach ($mirror in $mirrors) {
        $names = $null
        if ($mirror.Mode -eq 'appendix') {
            $names = Get-AppendixTermNames -Path $mirror.Path
        } else {
            $names = Get-TableTermNames -Path $mirror.Path
        }
        if ($null -eq $names) {
            $problems += ('{0}: 文件缺失' -f $mirror.Label)
            continue
        }
        foreach ($t in $terms) {
            if (-not $names.ContainsKey($t)) {
                $problems += ('{0}: 缺「{1}」' -f $mirror.Label, $t)
            }
        }
    }

    if ($problems.Count -eq 0) {
        return [pscustomobject]@{ Status = 'PASS'; Detail = ('三处齐全：{0} 条词 × 3 份' -f $terms.Count) }
    }
    return [pscustomobject]@{ Status = 'FAIL'; Detail = ($problems -join '；') }
}

function Test-NoNewMigrations {
    $migDir = Join-Path $repoRoot 'infrastructure\database\migrations'
    if (-not (Test-Path -LiteralPath $migDir -PathType Container)) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = '迁移目录不存在' }
    }
    $files = @(Get-ChildItem -LiteralPath $migDir -Filter '*.sql' -File)
    $over = @()
    foreach ($f in $files) {
        if ($f.Name -match '^(\d{4})') {
            if ([int]$Matches[1] -gt 5) { $over += $f.Name }
        }
    }
    if ($over.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('D1 不得新增迁移；超出 0005：' + ($over -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = ('迁移 {0} 个，最大 0005（D1 时点断言）' -f $files.Count) }
}

function Test-DecFiles {
    $required = @(
        'research\decisions\DEC-0003-identity-subjects.md',
        'research\decisions\DEC-0004-domain-boundaries.md'
    )
    # 51 号：关系许可与派生状态是 L3 变更，决策记录必须单独落盘。
    if ($Stage -eq 'CP4a') {
        $required += 'research\decisions\DEC-0007-relationship-permission-derived.md'
    }
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += (Split-Path -Leaf $rel)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺决策记录：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = ('决策记录齐全（{0} 份）' -f $required.Count) }
}

function Test-Handovers {
    $missing = @()
    foreach ($d in 1..6) {
        $rel = ('docs\handover\D{0}.md' -f $d)
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += ('D{0}.md' -f $d)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺交接记录：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = 'D1–D6 交接齐全' }
}

function Test-FactHandovers {
    $missing = @()
    foreach ($d in 1..5) {
        $rel = ('docs\handover\F{0}.md' -f $d)
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += ('F{0}.md' -f $d)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺交接记录：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = 'F1–F4 交接齐全' }
}

function Test-ScheduleSchema {
    $required = @(
        'infrastructure\database\migrations\0010_sources_and_schedule.sql',
        'infrastructure\fixtures\sources\fixture-schedule.json',
        'scripts\refresh-schedule.ps1'
    )
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += (Split-Path -Leaf $rel)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺 I1 工件：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = '0010 / fixture / refresh 脚本存在' }
}

function Test-LedgerArtifacts {
    $required = @(
        'infrastructure\database\migrations\0011_fact_ledger.sql',
        'services\facts\internal\ledger\ledger.go',
        'services\facts\internal\store\ledger.go',
        'services\facts\internal\store\conflict.go',
        'services\facts\internal\store\replay.go',
        'services\facts\cmd\ledger-apply\main.go',
        'services\facts\cmd\ledger-replay\main.go',
        'scripts\apply-candidate.ps1',
        'scripts\ledger-resolve.ps1',
        'infrastructure\fixtures\events\goal-home.json',
        'infrastructure\fixtures\events\goal-conflict.json',
        'infrastructure\fixtures\events\invalid-goal.json',
        'infrastructure\fixtures\events\goal-correct.json',
        'infrastructure\fixtures\events\goal-retract.json'
    )
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += (Split-Path -Leaf $rel)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺账本工件：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = '0011 / 账本包 / 工具 / 五种事件 fixture 存在' }
}

function Test-OperatorSkeleton {
    $required = @(
        'infrastructure\database\migrations\0023_operator_console.sql',
        'infrastructure\operator\operator-roster.example.json',
        'services\facts\internal\operator\roster.go'
    )
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += (Split-Path -Leaf $rel)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺运营骨架：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = '0023 / 示例名册 / 名册加载器存在' }
}

function Test-OperatorScripts {
    $required = @(
        'scripts\operator-match.ps1',
        'scripts\operator-draft.ps1',
        'scripts\operator-decide.ps1',
        'scripts\operator-correction.ps1',
        'scripts\operator-retraction.ps1',
        'scripts\operator-audit.ps1',
        'scripts\operator-retention.ps1'
    )
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += (Split-Path -Leaf $rel)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺运营脚本：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = '七个操作脚本存在' }
}

function Test-SafetySkeleton {
    param([string]$Stage = 'SP1')
    $required = @(
        'infrastructure\database\migrations\0024_safety_pause.sql'
    )
    if ($Stage -ne 'SP1') {
        $required += 'services\facts\internal\store\safety.go'
        $required += 'services\facts\internal\operator\safety.go'
    }
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += (Split-Path -Leaf $rel)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺安全暂停骨架：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = '0024 / 存储 / 路由存在' }
}

function Test-SafetyScripts {
    $required = @(
        'scripts\operator-pause.ps1',
        'scripts\operator-resume.ps1',
        'scripts\scenario-pause-scope.ps1',
        'scripts\scenario-pause-release.ps1',
        'scripts\scenario-pause-companion.ps1',
        'scripts\scenario-pause-stage.ps1',
        'scripts\scenario-pause-session.ps1',
        'scripts\scenario-pause-facts-still-work.ps1'
    )
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $repoRoot $rel) -PathType Leaf)) {
            $missing += (Split-Path -Leaf $rel)
        }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺安全暂停脚本：' + ($missing -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = '暂停/恢复与四个场景脚本存在' }
}

function Test-DrillRegistry {
    $dir = Join-Path $repoRoot 'operations\drills'
    $readme = Join-Path $dir 'README.md'
    if (-not (Test-Path -LiteralPath $readme -PathType Leaf)) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = '缺少 operations/drills/README.md' }
    }
    $text = [System.IO.File]::ReadAllText($readme, [System.Text.Encoding]::UTF8)
    $missing = @()
    for ($i = 1; $i -le 12; $i++) {
        $id = ('DR-{0:D2}' -f $i)
        if ($text -notmatch [regex]::Escape($id)) { $missing += $id }
    }
    if ($missing.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('登记缺：' + ($missing -join ', ')) }
    }
    $withRecords = @('DR-04', 'DR-08', 'DR-09', 'DR-10')
    $missingFiles = @()
    foreach ($id in $withRecords) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir ($id + '.md')) -PathType Leaf)) { $missingFiles += $id }
    }
    if ($missingFiles.Count -gt 0) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = ('缺人工/不适用记录：' + ($missingFiles -join ', ')) }
    }
    return [pscustomobject]@{ Status = 'PASS'; Detail = '十二项登记齐全；人工与不适用记录存在' }
}

function Test-ClientSnapshot {
    $app = Join-Path $repoRoot 'apps\companion_client'
    if (-not (Test-Path -LiteralPath $app -PathType Container)) {
        return [pscustomobject]@{ Status = 'FAIL'; Detail = '客户端目录不存在' }
    }
    Push-Location $app
    try {
        $out = & flutter test 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally { Pop-Location }
    if ($code -eq 0) {
        return [pscustomobject]@{ Status = 'PASS'; Detail = '组件测试全部通过（含四种完整性文案）' }
    }
    return [pscustomobject]@{ Status = 'FAIL'; Detail = ('flutter test 退出码 {0}' -f $code) }
}

# ---------------------------------------------------------------------------
# 阶段检查清单
# ---------------------------------------------------------------------------
$scenarioMap = @{
    'D2' = @('scripts/scenario-guest-session.ps1')
    'E1' = @('scripts/eligibility-scenario.ps1')
    'D3' = @('scripts/scenario-preference-save.ps1', 'scripts/scenario-deletion.ps1')
    'D4' = @('scripts/scenario-observation-isolation.ps1', 'scripts/scenario-fact-correction.ps1')
    'D5' = @('scripts/scenario-idempotency.ps1')
    'D6' = @('scripts/scenario-shared-display.ps1', 'scripts/scenario-recovery.ps1', 'scripts/scenario-cross-device-delete.ps1')
    'D7' = @(
        'scripts/scenario-guest-session.ps1',
        'scripts/scenario-preference-save.ps1',
        'scripts/scenario-deletion.ps1',
        'scripts/scenario-observation-isolation.ps1',
        'scripts/scenario-fact-correction.ps1',
        'scripts/scenario-idempotency.ps1',
        'scripts/scenario-shared-display.ps1',
        'scripts/scenario-recovery.ps1',
        'scripts/scenario-cross-device-delete.ps1',
        'scripts/run-evals.ps1'
    )
    'I2' = @(
        'scripts/scenario-timezone-change.ps1',
        'scripts/scenario-fixture-postponed.ps1',
        'scripts/scenario-stale-version.ps1'
    )
    'I3' = @(
        'scripts/scenario-source-lag.ps1',
        'scripts/scenario-source-permission-stop.ps1',
        'scripts/scenario-cache-expiry.ps1'
    )
    'I4' = @('scripts/scenario-user-visibility.ps1')
    'I5' = @(
        'scripts/scenario-timezone-change.ps1',
        'scripts/scenario-fixture-postponed.ps1',
        'scripts/scenario-stale-version.ps1',
        'scripts/scenario-source-lag.ps1',
        'scripts/scenario-source-permission-stop.ps1',
        'scripts/scenario-cache-expiry.ps1',
        'scripts/scenario-user-visibility.ps1'
    )
    'F2' = @(
        'scripts/scenario-goal-confirmation.ps1',
        'scripts/scenario-duplicate-candidate.ps1'
    )
    'F3' = @(
        'scripts/scenario-score-conflict.ps1',
        'scripts/scenario-concurrent-resolution.ps1'
    )
    'F4' = @(
        'scripts/scenario-goal-retraction.ps1',
        'scripts/scenario-reconnect-after-correction.ps1'
    )
    'F5' = @(
        'scripts/scenario-goal-confirmation.ps1',
        'scripts/scenario-duplicate-candidate.ps1',
        'scripts/scenario-score-conflict.ps1',
        'scripts/scenario-concurrent-resolution.ps1',
        'scripts/scenario-goal-retraction.ps1',
        'scripts/scenario-reconnect-after-correction.ps1',
        'scripts/drill-fact-reverse.ps1'
    )
    'OC2' = @(
        'scripts/scenario-ops-unauthorized.ps1',
        'scripts/scenario-ops-after-collect.ps1'
    )
    'OC3' = @(
        'scripts/scenario-draft-waiting.ps1',
        'scripts/scenario-publish-confirmed.ps1',
        'scripts/scenario-draft-no-event.ps1',
        'scripts/scenario-publish-gates.ps1'
    )
    'OC4' = @(
        'scripts/scenario-duplicate-publish.ps1',
        'scripts/scenario-stale-draft.ps1'
    )
    'SP2' = @(
        'scripts/scenario-pause-scope.ps1',
        'scripts/scenario-pause-release.ps1'
    )
    'SP3' = @(
        'scripts/scenario-pause-scope.ps1',
        'scripts/scenario-pause-release.ps1',
        'scripts/scenario-pause-companion.ps1',
        'scripts/scenario-pause-stage.ps1',
        'scripts/scenario-pause-session.ps1',
        'scripts/scenario-pause-facts-still-work.ps1'
    )
    'RT1' = @(
        'scripts/scenario-rt1.ps1'
    )
    'RT2' = @(
        'scripts/scenario-rt2.ps1'
    )
    'RT3' = @(
        'scripts/scenario-rt3.ps1'
    )
    'RT4' = @(
        'scripts/scenario-rt4.ps1'
    )
    'OC5' = @(
        'scripts/scenario-ops-unauthorized.ps1',
        'scripts/scenario-ops-after-collect.ps1',
        'scripts/scenario-draft-waiting.ps1',
        'scripts/scenario-publish-confirmed.ps1',
        'scripts/scenario-draft-no-event.ps1',
        'scripts/scenario-publish-gates.ps1',
        'scripts/scenario-duplicate-publish.ps1',
        'scripts/scenario-stale-draft.ps1',
        'scripts/scenario-correction-invalidates.ps1',
        'scripts/scenario-retraction-replay.ps1',
        'scripts/scenario-audit-reconstruct.ps1'
    )
}

$checks = New-Object System.Collections.ArrayList
[void]$checks.Add([pscustomobject]@{ Kind = 'script'; Name = '契约术语、事件与 OpenAPI'; Path = 'scripts/check-contracts.ps1' })
[void]$checks.Add([pscustomobject]@{ Kind = 'script'; Name = '红线默认与占位值'; Path = 'scripts/check-defaults.ps1' })
[void]$checks.Add([pscustomobject]@{ Kind = 'vocab'; Name = '三处词汇一致（D1 七条）'; Path = '' })

if ($Stage -eq 'D1') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'migrations'; Name = 'D1 无新增迁移'; Path = '' })
    [void]$checks.Add([pscustomobject]@{ Kind = 'dec'; Name = '决策记录落盘'; Path = '' })
}

if ($Stage -like 'OC*') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'operator-skeleton'; Name = '运营骨架（0023 / 名册）'; Path = '' })
}

if ($Stage -eq 'OC1') {
    [void]$checks.Add([pscustomobject]@{
            Kind = 'gotest'; Name = '名册加载器单元测试'
            Path = 'example.com/football-companion/services/facts/internal/operator'
        })
}

if ($Stage -eq 'OC5') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'operator-scripts'; Name = '运营操作脚本齐全'; Path = '' })
}

if ($Stage -like 'SP*') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'safety-skeleton'; Name = '安全暂停骨架（0024 / 存储 / 路由）'; Path = '' })
}
if ($Stage -eq 'SP1') {
    [void]$checks.Add([pscustomobject]@{
            Kind = 'gotest'; Name = '名册与全局范围单元测试'
            Path = 'example.com/football-companion/services/facts/internal/operator'
        })
}
if ($Stage -eq 'SP3') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'safety-scripts'; Name = '安全暂停脚本齐全'; Path = '' })
}

if ($Stage -eq 'I1' -or $Stage -eq 'I5') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'schedule-i1'; Name = 'I1 迁移与 fixture 工件'; Path = '' })
}

if ($Stage -eq 'D7') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'handovers'; Name = 'D1–D6 交接记录齐全'; Path = '' })
    [void]$checks.Add([pscustomobject]@{ Kind = 'dec'; Name = '决策记录落盘'; Path = '' })
}

if ($Stage -eq 'F5') {
    [void]$checks.Add([pscustomobject]@{ Kind = 'ledger-artifacts'; Name = '账本工件齐全（F1–F4）'; Path = '' })
    [void]$checks.Add([pscustomobject]@{ Kind = 'client'; Name = '客户端快照文案与组件测试'; Path = '' })
    [void]$checks.Add([pscustomobject]@{ Kind = 'fact-handovers'; Name = 'F1–F4 交接记录齐全'; Path = '' })
}

if ($Stage -eq 'VP1') {
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：voice-scenario.ps1 -Case vp1'
            Path = 'scripts/voice-scenario.ps1'; Args = @('-Case', 'vp1')
        })
}

if ($Stage -eq 'VP2') {
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：voice-scenario.ps1 -Case vp2'
            Path = 'scripts/voice-scenario.ps1'; Args = @('-Case', 'vp2')
        })
}

if ($Stage -eq 'VP3') {
    # 测试带不进仓库（是真人录音）；路径从环境变量拿，没配就只跑降级与采用链路。
    $vp3Args = @()
    if (-not [string]::IsNullOrWhiteSpace($env:VOICE_TEST_BAND)) {
        $vp3Args += @('-Audio', $env:VOICE_TEST_BAND)
        if (-not [string]::IsNullOrWhiteSpace($env:VOICE_TEST_BAND_TRUTH)) {
            $vp3Args += @('-GroundTruth', $env:VOICE_TEST_BAND_TRUTH)
        }
    }
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：voice-asr-scenario.ps1'
            Path = 'scripts/voice-asr-scenario.ps1'; Args = $vp3Args
        })
}

if ($Stage -eq 'CP1') {
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：companion-scenario.ps1 -Case cp1'
            Path = 'scripts/companion-scenario.ps1'; Args = @('-Case', 'cp1')
        })
}

if ($Stage -eq 'CP2') {
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：companion-scenario.ps1 -Case cp2'
            Path = 'scripts/companion-scenario.ps1'; Args = @('-Case', 'cp2')
        })
}

if ($Stage -eq 'CP3') {
    # CP3a：合成合同、仅文字边界与共享显示。真声音与播放验收属 CP3b。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：companion-tts-scenario.ps1 -Case all'
            Path = 'scripts/companion-tts-scenario.ps1'; Args = @('-Case', 'all')
        })
}

if ($Stage -eq 'CP4a') {
    # CP4a：许可卡、派生状态、隔离与幂等。记忆召回与删除屏障属 CP4b。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：relationship-scenario.ps1 -Case all'
            Path = 'scripts/relationship-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{ Kind = 'dec'; Name = '决策记录落盘'; Path = '' })
}

if ($Stage -eq 'CP4b') {
    # CP4b：召回资格、暂停与删除对召回的即时生效。表达许可卡与风险动作属 CP4c/CP4d。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：memory-lifecycle-scenario.ps1 -Case all'
            Path = 'scripts/memory-lifecycle-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '评测：R5/R6/R7 确定性用例'
            Path = 'scripts/run-evals.ps1'
        })
}

if ($Stage -eq 'CP4c') {
    # CP4c：表达许可卡、关系边界与多媒介一致。风险动作表与人工升级属 CP4d。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：guardrail-scenario.ps1 -Case all'
            Path = 'scripts/guardrail-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '评测：关系边界确定性用例'
            Path = 'scripts/run-evals.ps1'
        })
}

if ($Stage -eq 'CP4d') {
    # CP4d：风险动作表、投诉与修复、降级与恢复。红队 R1–R18 全量在此轮闭环。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：redteam-scenario.ps1 -Case all'
            Path = 'scripts/redteam-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{ Kind = 'dec'; Name = '决策记录落盘'; Path = '' })
}

if ($Stage -eq 'CP4-closeout') {
    # 51 号收尾：指标可读 + 许可到期可设。两项都靠既有场景与静态检查证明。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '指标：relationship-metrics.ps1'
            Path = 'scripts/relationship-metrics.ps1'
        })
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：relationship-scenario.ps1 -Case all'
            Path = 'scripts/relationship-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：memory-lifecycle-scenario.ps1 -Case all'
            Path = 'scripts/memory-lifecycle-scenario.ps1'; Args = @('-Case', 'all')
        })
}

if ($Stage -eq 'CP5a') {
    # CP5a：舞台可见性三档与会话边界收敛。状态机与动作目录属 CP5b。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：stage-scenario.ps1 -Case all'
            Path = 'scripts/stage-scenario.ps1'; Args = @('-Case', 'all')
        })
}

if ($Stage -eq 'CP5b') {
    # CP5b：表演状态机、动作目录、去重冷却与资产台账。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：stage-scenario.ps1 -Case all'
            Path = 'scripts/stage-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '资产台账：check-assets.ps1'
            Path = 'scripts/check-assets.ps1'
        })
}

if ($Stage -eq 'CP5c') {
    # CP5c：表演计划、时效、取消与端侧八项核对。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：stage-scenario.ps1 -Case all'
            Path = 'scripts/stage-scenario.ps1'; Args = @('-Case', 'all')
        })
}

if ($Stage -eq 'CP5d') {
    # CP5d：资产回退、D0–D3 舞台降级与 V1–V10 收口。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：stage-scenario.ps1 -Case all'
            Path = 'scripts/stage-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '资产台账：check-assets.ps1'
            Path = 'scripts/check-assets.ps1'
        })
}

if ($Stage -eq 'CP6a') {
    # CP6a：呈现模式派生、防剧透入口与窄屏大字号可用性（w1–w5）。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：web-scenario.ps1 -Case w1,w2,w3,w4,w5'
            Path = 'scripts/web-scenario.ps1'; Args = @('-Case', 'w1,w2,w3,w4,w5')
        })
}

if ($Stage -eq 'CP6b') {
    # CP6b：快照轮询、版本收敛、五类同步状态与更正说明（w6–w10）。
    # 连 w1–w5 一起跑：这一轮改的是房间页数据层，CP6a 的行为必须是回归不是回归测试之外的事。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：web-scenario.ps1 -Case all（w1–w10）'
            Path = 'scripts/web-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{ Kind = 'client'; Name = '客户端测试全绿（含同步状态与版本收敛）'; Path = '' })
}

if ($Stage -eq 'CP6c') {
    # CP6c：分步入口、能力探测四态与客户端降级（w11–w15）。
    # 连 w1–w10 一起跑：本轮改了房间页的呈现与声音路径，CP6a/CP6b 必须是回归。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：web-scenario.ps1 -Case all（w1–w15）'
            Path = 'scripts/web-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{ Kind = 'client'; Name = '客户端测试全绿（含能力探测与降级）'; Path = '' })
}

if ($Stage -eq 'CP6d') {
    # CP6d：语义、焦点、字号与四格矩阵。
    # 注意两套编号：CP6d 证据 w16–w20 指 dart 测试与矩阵（w16 accessibility / w17 keyboard 焦点 /
    # w18 keyboard 字号 / w19 announcement / w20 四格），不是 web-scenario.ps1 的用例；
    # web-scenario.ps1 实际只有 w1–w15，本阶段连它们一起跑，因为本轮动的是页面结构，前三轮必须是回归。
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '场景：web-scenario.ps1 -Case all（w1–w15）'
            Path = 'scripts/web-scenario.ps1'; Args = @('-Case', 'all')
        })
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = '矩阵：web-matrix.ps1 -Platform all（四格标未验证）'
            Path = 'scripts/web-matrix.ps1'; Args = @('-Platform', 'all', '-NoServe')
        })
}

if ($Stage -eq 'DA1' -or $Stage -eq 'DA2' -or $Stage -eq 'DA3') {
    $case = $Stage.ToLower()
    [void]$checks.Add([pscustomobject]@{
            Kind = 'script'; Name = ('场景：delivery-scenario.ps1 -Case ' + $case)
            Path = 'scripts/delivery-scenario.ps1'; Args = @('-Case', $case)
        })
}

if ($Stage -eq 'DB1' -or $Stage -eq 'DB2' -or $Stage -eq 'DB3' -or $Stage -eq 'DB4') {
    # 持久化门禁（56 号施工设计 §7、DEC-0008）：
    #   DB1 只读文件；DB2 需要 Docker 与已启动的 postgres；DB3 需要 POSTGRES_DSN。
    # 环境缺失时由脚本返回退出码 3，本入口记为"未验证"，不计入通过。
    if ($Stage -eq 'DB1') {
        [void]$checks.Add([pscustomobject]@{
                Kind = 'script'; Name = '持久化：迁移元数据完整（DB1）'
                Path = 'scripts/check-migrations.ps1'
            })
    } elseif ($Stage -eq 'DB2') {
        [void]$checks.Add([pscustomobject]@{
                Kind = 'script'; Name = '持久化：全量重放幂等（DB2）'
                Path = 'scripts/check-migration-replay.ps1'
            })
    } elseif ($Stage -eq 'DB3') {
        [void]$checks.Add([pscustomobject]@{
                Kind = 'gotest'; Name = '持久化：屏障后迟到写入被拒（DB3）'
                Path = './services/gateway/internal/store/'; Args = @('-run', 'Tombstone'); Verbose = $true
            })
    } else {
        [void]$checks.Add([pscustomobject]@{
                Kind = 'script'; Name = '持久化：运行器版本门禁（DB4）'
                Path = 'scripts/check-migration-runner.ps1'
            })
    }
}

if ($Stage -eq 'SEC1' -or $Stage -eq 'SEC2' -or $Stage -eq 'DR1') {
    # 58 号 §6 的三道安全门；与既有阶段同构，未验证不冒充通过。
    if ($Stage -eq 'SEC1') {
        foreach ($pkg in @(
                'example.com/football-companion/services/gateway/internal/store',
                'example.com/football-companion/services/facts/internal/operator',
                'example.com/football-companion/services/gateway/cmd/gateway')) {
            [void]$checks.Add([pscustomobject]@{ Kind = 'gotest'; Name = ('SEC1 单测：' + (Split-Path -Leaf ($pkg -replace '/', '\'))); Path = $pkg })
        }
        foreach ($s in @('scripts/scenario-ops-unauthorized.ps1', 'scripts/scenario-observation-isolation.ps1', 'scripts/scenario-session-binding.ps1')) {
            [void]$checks.Add([pscustomobject]@{ Kind = 'script'; Name = ('SEC1 场景：' + (Split-Path -Leaf $s)); Path = $s })
        }
    } elseif ($Stage -eq 'SEC2') {
        foreach ($pkg in @(
                'example.com/football-companion/packages/gokit/logging',
                'example.com/football-companion/packages/gokit/httpx')) {
            [void]$checks.Add([pscustomobject]@{ Kind = 'gotest'; Name = ('SEC2 单测：' + (Split-Path -Leaf ($pkg -replace '/', '\'))); Path = $pkg })
        }
        [void]$checks.Add([pscustomobject]@{ Kind = 'script'; Name = 'SEC2 日志字段检查'; Path = 'scripts/check-log-fields.ps1' })
    } else {
        [void]$checks.Add([pscustomobject]@{ Kind = 'script'; Name = 'DR1 演练：safety-reverse'; Path = 'scripts/drill-safety-reverse.ps1' })
        [void]$checks.Add([pscustomobject]@{ Kind = 'drill-registry'; Name = 'DR1 演练登记完整性'; Path = '' })
    }
}

if ($Stage -eq 'RG1') {
    # 59 号 §6：发布证据包结构自检。缺候选判"未配置"，缺目录由子脚本以 3 退出，均不放行。
    if ([string]::IsNullOrWhiteSpace($Candidate)) {
        [void]$checks.Add([pscustomobject]@{
                Kind = 'rg1-missing-candidate'; Name = 'RG1 前置：发布候选'
            })
    } else {
        [void]$checks.Add([pscustomobject]@{
                Kind = 'rg1'; Name = ('RG1 证据包自检（{0}）' -f $Candidate)
            })
    }
}

if ($scenarioMap.ContainsKey($Stage)) {    foreach ($s in $scenarioMap[$Stage]) {
        [void]$checks.Add([pscustomobject]@{ Kind = 'script'; Name = ('场景：' + (Split-Path -Leaf $s)); Path = $s })
    }
}

# ---------------------------------------------------------------------------
# 执行
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host ('阶段门禁：{0}' -f $Stage) -ForegroundColor Cyan
Write-Host ('工作区：{0}' -f (Split-Path -Leaf $repoRoot)) -ForegroundColor DarkGray
Write-Host ''

foreach ($c in $checks) {
    switch ($c.Kind) {
        'script' {
            $argList = @()
            if ($null -ne $c.PSObject.Properties['Args'] -and $null -ne $c.Args) { $argList = @($c.Args) }
            $command = (@('pwsh', $c.Path) + $argList) -join ' '
            $r = Invoke-ChildScript -RelativePath $c.Path -ScriptArgs $argList
            if ($r.Missing) {
                Add-Result -Name $c.Name -Status 'NOT_IMPLEMENTED' -Detail ('脚本不存在：{0}' -f $c.Path) -Command $command
            } elseif ($r.Code -eq 3) {
                # 退出码 3 是"未验证"约定（DB2/DB3 等依赖本机环境的检查）。
                Add-Result -Name $c.Name -Status 'UNVERIFIED' -Detail '环境缺失，检查未执行' -Command $command
            } elseif ($r.Ok) {
                Add-Result -Name $c.Name -Status 'PASS' -Detail ('退出码 0') -Command $command
            } else {
                Add-Result -Name $c.Name -Status 'FAIL' -Detail ('退出码 {0}' -f $r.Code) -Command $command
            }
            if (-not [string]::IsNullOrWhiteSpace($r.Output)) {
                [void]$outputs.Add([pscustomobject]@{ Name = $c.Name; Text = $r.Output })
            }
        }
        'vocab' {
            $r = Test-VocabularyConsistency
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'migrations' {
            $r = Test-NoNewMigrations
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'dec' {
            $r = Test-DecFiles
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'handovers' {
            $r = Test-Handovers
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'schedule-i1' {
            $r = Test-ScheduleSchema
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'ledger-artifacts' {
            $r = Test-LedgerArtifacts
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'client' {
            $r = Test-ClientSnapshot
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'flutter test'
        }
        'fact-handovers' {
            $r = Test-FactHandovers
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'operator-skeleton' {
            $r = Test-OperatorSkeleton
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'operator-scripts' {
            $r = Test-OperatorScripts
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'safety-skeleton' {
            $r = Test-SafetySkeleton -Stage $Stage
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'safety-scripts' {
            $r = Test-SafetyScripts
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'drill-registry' {
            $r = Test-DrillRegistry
            Add-Result -Name $c.Name -Status $r.Status -Detail $r.Detail -Command 'acceptance.ps1 内置检查'
        }
        'rg1-missing-candidate' {
            Add-Result -Name $c.Name -Status 'NOT_CONFIGURED' -Detail '缺少 -Candidate；用法：-Stage RG1 -Candidate <YYYY.MM.N>' -Command 'pwsh scripts/acceptance.ps1 -Stage RG1 -Candidate <候选>'
        }
        'rg1' {
            # 3 表示候选目录或 manifest.json 缺失（前置缺失），与"未验证"分开写清。
            $argList = @('-Candidate', $Candidate)
            $command = ('pwsh scripts/check-release-evidence.ps1 -Candidate {0}' -f $Candidate)
            $r = Invoke-ChildScript -RelativePath 'scripts/check-release-evidence.ps1' -ScriptArgs $argList
            if ($r.Missing) {
                Add-Result -Name $c.Name -Status 'NOT_IMPLEMENTED' -Detail '脚本不存在：scripts/check-release-evidence.ps1' -Command $command
            } elseif ($r.Code -eq 3) {
                Add-Result -Name $c.Name -Status 'NOT_CONFIGURED' -Detail '候选目录或 manifest.json 不存在，RG1 未执行' -Command $command
            } elseif ($r.Ok) {
                Add-Result -Name $c.Name -Status 'PASS' -Detail '六条断言全过（不是发布许可）' -Command $command
            } else {
                Add-Result -Name $c.Name -Status 'FAIL' -Detail ('退出码 {0}' -f $r.Code) -Command $command
            }
            if (-not [string]::IsNullOrWhiteSpace($r.Output)) {
                [void]$outputs.Add([pscustomobject]@{ Name = $c.Name; Text = $r.Output })
            }
        }
        'gotest' {
            $goArgs = @('test')
            if ($null -ne $c.PSObject.Properties['Verbose'] -and $c.Verbose) { $goArgs += '-v' }
            if ($null -ne $c.PSObject.Properties['Args'] -and $null -ne $c.Args) { $goArgs += @($c.Args) }
            $goArgs += $c.Path
            $command = ('go ' + ($goArgs -join ' '))
            Push-Location $repoRoot
            try {
                $out = & go @goArgs 2>&1
                $code = $LASTEXITCODE
            } finally { Pop-Location }
            $text = ($out | Out-String)
            if ($code -eq 0 -and $text -match '(?m)^\s*--- SKIP:') {
                # 数据库用例在无 DSN 时 Skip；Skip 不是通过。
                Add-Result -Name $c.Name -Status 'UNVERIFIED' -Detail '数据库用例被跳过（未设置 DSN）' -Command $command
            } elseif ($code -eq 0) {
                Add-Result -Name $c.Name -Status 'PASS' -Detail '退出码 0' -Command $command
            } else {
                Add-Result -Name $c.Name -Status 'FAIL' -Detail ('退出码 {0}' -f $code) -Command $command
            }
            [void]$outputs.Add([pscustomobject]@{ Name = $c.Name; Text = $text.Trim() })
        }
    }
}

$failed = @($results | Where-Object { $_.Status -eq 'FAIL' })
$notImplemented = @($results | Where-Object { $_.Status -eq 'NOT_IMPLEMENTED' })
$notConfigured = @($results | Where-Object { $_.Status -eq 'NOT_CONFIGURED' })
$unverifiedResults = @($results | Where-Object { $_.Status -eq 'UNVERIFIED' })
$passed = @($results | Where-Object { $_.Status -eq 'PASS' })

$statusLabel = @{
    'PASS'            = '通过'
    'FAIL'            = '失败'
    'NOT_IMPLEMENTED' = '未实现'
    'NOT_CONFIGURED'  = '未配置'
    'UNVERIFIED'      = '未验证'
}

foreach ($r in $results) {
    $color = 'Green'
    if ($r.Status -eq 'UNVERIFIED') { $color = 'Yellow' }
    elseif ($r.Status -ne 'PASS') { $color = 'Red' }
    Write-Host ('[{0}] {1}  {2}' -f $statusLabel[$r.Status], $r.Name, $r.Detail) -ForegroundColor $color
}

# 未验证 MUST 与通过分开计数，且不能放行（56 号 §9：硬门失败即阻断）。
$blocked = ($failed.Count + $notImplemented.Count + $notConfigured.Count + $unverifiedResults.Count) -gt 0
$conclusion = if ($blocked) { '阻断' } elseif ($passed.Count -eq $results.Count) { '通过' } else { '部分通过' }

Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1} / 未实现 {2} / 未配置 {3} / 未验证 {4} → {5}' -f `
    $passed.Count, $failed.Count, $notImplemented.Count, $notConfigured.Count, $unverifiedResults.Count, $conclusion) -ForegroundColor Cyan

# ---------------------------------------------------------------------------
# 报告
# ---------------------------------------------------------------------------
if ([string]::IsNullOrWhiteSpace($ReportPath)) {
    if ($Stage -eq 'RG1' -and -not [string]::IsNullOrWhiteSpace($Candidate)) {
        $ReportPath = 'docs/acceptance/RG1-{0}-{1}.md' -f $Candidate, (Get-Date -Format 'yyyyMMdd')
    } else {
        $ReportPath = 'docs/acceptance/{0}-{1}.md' -f $Stage, (Get-Date -Format 'yyyyMMdd')
    }
}
$reportFull = $ReportPath
if (-not [System.IO.Path]::IsPathRooted($reportFull)) {
    $reportFull = Join-Path $repoRoot ($reportFull -replace '/', '\')
}
$reportDir = Split-Path -Parent $reportFull
if (-not (Test-Path -LiteralPath $reportDir -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $reportDir | Out-Null
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine(('# 阶段验收报告：{0}' -f $Stage))
[void]$sb.AppendLine('')
[void]$sb.AppendLine(('- 生成时间：{0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
[void]$sb.AppendLine(('- 阶段：{0}' -f $Stage))
[void]$sb.AppendLine(('- 工作区：{0}' -f (Split-Path -Leaf $repoRoot)))
[void]$sb.AppendLine(('- 结果：通过 {0} / 失败 {1} / 未实现 {2} / 未配置 {3} / 未验证 {4}' -f $passed.Count, $failed.Count, $notImplemented.Count, $notConfigured.Count, $unverifiedResults.Count))
[void]$sb.AppendLine(('- 结论：**{0}**' -f $conclusion))
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 检查结果')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 检查 | 结果 | 说明 |')
[void]$sb.AppendLine('| --- | --- | --- |')
foreach ($r in $results) {
    [void]$sb.AppendLine(('| {0} | {1} | {2} |' -f $r.Name, $statusLabel[$r.Status], $r.Detail.Replace('|', '\|')))
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 执行命令')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 检查 | 命令 |')
[void]$sb.AppendLine('| --- | --- |')
foreach ($r in $results) {
    [void]$sb.AppendLine(('| {0} | `{1}` |' -f $r.Name, $r.Command))
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 原始输出摘要')
[void]$sb.AppendLine('')
if ($outputs.Count -eq 0) {
    [void]$sb.AppendLine('（本阶段无子脚本输出）')
} else {
    foreach ($o in $outputs) {
        [void]$sb.AppendLine(('### {0}' -f $o.Name))
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('```text')
        [void]$sb.AppendLine($o.Text)
        [void]$sb.AppendLine('```')
        [void]$sb.AppendLine('')
    }
}
[void]$sb.AppendLine('## 未验证项')
[void]$sb.AppendLine('')
$unverified = @($results | Where-Object { $_.Status -ne 'PASS' })
if ($unverified.Count -eq 0) {
    [void]$sb.AppendLine('无。')
} else {
    foreach ($r in $unverified) {
        [void]$sb.AppendLine(('- [{0}] {1}：{2}' -f $statusLabel[$r.Status], $r.Name, $r.Detail))
    }
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('> 报告只证明所列检查在执行时点成立；不证明用户价值、生产可靠性或未列出的语境。')

[System.IO.File]::WriteAllText($reportFull, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
Write-Host ('报告已写入：{0}' -f ($reportFull.Substring($repoRoot.Length + 1))) -ForegroundColor DarkGray

if ($blocked) { exit 1 }
exit 0
