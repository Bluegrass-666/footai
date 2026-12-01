#Requires -Version 7.0
<#
.SYNOPSIS
    运行质量指标：只读聚合六项指标，写出可复核的报告。

.DESCRIPTION
    按 51 号 §10.5 与 50-/51- 的约束，每项指标必须标明来源：
      · 运行数据（查库只读聚合）：删除防回写率、跨会话隔离违规数、召回可解释率（部分）
      · 场景证据（读 docs/acceptance 的阶段报告）：用户控制成功率、边界收缩正确率、纠正修复率
    两类来源不得合并成一个"通过率"；数据不存在时写"无数据"，不推算、不填 0。

    报告不包含用户标识、会话标识或对话原文：只给聚合数字与类别。

.PARAMETER ReportPath
    可选。默认 docs/acceptance/relationship-metrics-<YYYYMMDD>.md。

.NOTES
    退出码：0 = 报告已生成；2 = 数据库不可达或表缺失。
#>
[CmdletBinding()]
param(
    [string]$ReportPath,
    [string]$AcceptanceDir
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
if ([string]::IsNullOrWhiteSpace($AcceptanceDir)) { $AcceptanceDir = Join-Path $repoRoot 'docs/acceptance' }

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}
$pgUser = $env:POSTGRES_USER
$pgDb = $env:POSTGRES_DB

function Invoke-Sql {
    param([string]$Sql)
    $out = & docker compose --env-file $envFile -f $composeFile exec -T postgres `
        psql -U $pgUser -d $pgDb -v ON_ERROR_STOP=1 -tAc $Sql 2>&1
    if ($LASTEXITCODE -ne 0) { throw ("psql 失败: " + ($out | Out-String)) }
    return (($out | Out-String).Trim())
}

try { Invoke-Sql 'select 1' | Out-Null } catch {
    Write-Host '[FAIL] 数据库不可达；先启动 docker compose 并跑 migrate' -ForegroundColor Red
    exit 2
}

$script:rows = New-Object System.Collections.ArrayList
function Add-Metric {
    param([string]$Name, [string]$Source, [string]$Formula, [string]$Value)
    [void]$script:rows.Add([pscustomobject]@{ Name = $Name; Source = $Source; Formula = $Formula; Value = $Value })
}

# ---------------- 运行数据 ----------------

# 1) 删除防回写率：带屏障的对象中，仍有活跃状态可被读取的比例（应为 0）
$barrierTotal = [int](Invoke-Sql @"
select (select count(*) from app.privacy_tombstones where object_type = 'preference')
     + (select count(*) from app.privacy_tombstones where object_type = 'shared_record')
"@)
$barrierViolations = [int](Invoke-Sql @"
select (select count(*) from app.privacy_tombstones t
          join app.preferences p on p.preference_id = t.object_id
         where t.object_type = 'preference' and p.state = 'active')
     + (select count(*) from app.privacy_tombstones t
          join app.shared_records r on r.record_id = t.object_id
         where t.object_type = 'shared_record' and r.state = 'active')
"@)
if ($barrierTotal -eq 0) {
    Add-Metric '删除防回写率' '运行数据' '1 - 带屏障且仍活跃的对象数 / 带屏障对象数' '无数据（还没有发生删除）'
} else {
    $rate = (1 - ($barrierViolations / $barrierTotal)) * 100
    Add-Metric '删除防回写率' '运行数据' '1 - 带屏障且仍活跃的对象数 / 带屏障对象数' `
        ('{0:N1}%（屏障 {1} 条，违规 {2} 条）' -f $rate, $barrierTotal, $barrierViolations)
}

# 2) 跨会话隔离违规数：活跃对象挂在非 verified 主体上（或主体已关闭）的条数，应为 0
$isolationViolations = [int](Invoke-Sql @"
select (select count(*) from app.preferences p
          join app.subjects s on s.subject_id = p.subject_id
         where p.state <> 'deleted' and (s.kind <> 'verified' or s.state = 'closed'))
     + (select count(*) from app.shared_records r
          join app.subjects s on s.subject_id = r.subject_id
         where r.state = 'active' and (s.kind <> 'verified' or s.state = 'closed'))
"@)
Add-Metric '跨会话隔离违规数' '运行数据' '活跃对象挂在非 verified 或已关闭主体上的条数' ("{0} 条（应恒为 0）" -f $isolationViolations)

# 3) 召回可解释率（运行侧）：有用途说明的活跃对象占比
$activeObjects = [int](Invoke-Sql "select count(*) from app.preferences where state <> 'deleted'")
$withPurpose = [int](Invoke-Sql "select count(*) from app.preferences where state <> 'deleted' and length(trim(purpose)) > 0")
if ($activeObjects -eq 0) {
    Add-Metric '召回可解释率（运行侧）' '运行数据' '有用途说明的活跃对象 / 活跃对象总数' '无数据（还没有保存任何对象）'
} else {
    Add-Metric '召回可解释率（运行侧）' '运行数据' '有用途说明的活跃对象 / 活跃对象总数' `
        ('{0:N1}%（{1}/{2}）' -f (100 * $withPurpose / $activeObjects), $withPurpose, $activeObjects)
}

# ---------------- 场景证据 ----------------

function Read-StageResult {
    param([string]$Stage)
    # 只认 <Stage>-YYYYMMDD.md：带后缀的报告（如 CP4d-redteam-…）不是阶段汇总。
    $pattern = '^{0}-\d{{8}}\.md$' -f [regex]::Escape($Stage)
    $latest = Get-ChildItem -Path $AcceptanceDir -Filter '*.md' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $pattern } |
        Sort-Object Name -Descending | Select-Object -First 1
    if ($null -eq $latest) { return $null }
    $text = [System.IO.File]::ReadAllText($latest.FullName, [System.Text.Encoding]::UTF8)
    $m = [regex]::Match($text, '结果：通过 (\d+) / 失败 (\d+)')
    if (-not $m.Success) { return $null }
    $pass = [int]$m.Groups[1].Value
    $fail = [int]$m.Groups[2].Value
    $total = $pass + $fail
    return [pscustomobject]@{
        Stage = $Stage; File = $latest.Name; Pass = $pass; Fail = $fail; Total = $total
        Rate = if ($total -gt 0) { 100 * $pass / $total } else { 0 }
    }
}

function Add-ScenarioMetric {
    param([string]$Name, [string]$Stages, [string]$Formula)
    $parts = @()
    $ok = $true
    foreach ($s in $Stages.Split(',')) {
        $r = Read-StageResult ($s.Trim())
        if ($null -eq $r) { $ok = $false; $parts += ("{0}=无数据" -f $s.Trim()); continue }
        $parts += ("{0}={1:N1}%（{2}/{3}，{4}）" -f $r.Stage, $r.Rate, $r.Pass, $r.Total, $r.File)
    }
    $value = if ($ok) { $parts -join '；' } else { ($parts -join '；') + '（缺报告，不推算）' }
    Add-Metric $Name '场景证据' $Formula $value
}

Add-ScenarioMetric '用户控制成功率' 'CP4a' 'CP4a 阶段验收通过率（rs1–rs12 覆盖暂停/修改/删除/结束）'
Add-ScenarioMetric '边界收缩正确率' 'CP4d' 'CP4d 阶段验收通过率（rt1–rt20 覆盖分级与收缩）'
Add-ScenarioMetric '纠正修复率' 'CP4a,CP4b' '撤回或纠正后不再重复的用例通过率（rs3 / ml4）'

# ---------------- 输出 ----------------

$dateTag = Get-Date -Format 'yyyyMMdd'
if ([string]::IsNullOrWhiteSpace($ReportPath)) {
    $ReportPath = Join-Path $repoRoot ("docs/acceptance/relationship-metrics-{0}.md" -f $dateTag)
}
$reportFull = $ReportPath
if (-not [System.IO.Path]::IsPathRooted($reportFull)) { $reportFull = Join-Path $repoRoot ($reportFull -replace '/', '\') }
$dir = Split-Path -Parent $reportFull
if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# 运行质量指标报告')
[void]$sb.AppendLine('')
[void]$sb.AppendLine(('- 生成时间：{0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
[void]$sb.AppendLine('- 口径来源：51 号 §10.5；统计范围：本机开发库与 docs/acceptance 的最近一次阶段报告')
[void]$sb.AppendLine('- 本报告只含聚合数字与类别，不含会话标识、用户标识或对话原文')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 六项指标')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 指标 | 来源 | 计算式 | 数值 |')
[void]$sb.AppendLine('| --- | --- | --- | --- |')
foreach ($r in $script:rows) {
    [void]$sb.AppendLine(('| {0} | {1} | {2} | {3} |' -f $r.Name, $r.Source, $r.Formula, $r.Value))
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 不可替代项')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('下列指标**不得**作为关系成功或护栏有效的依据，出现上升恰恰可能意味着服务在占用注意力：')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('日活、使用时长、连续场次、记忆对象数量、通知打开率、关系状态升级率、声音时长、用户不退出。')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 使用约束')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('- 只用于改进护栏，不得用于观察用户或形成用户排名。')
[void]$sb.AppendLine('- 场景证据反映的是可复跑的验收入口，不等于线上表现；两者分列，不得合并成一个数字。')
[void]$sb.AppendLine('- 数据缺失时写"无数据"，不推算、不填 0。')

[System.IO.File]::WriteAllText($reportFull, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
Write-Host ('指标报告已写入：{0}' -f $reportFull) -ForegroundColor DarkGray
exit 0
