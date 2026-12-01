#Requires -Version 5.1
<#
.SYNOPSIS
    契约起点校验：三份契约文件存在，且关键内容齐全。

.DESCRIPTION
    按 44 号 §8 与施工设计 §7.5 做**文本级**断言，不引入 OpenAPI 语法校验链路（决策 D5）：

      1. packages/contracts/openapi/openapi.yaml
         · 声明 openapi: 3.x
         · info.version = 1.16.0（CP5d 舞台降级增量）
         · 三个健康端点路径齐全：/healthz、/readyz、/version
         · 业务路径齐全：会话、观察、偏好、主体、删除
         · 私人资料头 X-Watch-Session 与幂等键 Idempotency-Key 已登记
         · 关键错误码与身份开关已登记
         · components 下存在 Error schema

      2. packages/contracts/events/events.md
         · 九个高风险事件名齐全
         · 每个事件所在表格行至少四列（含义 / 用户后果 / 附带状态 / 失败行为）

      3. packages/contracts/domain/glossary.md
         · 22 条契约术语齐全（S2 首批 16 条 + D1 增补 6 条）
         · 每条必须出现在表格行中，且带"不是什么"一列

    只回答"关键状态与事件有没有位置、能不能被解释"，不回答 OpenAPI 是否合法。

.PARAMETER ReportPath
    可选。把结果写成 Markdown 报告。

.EXAMPLE
    pwsh scripts/check-contracts.ps1

.NOTES
    退出码：0 = 全部通过；1 = 存在缺口；2 = 契约目录缺失（工作区不完整）。
#>
[CmdletBinding()]
param(
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$contractsDir = Join-Path $repoRoot 'packages\contracts'

if (-not (Test-Path -LiteralPath $contractsDir -PathType Container)) {
    Write-Host '[FAIL] 契约目录不存在：packages/contracts' -ForegroundColor Red
    exit 2
}

$findings = New-Object System.Collections.ArrayList

function Add-Check {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    [void]$findings.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
}

function Read-ContractFile {
    param([string]$RelativePath)
    $full = Join-Path $repoRoot ($RelativePath -replace '/', '\')
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return $null }
    return [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
}

# ---------------------------------------------------------------------------
# 1. OpenAPI
# ---------------------------------------------------------------------------
$openapiRel = 'packages/contracts/openapi/openapi.yaml'
$openapi = Read-ContractFile $openapiRel
if ($null -eq $openapi) {
    Add-Check -Name 'OpenAPI 文件存在' -Ok $false -Detail $openapiRel
} else {
    Add-Check -Name 'OpenAPI 文件存在' -Ok $true -Detail $openapiRel

    $hasVersionSyntax = $openapi -match '(?m)^openapi:\s*3\.'
    Add-Check -Name 'OpenAPI 声明 3.x' -Ok $hasVersionSyntax -Detail 'openapi: 3.x'

    $hasInfoVersion = $openapi -match '(?s)info:.*?version:\s*\S+'
    Add-Check -Name 'info.version 存在' -Ok $hasInfoVersion -Detail '契约版本号'

    $hasFrozenVersion = $openapi -match '(?m)^\s+version:\s*1\.20\.0\s*$'
    Add-Check -Name '契约版本 1.20.0' -Ok $hasFrozenVersion -Detail 'info.version = 1.20.0'

    $hasRealtimePath = $openapi -match '(?m)^\s{2}/v1/realtime/tickets:\s*$'
    Add-Check -Name '实时票据路径已登记' -Ok $hasRealtimePath -Detail '/v1/realtime/tickets'

    $envelope = Read-ContractFile 'packages/contracts/realtime/envelope.schema.json'
    $envelopeOk = ($null -ne $envelope) -and $envelope -match '"message_id"' -and
        $envelope -match '"sequence"' -and $envelope -match 'watch_session\.snapshot_changed'
    Add-Check -Name '实时信封 schema 齐全' -Ok $envelopeOk -Detail 'message_id / sequence / 主题枚举'

    $control = Read-ContractFile 'packages/contracts/realtime/control.schema.json'
    $controlOk = ($null -ne $control) -and $control -match 'connection_ready' -and
        $control -match 'snapshot_ack' -and $control -match 'snapshot_required'
    Add-Check -Name '实时控制消息 schema 齐全' -Ok $controlOk -Detail 'connection_ready / snapshot_ack / 续接三态'

    $hasSpoilerMode = $openapi -match 'spoiler_mode' -and $openapi -match 'enum:\s*\[strict,\s*balanced,\s*fast\]'
    Add-Check -Name '防剧透档位字段已登记' -Ok $hasSpoilerMode -Detail 'spoiler_mode: strict | balanced | fast'

    $paths = @('/healthz', '/readyz', '/version')
    $missingPaths = @()
    foreach ($p in $paths) {
        if ($openapi -notmatch [regex]::Escape($p + ':')) { $missingPaths += $p }
    }
    Add-Check -Name '三个健康端点路径' -Ok ($missingPaths.Count -eq 0) `
        -Detail $(if ($missingPaths.Count -eq 0) { ($paths -join ' / ') } else { '缺: ' + ($missingPaths -join ', ') })

    $hasError = $openapi -match '(?m)^\s+Error:\s*$'
    Add-Check -Name '统一错误结构 Error' -Ok $hasError -Detail 'components.schemas.Error'

    $businessPaths = @(
        '/v1/watch-sessions:',
        '/v1/watch-sessions/{id}/observations:',
        '/v1/watch-sessions/{id}/recovery/start:',
        '/v1/preferences:',
        '/v1/subjects/me:',
        '/v1/subjects/me/recovery/codes:',
        '/v1/privacy/deletions:',
        '/v1/admin/fact-conflicts/{id}/decisions:',
        '/v1/voice-turns:',
        '/v1/voice-turns/{id}/start:',
        '/v1/voice-turns/{id}/frames:',
        '/v1/voice-turns/{id}/seal:',
        '/v1/voice-turns/{id}/cancel:',
        '/v1/voice-turns/{id}/adopt:',
        '/v1/voice-turns/{id}/events:',
        '/v1/companion-turns:',
        '/v1/companion-turns/{id}:',
        '/v1/companion-turns/{id}/cancel:',
        '/v1/companion-turns/{id}/events:',
        '/v1/matches/{id}/companion-snapshot:',
        '/v1/watch-sessions/{id}/snapshot:',
        '/v1/watch-sessions/{id}/deliveries:',
        '/v1/watch-sessions/{id}/deliveries/{action_id}/cancel:',
        '/v1/watch-sessions/{id}/deliveries/{action_id}/deliver:',
        '/v1/speech:',
        '/v1/speech/{id}/audio:',
        '/v1/playback/{session_id}:',
        '/v1/consents:',
        '/v1/consents/reset:',
        '/v1/relationship-state:',
        '/v1/recall-context:',
        '/v1/feedback/boundary:',
        '/v1/watch-sessions/{id}/stage:',
        '/v1/watch-sessions/{id}/stage/actions:',
        '/v1/watch-sessions/{id}/stage/presentations:',
        '/v1/watch-sessions/{id}/stage/presentations/{pid}/cancel:',
        '/v1/watch-sessions/{id}/stage/presentations/{pid}/receipt:',
        '/v1/admin/operator/match-state:',
        '/v1/admin/operator/drafts:',
        '/v1/admin/operator/drafts/{id}/submit:',
        '/v1/admin/operator/drafts/{id}/decisions:',
        '/v1/admin/operator/facts/{entry_id}/corrections:',
        '/v1/admin/operator/facts/{entry_id}/retractions:',
        '/v1/admin/operator/audit:',
        '/v1/admin/operator/safety-pauses:',
        '/v1/admin/operator/safety-pauses/{id}/reasons:',
        '/v1/admin/operator/safety-pauses/{id}/release-requests:',
        '/v1/admin/operator/safety-pauses/{id}/release-confirmations:',
        '/v1/matches/{id}/safety:'
    )
    $missingBusiness = @()
    foreach ($p in $businessPaths) {
        if ($openapi -notmatch [regex]::Escape($p)) { $missingBusiness += $p.TrimEnd(':') }
    }
    Add-Check -Name '业务路径已登记' -Ok ($missingBusiness.Count -eq 0) `
        -Detail $(if ($missingBusiness.Count -eq 0) { ('{0} 组路径' -f $businessPaths.Count) } else { '缺: ' + ($missingBusiness -join ', ') })

    $hasSessionHeader = $openapi -match 'X-Watch-Session'
    Add-Check -Name '私人资料头 X-Watch-Session' -Ok $hasSessionHeader -Detail 'header parameter'
    $hasIdemKey = $openapi -match 'Idempotency-Key'
    Add-Check -Name '幂等键 Idempotency-Key' -Ok $hasIdemKey -Detail 'header parameter'

    $hasOperatorToken = $openapi -match 'X-Operator-Token'
    Add-Check -Name '运营令牌 X-Operator-Token' -Ok $hasOperatorToken -Detail 'header parameter'

    $requiredCodes = @(
        'session_ended', 'identity_required', 'idempotency_conflict',
        'unauthorized_scope', 'object_deleted', 'version_conflict',
        'invalid_recovery_code', 'invalid_recovery_challenge',
        'speech_not_eligible', 'speech_too_long', 'speech_timeout', 'speech_failed',
        'CONSENT_REQUIRED', 'CONSENT_EXPIRED', 'RELATIONSHIP_GUARDRAIL',
        'MEMORY_PAUSED', 'MEMORY_SCOPE_DENIED', 'DELETE_IN_PROGRESS',
        'not_authorized', 'out_of_scope', 'expired', 'match_collected',
        'transition_not_allowed', 'stale_revision', 'conflict_open',
        'already_retracted', 'invalid_source'
    )
    $missingCodes = @()
    foreach ($c in $requiredCodes) {
        if ($openapi -notmatch [regex]::Escape($c)) { $missingCodes += $c }
    }
    Add-Check -Name '关键错误码已登记' -Ok ($missingCodes.Count -eq 0) `
        -Detail $(if ($missingCodes.Count -eq 0) { ('{0}/{0}' -f $requiredCodes.Count) } else { '缺: ' + ($missingCodes -join ', ') })

    $hasIdentityFlags = ($openapi -match 'feature_stable_identity') -and ($openapi -match 'feature_identity_recovery')
    Add-Check -Name '身份开关已登记' -Ok $hasIdentityFlags -Detail 'features.feature_stable_identity / feature_identity_recovery'

    $hasRelationshipFlag = $openapi -match 'feature_relationship_memory'
    Add-Check -Name '关系能力开关已登记' -Ok $hasRelationshipFlag -Detail 'features.feature_relationship_memory'

    $ledgerFields = @('ledger_position', 'completeness', 'kickoff_current', 'time_status', 'stale')
    $missingLedger = @()
    foreach ($f in $ledgerFields) {
        if ($openapi -notmatch [regex]::Escape($f)) { $missingLedger += $f }
    }
    Add-Check -Name '账本与赛程字段已登记' -Ok ($missingLedger.Count -eq 0) `
        -Detail $(if ($missingLedger.Count -eq 0) { '5/5' } else { '缺: ' + ($missingLedger -join ', ') })
}

# ---------------------------------------------------------------------------
# 2. 事件清单
# ---------------------------------------------------------------------------
$eventsRel = 'packages/contracts/events/events.md'
$requiredEvents = @(
    'fact.pending',
    'fact.candidate',
    'fact.confirmed',
    'fact.corrected',
    'fact.retracted',
    'fact.conflict',
    'session.quiet',
    'voice.interrupted',
    'voice.capture_changed',
    'voice.transcript_final',
    'voice.transcript_uncertain',
    'voice.cancelled',
    'voice.degraded',
    'voice.transcript_partial',
    'voice.transcript_adopted',
    'reply.planned',
    'reply.ready',
    'fact.invalidated',
    'session.degraded',
    'delivery.queued',
    'delivery.delivered',
    'delivery.cancelled',
    'memory.paused',
    'deletion.requested',
    'deletion.completed',
    'stage.degraded',
    'notification.disabled',
    'audio.ready',
    'playback.changed',
    'presentation.plan',
    'presentation.cancel',
    'asset.unavailable',
    'safety.paused',
    'safety.resumed'
)

$events = Read-ContractFile $eventsRel
if ($null -eq $events) {
    Add-Check -Name '事件清单文件存在' -Ok $false -Detail $eventsRel
} else {
    Add-Check -Name '事件清单文件存在' -Ok $true -Detail $eventsRel

    # 收集表格行中首列为事件名的行
    $eventRows = @{}
    foreach ($line in ($events -split "`r?`n")) {
        $trimmed = $line.Trim()
        if (-not $trimmed.StartsWith('|')) { continue }
        $cells = @($trimmed.Trim('|') -split '\|')
        if ($cells.Count -lt 2) { continue }
        $firstCell = $cells[0].Trim().Trim('`')
        if ($firstCell -match '^[a-z]+\.[a-z_\-]+$') {
            $eventRows[$firstCell] = $cells
        }
    }

    $missingEvents = @()
    $thinEvents = @()
    foreach ($e in $requiredEvents) {
        if (-not $eventRows.ContainsKey($e)) {
            $missingEvents += $e
        } elseif ($eventRows[$e].Count -lt 4) {
            $thinEvents += $e
        }
    }

    Add-Check -Name '三十四个事件齐全' -Ok ($missingEvents.Count -eq 0) `
        -Detail $(if ($missingEvents.Count -eq 0) { '36/36' } else { '缺: ' + ($missingEvents -join ', ') })

    Add-Check -Name '每个事件含用户后果与附带状态' -Ok ($thinEvents.Count -eq 0) `
        -Detail $(if ($thinEvents.Count -eq 0) { '四列齐全' } else { '列不足: ' + ($thinEvents -join ', ') })
}

# ---------------------------------------------------------------------------
# 3. 术语表
# ---------------------------------------------------------------------------
$glossaryRel = 'packages/contracts/domain/glossary.md'
$requiredTerms = @(
    '比赛', '比赛事实', '用户观察', '待确认', '已确认', '更正', '本场会话', '用户偏好',
    '关系许可', '共同记录', '风险事件', '运营配置', '删除', '撤回屏障', '降级', '安静',
    '身份主体', '访客主体', '观看会话', '设备环境', '授权', '删除请求',
    '关系状态', '许可卡', '记忆对象', '召回资格', '召回版本', '舞台可见性', '占位资产', '表演状态', '动作目录', '表演计划', '呈现资格', '舞台降级',
    '导播台', '操作者', '运营名册', '场次运营状态', '收束', '草稿', '复核决定', '发布门槛', '操作键', '审计线索',
    '安全暂停'
)

$glossary = Read-ContractFile $glossaryRel
if ($null -eq $glossary) {
    Add-Check -Name '术语表文件存在' -Ok $false -Detail $glossaryRel
} else {
    Add-Check -Name '术语表文件存在' -Ok $true -Detail $glossaryRel

    $termRows = @{}
    foreach ($line in ($glossary -split "`r?`n")) {
        $trimmed = $line.Trim()
        if (-not $trimmed.StartsWith('|')) { continue }
        $cells = @($trimmed.Trim('|') -split '\|')
        if ($cells.Count -lt 2) { continue }
        $firstCell = $cells[0].Trim()
        if ($firstCell -ne '' -and $firstCell -notmatch '^-+$' -and $firstCell -ne '术语') {
            $termRows[$firstCell] = $cells
        }
    }

    $missingTerms = @()
    $noBoundary = @()
    foreach ($t in $requiredTerms) {
        if (-not $termRows.ContainsKey($t)) {
            $missingTerms += $t
        } elseif ($termRows[$t].Count -lt 4) {
            $noBoundary += $t
        }
    }

    Add-Check -Name '45 条契约术语齐全' -Ok ($missingTerms.Count -eq 0) `
        -Detail $(if ($missingTerms.Count -eq 0) { '45/45' } else { '缺: ' + ($missingTerms -join ', ') })

    Add-Check -Name '每条术语含"不是什么"' -Ok ($noBoundary.Count -eq 0) `
        -Detail $(if ($noBoundary.Count -eq 0) { '四列齐全' } else { '列不足: ' + ($noBoundary -join ', ') })

    # 「关系阶段」是废止别名：只能出现在释义里，不得再作为表头主名。
    $contextMd = Read-ContractFile 'CONTEXT.md'
    $glossaryMainName = ($glossary -match '(?m)^\|\s*关系状态\s*\|') -and -not ($glossary -match '(?m)^\|\s*关系阶段\s*\|')
    $contextMainName = ($null -ne $contextMd) -and ($contextMd -match '(?m)^\|\s*关系状态\s*\|') -and -not ($contextMd -match '(?m)^\|\s*关系阶段\s*\|')
    Add-Check -Name '关系术语主名正确' -Ok ($glossaryMainName -and $contextMainName) `
        -Detail $(if ($glossaryMainName -and $contextMainName) { '关系状态（关系阶段仅作别名）' } else { '主名应为「关系状态」，不得以「关系阶段」为主名' })
}

# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------
$failed = @($findings | Where-Object { -not $_.Ok })

Write-Host ''
Write-Host '契约起点校验' -ForegroundColor Cyan
Write-Host ('工作区：{0}' -f (Split-Path -Leaf $repoRoot)) -ForegroundColor DarkGray
Write-Host ''

foreach ($f in $findings) {
    if ($f.Ok) {
        Write-Host ('[PASS] {0,-32} {1}' -f $f.Name, $f.Detail) -ForegroundColor Green
    } else {
        Write-Host ('[FAIL] {0,-32} {1}' -f $f.Name, $f.Detail) -ForegroundColor Red
    }
}

Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($findings.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $reportFull = $ReportPath
    if (-not [System.IO.Path]::IsPathRooted($reportFull)) { $reportFull = Join-Path $repoRoot $reportFull }
    $dir = Split-Path -Parent $reportFull
    if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# 契约起点校验报告')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('- 生成时间：{0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    [void]$sb.AppendLine(('- 结果：通过 {0} / 失败 {1}' -f ($findings.Count - $failed.Count), $failed.Count))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| 状态 | 检查项 | 说明 |')
    [void]$sb.AppendLine('| --- | --- | --- |')
    foreach ($f in $findings) {
        $status = if ($f.Ok) { 'PASS' } else { 'FAIL' }
        [void]$sb.AppendLine(('| {0} | {1} | {2} |' -f $status, $f.Name, $f.Detail))
    }
    [System.IO.File]::WriteAllText($reportFull, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ('报告已写入：{0}' -f $reportFull) -ForegroundColor DarkGray
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
