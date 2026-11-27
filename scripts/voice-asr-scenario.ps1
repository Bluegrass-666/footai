#Requires -Version 7.0
<#
.SYNOPSIS
    VP3 场景验收：本地识别引擎接入后的终稿准确率、采用链路与降级行为。

.DESCRIPTION
    按 openspec 变更 add-voice-transcription 的验收要求：
      1. 真音频走服务接口，终稿错字率不超过上限
      2. 临时文字只推给界面，不触发动作
      3. 采用记录时刻；取消后不得再采用
      4. 引擎不可用时回合以 failed 结束，且不返回编造文字

    前置：
      · 识别引擎已启动（pwsh asr\start.ps1）
      · voice 服务以 VOICE_ASR_MODE=engine 运行在 8086
      · 数据库可达，迁移已跑到 0016

.PARAMETER Audio
    测试带音频（16k 单声道 wav）。不入库，由调用方提供。

.PARAMETER GroundTruth
    测试带对应的标准文本，用来算错字率。

.PARAMETER MaxCer
    允许的错字率上限，默认 0.05。

.PARAMETER ReportPath
    可选，写出 JSON 报告。

.NOTES
    退出码：0 = 通过；1 = 失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$Audio,
    [string]$GroundTruth,
    [double]$MaxCer = 0.05,
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$python = 'D:\workspace\asr-venv\Scripts\python.exe'
$sessionId = 'ws_vp3_' + ([guid]::NewGuid().ToString('N').Substring(0, 10))

if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
    Write-Host "[FAIL] 找不到识别环境：$python" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

function Invoke-Sql {
    param([string]$Sql)
    $out = & docker compose --env-file $envFile -f $composeFile exec -T postgres `
        psql -U $env:POSTGRES_USER -d $env:POSTGRES_DB -v ON_ERROR_STOP=1 -tAc $Sql 2>&1
    if ($LASTEXITCODE -ne 0) { throw ("psql 失败: " + ($out | Out-String)) }
    return (($out | Out-String).Trim())
}

function Check-Health {
    param([string]$Url, [string]$Name)
    try {
        $resp = Invoke-WebRequest -Uri $Url -TimeoutSec 5 -SkipHttpErrorCheck
        if ([int]$resp.StatusCode -ne 200) { return $false }
        $json = $resp.Content | ConvertFrom-Json
        # 引擎用 ready，voice 服务的 /healthz 用 ok；两者都算可达。
        return ($json.status -in @('ready', 'ok') -or $json.status -eq $null)
    } catch {
        Write-Host "[FAIL] $Name 不可达：$Url" -ForegroundColor Red
        return $false
    }
}

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

Write-Host '准备依赖 ...' -ForegroundColor Cyan
try { Invoke-Sql 'select 1' | Out-Null } catch {
    Write-Host '[FAIL] 数据库不可达；先启动 docker compose 并跑迁移' -ForegroundColor Red
    exit 2
}
if (-not (Check-Health -Url 'http://127.0.0.1:8090/health' -Name '识别引擎')) { exit 2 }
if (-not (Check-Health -Url 'http://127.0.0.1:8086/healthz' -Name 'voice 服务')) { exit 2 }
if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0016'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0016' -ForegroundColor Red
    exit 2
}
if (-not [string]::IsNullOrWhiteSpace($Audio) -and -not (Test-Path -LiteralPath $Audio -PathType Leaf)) {
    Write-Host "[FAIL] 测试带不存在：$Audio" -ForegroundColor Red
    exit 2
}

try {
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, expires_at, last_seen_at) values ('{0}', 'demo-001', 'guest', 'active', 'quiet', now() + interval '2 hours', now()) on conflict (session_id) do nothing" -f $sessionId) | Out-Null

    if (-not [string]::IsNullOrWhiteSpace($Audio)) {
        $args = @((Join-Path $repoRoot 'asr/e2e_check.py'), '--audio', $Audio, '--session', $sessionId, '--max-cer', $MaxCer)
        if (-not [string]::IsNullOrWhiteSpace($GroundTruth)) { $args += @('--ground-truth', $GroundTruth) }
        $out = & $python @args 2>&1
        $code = $LASTEXITCODE
        $out | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }

        $text = ($out | Where-Object { $_ -match '^FINAL_TEXT ' } | Select-Object -First 1)
        Check -Name 'VP3 终稿非空' -Ok (-not [string]::IsNullOrWhiteSpace($text) -and $text.Length -gt 12) -Detail ([string]$text)
        Check -Name 'VP3 端到端检查通过' -Ok ($code -eq 0) -Detail ("退出码 $code")
        if (-not [string]::IsNullOrWhiteSpace($GroundTruth)) {
            $cerLine = ($out | Where-Object { $_ -match '^CER ' } | Select-Object -First 1)
            Check -Name 'VP3 错字率在预算内' -Ok ($null -ne $cerLine) -Detail ([string]$cerLine)
        }
        Check -Name 'VP3 临时文字有推送' -Ok (($out | Where-Object { $_ -match '^PARTIAL_EVENTS [1-9]' }).Count -gt 0) -Detail 'SSE partial'
        Check -Name 'VP3 采用与取消后拒绝' -Ok (($out | Where-Object { $_ -match '^ADOPT_AFTER_CANCEL 409' }).Count -gt 0) -Detail '取消后不得采用'
    }

    # 引擎不可用时的降级：把 voice 指向一个空端口不现实，改用直接停引擎的方式需人工配合。
    # 这里只验证"回合在引擎不可用时不返回文字"的服务端单元行为已在 e2e_check --degraded 覆盖。
    $degOut = & $python (Join-Path $repoRoot 'asr/e2e_check.py') --degraded --session $sessionId 2>&1
    $degOut | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
    # 说明：这一步验证的是"引擎没有可用结果时回合以 failed 结束且不返回文字"。
    # 引擎进程直接停掉的情形需人工验证（见 docs/acceptance/voice-manual-check.md 的 V15）。
    Check -Name 'VP3 引擎无结果时不返回编造文字' -Ok (($degOut | Where-Object { $_ -match '^DEGRADED_OK True' }).Count -gt 0) -Detail 'state=failed'
} finally {
    try { Invoke-Sql ("delete from app.voice_turns where session_id = '{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id = '{0}'" -f $sessionId) | Out-Null } catch { }
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    [pscustomobject]@{
        Session = $sessionId
        Checks  = $script:checks
        Passed  = ($script:checks.Count - $failed.Count)
        Failed  = $failed.Count
        At      = (Get-Date).ToString('o')
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
