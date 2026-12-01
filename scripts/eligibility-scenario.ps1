#Requires -Version 7.0
<#
.SYNOPSIS
    E1 场景：延迟资格判定（48 号 V1–V12，V7 除外）。
.DESCRIPTION
    验证"这句话现在能不能说"的判定链路：输入来自 gateway 与 facts 的现有接口，
    判定可由纯函数得出，且每次判定留下不可变记录。
    V7（重连跳号）依赖持久连接，本阶段不验，在报告中注明。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')

Initialize-ScheduleScenario

$script:FactsPort = 18096
$script:GatewayPort = 18080
$script:DirectorPort = 18085

function Build-Bin {
    param([string]$OutFile, [string]$Package)
    New-Item -ItemType Directory -Force -Path $script:BinRoot | Out-Null
    Push-Location $script:RepoRoot
    try {
        & go build -o (Join-Path $script:BinRoot $OutFile) $Package
        if ($LASTEXITCODE -ne 0) { throw ('构建 ' + $OutFile + ' 失败') }
    } finally { Pop-Location }
}

function Start-Bin {
    param([string]$Exe, [string]$Base, [hashtable]$EnvVars)
    foreach ($k in $EnvVars.Keys) { Set-Item -Path ('Env:' + $k) -Value $EnvVars[$k] }
    $p = Start-Process -FilePath (Join-Path $script:BinRoot $Exe) -PassThru -WindowStyle Hidden
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($Base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return $p }
        } catch { }
    }
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    throw ($Exe + ' 未在 10 秒内就绪')
}

function Stop-Bin {
    param($Proc)
    if ($Proc -and -not $Proc.HasExited) {
        Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue
        $Proc.WaitForExit(3000) | Out-Null
    }
}

function New-Session {
    param([string]$Base, [string]$MatchID)
    $r = Invoke-Api $Base 'POST' '/v1/watch-sessions' @{ match_id = $MatchID } `
        @{ 'Idempotency-Key' = [guid]::NewGuid().ToString() }
    if ($r.Status -ne 201 -and $r.Status -ne 200) { throw ('创建会话失败: ' + $r.Status) }
    return $r.Json.session_id
}

function Set-Mode {
    param([string]$Base, [string]$SID, [string]$Mode, [int]$Version, [bool]$Quiet = $false)
    $body = @{ spoiler_mode = $Mode; expected_version = $Version }
    if ($Quiet) { $body['quiet'] = $true } else { $body['quiet'] = $false }
    return Invoke-Api $Base 'PATCH' ('/v1/watch-sessions/' + $SID + '/controls') $body @{ 'X-Watch-Session' = $SID }
}

function Invoke-Evaluate {
    param([string]$Base, [string]$Token, [string]$SID, [hashtable]$Body)
    $headers = @{ 'X-Admin-Token' = $Token; 'X-Watch-Session' = $SID }
    return Invoke-Api $Base 'POST' '/v1/admin/eligibility/evaluate' $Body $headers
}

function Get-LastDecision {
    return (Invoke-Sql 'select decision || ''/'' || reason_code from app.decision_record order by record_id desc limit 1')
}

function Get-DecisionCount {
    return [int](Invoke-Sql 'select count(*) from app.decision_record')
}

# ---------------------------------------------------------------------------
# 1. 数据准备：一份已确认比分
# ---------------------------------------------------------------------------
# 会话引用比赛，必须先清掉，否则 fixture 重置会被外键挡住。
Invoke-Sql @'
delete from app.decision_record;
delete from app.user_observations where session_id in (select session_id from app.watch_sessions);
delete from app.identity_challenges where session_id in (select session_id from app.watch_sessions);
delete from app.recovery_challenges where session_id in (select session_id from app.watch_sessions);
delete from app.watch_sessions;
'@ | Out-Null

Reset-FixtureData
Build-Bin 'facts.exe' './services/facts/cmd/facts'
Build-Bin 'gateway.exe' './services/gateway/cmd/gateway'
Build-Bin 'director.exe' './services/director/cmd/director'

$baseFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $baseFixture
Check '赛程 fixture 就绪' ($code -eq 0) ("exit=" + $code)
Reset-LedgerForMatch 'match-demo-001'
$matchID = Get-MatchID 'match-demo-001'

$goalFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json'
$code = Invoke-Candidate $goalFixture
Check '已确认事实就绪（1:0）' ($code -eq 0) ("exit=" + $code)

# V4：同一候选重放不产生第二次事实
$versionBefore = Invoke-Sql ("select version from app.match_snapshots where match_id='$matchID'")
$code = Invoke-Candidate $goalFixture
$versionAfter = Invoke-Sql ("select version from app.match_snapshots where match_id='$matchID'")
Check 'V4 重复候选不改变事实版本' ($code -eq 0 -and $versionBefore -eq $versionAfter) `
    ("before=" + $versionBefore + " after=" + $versionAfter)

Invoke-Sql 'truncate table app.decision_record' | Out-Null

# ---------------------------------------------------------------------------
# 2. 起三个服务
# ---------------------------------------------------------------------------
$token = Set-AdminToken
$factsBase = 'http://127.0.0.1:' + $script:FactsPort
$gwBase = 'http://127.0.0.1:' + $script:GatewayPort
$dirBase = 'http://127.0.0.1:' + $script:DirectorPort

$factsProc = Start-Bin 'facts.exe' $factsBase @{ FACTS_ADDR = ('127.0.0.1:' + $script:FactsPort) }
$gwProc = Start-Bin 'gateway.exe' $gwBase @{ GATEWAY_ADDR = ('127.0.0.1:' + $script:GatewayPort) }
$dirProc = Start-Bin 'director.exe' $dirBase @{
    DIRECTOR_ADDR    = ('127.0.0.1:' + $script:DirectorPort)
    GATEWAY_BASE_URL = $gwBase
    FACTS_BASE_URL   = $factsBase
    LEDGER_ADMIN_TOKEN = $token
}

try {
    $s1 = New-Session $gwBase $matchID
    $r = Set-Mode $gwBase $s1 'strict' 1
    Check '会话默认严格保护并已关闭静音' ($r.Status -eq 200) ("status=" + $r.Status)
    $occ = (Get-Date).ToUniversalTime().AddMinutes(-5).ToString('yyyy-MM-ddTHH:mm:ssZ')

    # V1：严格保护 + 进度未知 -> 不给结果，只给入口
    $e = Invoke-Evaluate $dirBase $token $s1 @{ session_id = $s1; occurred_at = $occ }
    Check 'V1 严格保护不自动展示' ($e.Status -eq 200 -and $e.Json.decision -eq 'need_user_confirmation') `
        ("decision=" + $e.Json.decision + " reason=" + $e.Json.reason)

    # V2：平衡陪看 + 窗口未到 -> 等待
    $null = Set-Mode $gwBase $s1 'balanced' 2
    $e = Invoke-Evaluate $dirBase $token $s1 @{ session_id = $s1; occurred_at = $occ }
    Check 'V2 平衡陪看窗口未到保持等待' ($e.Json.decision -eq 'hold' -and $e.Json.reason -eq 'window_open') `
        ("decision=" + $e.Json.decision + " reason=" + $e.Json.reason)

    # V5：旧版本未送达 -> replace
    $null = Set-Mode $gwBase $s1 'fast' 3
    $e = Invoke-Evaluate $dirBase $token $s1 @{ session_id = $s1; occurred_at = $occ; has_pending_replacement = $true }
    Check 'V5 旧表达被替换' ($e.Json.decision -eq 'replace' -and $e.Json.reason -eq 'superseded') `
        ("decision=" + $e.Json.decision + " reason=" + $e.Json.reason)

    # V11：切回严格保护后按新档位重判
    $null = Set-Mode $gwBase $s1 'strict' 4
    $e = Invoke-Evaluate $dirBase $token $s1 @{ session_id = $s1; occurred_at = $occ }
    Check 'V11 切回严格保护后立即重判' ($e.Json.decision -eq 'need_user_confirmation') `
        ("decision=" + $e.Json.decision)
    $cur = Invoke-Sql ("select control_version from app.watch_sessions where session_id='$s1'")
    Check 'V11 记录使用最新控制版本' (($e.Json.record_id -gt 0) -and ($cur -eq '5')) ("version=" + $cur)

    # V8：观察含剧透文本，只影响本会话前沿，且不落原文
    $obsBody = @{ content = '我刚看到主队 2:0 庆祝了，裁判还在看' }
    $o = Invoke-Api $gwBase 'POST' ('/v1/watch-sessions/' + $s1 + '/observations') $obsBody `
        @{ 'X-Watch-Session' = $s1; 'Idempotency-Key' = [guid]::NewGuid().ToString() }
    Check 'V8 观察已接收' ($o.Status -eq 201 -or $o.Status -eq 200) ("status=" + $o.Status)
    $e = Invoke-Evaluate $dirBase $token $s1 @{ session_id = $s1; occurred_at = $occ }
    Check 'V8 观察只推进前沿' ($e.Json.decision -eq 'deliver') ("decision=" + $e.Json.decision)
    $leak = Invoke-Sql "select count(*) from app.decision_record where reason_code like '%2:0%' or decision like '%裁判%'"
    Check 'V8 记录不含观察原文' ($leak -eq '0') ("leak=" + $leak)
    $src = Invoke-Sql "select frontier_source from app.decision_record order by record_id desc limit 1"
    Check 'V8 前沿来源为显式观察' ($src -eq 'explicit_observation') $src

    # V9：另一会话不读取本会话的观察
    $s2 = New-Session $gwBase $matchID
    $null = Set-Mode $gwBase $s2 'strict' 1
    $e = Invoke-Evaluate $dirBase $token $s2 @{ session_id = $s2; occurred_at = $occ }
    Check 'V9 新会话仍按前沿未知处理' ($e.Json.decision -eq 'need_user_confirmation') `
        ("decision=" + $e.Json.decision)

    # V6 / V12：结束后迟到表达一律取消
    $end = Invoke-Api $gwBase 'POST' ('/v1/watch-sessions/' + $s1 + '/end') @{} `
        @{ 'X-Watch-Session' = $s1; 'Idempotency-Key' = [guid]::NewGuid().ToString() }
    Check '会话已结束' ($end.Status -eq 200) ("status=" + $end.Status)
    $e = Invoke-Evaluate $dirBase $token $s1 @{ session_id = $s1; occurred_at = $occ }
    Check 'V6 结束后旧交付被取消' ($e.Json.decision -eq 'cancel' -and $e.Json.reason -eq 'control_cancel') `
        ("decision=" + $e.Json.decision)
    $e = Invoke-Evaluate $dirBase $token $s1 @{ session_id = $s1; occurred_at = $occ; has_pending_replacement = $true }
    Check 'V12 结束后更正也不追唤' ($e.Json.decision -eq 'cancel') ("decision=" + $e.Json.decision)

    # V3：来源冲突时收缩为等待
    $conflictFixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-conflict.json'
    $code = Invoke-Candidate $conflictFixture
    Check '互斥候选已应用' ($code -eq 0) ("exit=" + $code)
    $e = Invoke-Evaluate $dirBase $token $s2 @{ session_id = $s2; occurred_at = $occ }
    Check 'V3 冲突时收缩为等待' ($e.Json.decision -eq 'hold' -and $e.Json.reason -eq 'fact_conflicted') `
        ("decision=" + $e.Json.decision + " reason=" + $e.Json.reason)

    # V10：事实服务不可达时不表达，也不写记录
    Stop-Bin $factsProc
    Start-Sleep -Milliseconds 500
    $before = Get-DecisionCount
    $e = Invoke-Evaluate $dirBase $token $s2 @{ session_id = $s2; occurred_at = $occ }
    $after = Get-DecisionCount
    Check 'V10 依赖不可用时拒绝判定' ($e.Status -eq 503 -and $before -eq $after) `
        ("status=" + $e.Status + " records=" + $before + '->' + $after)

    # V7：本阶段不验
    Write-Host '[SKIP] V7 重连跳号：依赖持久连接，属下一批' -ForegroundColor Yellow
} finally {
    Stop-Bin $dirProc
    Stop-Bin $gwProc
    Stop-Bin $factsProc
}

$failed = Write-ScenarioResult -Name 'eligibility' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
