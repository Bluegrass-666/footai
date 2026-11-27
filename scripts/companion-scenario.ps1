#Requires -Version 7.0
<#
.SYNOPSIS
    CP1/CP2 场景验收：陪看回合的建立、幂等、取消、控制优先与快照投影。

.DESCRIPTION
    按 50 号施工设计 §4.5、§10 验证：
      cp1  建回合返回控制版本快照；同幂等键只产生一个回合；取消幂等且不可逆；
           会话结束后拒绝新回合；未带幂等键被拒；库中不存在回复正文字段；
           会话范围的快照只给三个槽位且待确认不带内容

    脚本自己启动 gateway（18080）、facts（18081）、companion（18082），不触碰已在运行的服务，
    只使用演示场次 demo-001，结束时清理本脚本建立的会话与回合。

.PARAMETER Case
    cp1 / cp2 / all（默认 all）。cp2 在 CP1 完成后补齐。

.PARAMETER ReportPath
    可选。把结果写成 JSON 报告。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [ValidateSet('cp1', 'cp2', 'all')]
    [string]$Case = 'all',

    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gatewayBase = 'http://127.0.0.1:18080'
$factsBase = 'http://127.0.0.1:18081'
$companionBase = 'http://127.0.0.1:18082'
$sessionId = ('ws_cp_' + ([guid]::NewGuid().ToString('N').Substring(0, 12)))
$endedSessionId = ('ws_cpe_' + ([guid]::NewGuid().ToString('N').Substring(0, 12)))

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}
if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red
    exit 2
}
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 docker 命令' -ForegroundColor Red
    exit 2
}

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

Write-Host '准备依赖 ...' -ForegroundColor Cyan
try {
    Invoke-Sql 'select 1' | Out-Null
} catch {
    Write-Host '[FAIL] 数据库不可达；先启动 docker compose 并跑 migrate' -ForegroundColor Red
    exit 2
}
if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0017'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0017；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'companion'; pkg = './services/companion/cmd/companion' })) {
        & go build -o (Join-Path $binRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) {
            Write-Host ('[FAIL] 构建 {0} 失败' -f $svc.name) -ForegroundColor Red
            exit 2
        }

    }

} finally {
    Pop-Location
}

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) {
        Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green
    } else {
        Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red
    }
}

function Invoke-Api {
    param([string]$Base, [string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers)
    $params = @{
        Uri                = ($Base + $Path)
        Method             = $Method
        SkipHttpErrorCheck = $true
        TimeoutSec         = 15
    }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress)
    }
    if ($null -ne $Headers) { $params['Headers'] = $Headers }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}

function Wait-Healthy {
    param([string]$Base, [string]$Name)
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($Base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return }
        } catch { }
    }
    throw ("{0} 未在 15 秒内就绪" -f $Name)
}

function Start-Svc {
    param([string]$Name, [hashtable]$EnvVars, [string]$Base)
    foreach ($k in $EnvVars.Keys) { Set-Item -Path ('Env:' + $k) -Value $EnvVars[$k] }
    $p = Start-Process -FilePath (Join-Path $binRoot ($Name + '.exe')) -PassThru -WindowStyle Hidden
    Wait-Healthy -Base $Base -Name $Name
    return $p
}

function Stop-Svc {
    param($Proc)
    if ($null -ne $Proc -and -not $Proc.HasExited) {
        Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
    }
}

$oldAddr = @{
    GATEWAY_ADDR     = $env:GATEWAY_ADDR
    FACTS_ADDR       = $env:FACTS_ADDR
    COMPANION_ADDR   = $env:COMPANION_ADDR
    COMPANION_GATEWAY_URL = $env:COMPANION_GATEWAY_URL
    COMPANION_FACTS_URL   = $env:COMPANION_FACTS_URL
}
$procs = @()
try {
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, expires_at, last_seen_at) values ('{0}', 'demo-001', 'guest', 'active', 'quiet', now() + interval '2 hours', now()) on conflict (session_id) do nothing" -f $sessionId) | Out-Null
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, expires_at, last_seen_at) values ('{0}', 'demo-001', 'guest', 'active', 'quiet', now() + interval '2 hours', now()) on conflict (session_id) do nothing" -f $endedSessionId) | Out-Null

    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18080' }
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18081' }
    # CP1 只验证控制与取消，因此生成关闭；CP2 才用桩生成。
    $llmMode = if ($Case -eq 'cp2') { 'stub' } else { 'off' }
    $companionProc = Start-Svc -Name 'companion' -Base $companionBase -EnvVars @{
        COMPANION_ADDR        = '127.0.0.1:18082'
        COMPANION_GATEWAY_URL = $gatewayBase
        COMPANION_FACTS_URL   = $factsBase
        COMPANION_LLM_MODE    = $llmMode
    }
    $procs += $companionProc

    if ($Case -eq 'cp1' -or $Case -eq 'all') {
        # 未带幂等键：拒绝，且不建行
        $noKey = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' -Body ([ordered]@{
                session_id = $sessionId; origin = 'user_text'; text = '刚才进球了吗'
            })
        Check -Name 'C1 未带幂等键被拒' -Ok ($noKey.Status -eq 400 -and $noKey.Json.code -eq 'idempotency_key_required') `
            -Detail ('状态 {0} {1}' -f $noKey.Status, $noKey.Json.code)

        # 正常建立：201，控制版本取自 gateway
        $nonce = [guid]::NewGuid().ToString()
        $open = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
            -Body ([ordered]@{ session_id = $sessionId; origin = 'user_text'; text = '刚才进球了吗' }) `
            -Headers @{ 'Idempotency-Key' = $nonce }
        Check -Name 'C1 建回合返回 201 与 received' -Ok ($open.Status -eq 201 -and $open.Json.state -eq 'received') `
            -Detail ('状态 {0} {1}' -f $open.Status, $open.Json.state)
        $turnId = $open.Json.turn_id
        $sessionVersion = Invoke-Sql ("select control_version from app.watch_sessions where session_id = '{0}'" -f $sessionId)
        Check -Name 'C1 回合记录了控制版本快照' -Ok ("$($open.Json.control_version)" -eq "$sessionVersion") `
            -Detail ('回合 {0} / 会话 {1}' -f $open.Json.control_version, $sessionVersion)

        # 幂等：同键第二次返回同一回合，库里只有一行
        $again = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
            -Body ([ordered]@{ session_id = $sessionId; origin = 'user_text'; text = '刚才进球了吗' }) `
            -Headers @{ 'Idempotency-Key' = $nonce }
        Check -Name 'C1 同幂等键只产生一个回合' -Ok ($again.Json.turn_id -eq $turnId) `
            -Detail ('{0} vs {1}' -f $turnId, $again.Json.turn_id)
        $rows = Invoke-Sql ("select count(*) from app.companion_turns where session_id = '{0}'" -f $sessionId)
        Check -Name 'C1 库里只有一行' -Ok ($rows -eq '1') -Detail ('行数 {0}' -f $rows)

        # 幂等键与请求体不一致：冲突
        $mismatch = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
            -Body ([ordered]@{ session_id = $sessionId; origin = 'user_text'; text = 'x'; client_nonce = 'other' }) `
            -Headers @{ 'Idempotency-Key' = ([guid]::NewGuid().ToString()) }
        Check -Name 'C1 幂等键与请求体不一致被拒' -Ok ($mismatch.Status -eq 409 -and $mismatch.Json.code -eq 'idempotency_conflict') `
            -Detail ('状态 {0} {1}' -f $mismatch.Status, $mismatch.Json.code)

        # 取消幂等
        $cancel1 = Invoke-Api -Base $companionBase -Method POST -Path ('/v1/companion-turns/{0}/cancel' -f $turnId) -Body ([ordered]@{ reason = 'user_stop' })
        $cancel2 = Invoke-Api -Base $companionBase -Method POST -Path ('/v1/companion-turns/{0}/cancel' -f $turnId) -Body ([ordered]@{ reason = 'user_stop' })
        Check -Name 'C1 取消进入 cancelled 且重复取消幂等' -Ok ($cancel1.Json.state -eq 'cancelled' -and $cancel2.Json.state -eq 'cancelled') `
            -Detail ('{0} / {1}' -f $cancel1.Json.state, $cancel2.Json.state)
        $afterCancel = Invoke-Sql ("select state from app.companion_turns where turn_id = '{0}'" -f $turnId)
        Check -Name 'C1 取消后的状态已落库' -Ok ($afterCancel -eq 'cancelled') -Detail ('状态 {0}' -f $afterCancel)

        # 不落原文
        $bodyCols = Invoke-Sql "select count(*) from information_schema.columns where table_schema = 'app' and table_name = 'companion_turns' and column_name in ('reply_text','reply_body','text','body')"
        Check -Name 'C1 库中不存在回复正文列' -Ok ($bodyCols -eq '0') -Detail ('正文字段 {0} 个' -f $bodyCols)

        # 会话结束后拒绝新回合
        Invoke-Sql ("update app.watch_sessions set state = 'ended', ended_at = now() where session_id = '{0}'" -f $endedSessionId) | Out-Null
        $ended = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
            -Body ([ordered]@{ session_id = $endedSessionId; origin = 'user_text'; text = '结束了还问' }) `
            -Headers @{ 'Idempotency-Key' = ([guid]::NewGuid().ToString()) }
        Check -Name 'C1 会话结束后拒绝新回合' -Ok ($ended.Status -eq 409 -and $ended.Json.code -eq 'COMPANION_SESSION_NOT_ACTIVE') `
            -Detail ('状态 {0} {1}' -f $ended.Status, $ended.Json.code)

        # 未知会话
        $ghost = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
            -Body ([ordered]@{ session_id = 'ws_not_exists'; origin = 'user_text'; text = 'x' }) `
            -Headers @{ 'Idempotency-Key' = ([guid]::NewGuid().ToString()) }
        Check -Name 'C1 未知会话无法开回合' -Ok ($ghost.Status -eq 404 -and $ghost.Json.code -eq 'session_not_found') `
            -Detail ('状态 {0} {1}' -f $ghost.Status, $ghost.Json.code)

        # 快照端点：只给三槽位，待确认不带内容
        $snap = Invoke-Api -Base $factsBase -Method GET -Path ('/v1/matches/demo-001/companion-snapshot?session_id={0}' -f $sessionId)
        Check -Name 'C1 快照返回 200 且显式声明槽位覆盖' -Ok ($snap.Status -eq 200 -and $snap.Json.slot_coverage -eq 'match_stage,goal_event,match_end') `
            -Detail ('状态 {0} 覆盖 {1}' -f $snap.Status, $snap.Json.slot_coverage)
        Check -Name 'C1 快照带版本' -Ok (-not [string]::IsNullOrWhiteSpace($snap.Json.snapshot_version)) `
            -Detail ('版本 {0}' -f $snap.Json.snapshot_version)
        $pendingHasContent = $false
        foreach ($p in @($snap.Json.pending_slots)) {
            if ($null -ne $p -and ($null -ne $p.summary -or $null -ne $p.minute -or $null -ne $p.payload)) { $pendingHasContent = $true }
        }
        Check -Name 'C1 待确认槽位不含候选内容' -Ok (-not $pendingHasContent) -Detail '只允许 slot 与 reason'
        $noSession = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/companion-snapshot'
        Check -Name 'C1 快照缺少会话标识被拒' -Ok ($noSession.Status -eq 400) -Detail ('状态 {0}' -f $noSession.Status)
    }
    if ($Case -eq 'cp2' -or $Case -eq 'all') {
        # 重启用桩生成的 companion，CP1 的取消用例已经跑完。
        Stop-Svc -Proc $companionProc
        $companionProc = Start-Svc -Name 'companion' -Base $companionBase -EnvVars @{
            COMPANION_ADDR        = '127.0.0.1:18082'
            COMPANION_GATEWAY_URL = $gatewayBase
            COMPANION_FACTS_URL   = $factsBase
            COMPANION_LLM_MODE    = 'stub'
        }
        # 重启后的进程必须替换进列表，否则 finally 杀不到，会霸占端口影响下一次运行。
        $procs[2] = $companionProc

        function Open-Turn {
            param([string]$Text)
            $r = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
                -Body ([ordered]@{ session_id = $sessionId; origin = 'user_text'; text = $Text }) `
                -Headers @{ 'Idempotency-Key' = ([guid]::NewGuid().ToString()) }
            return $r.Json.turn_id
        }

        function Wait-Terminal {
            param([string]$TurnId, [int]$TimeoutMs = 8000)
            $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
            while ((Get-Date) -lt $deadline) {
                $r = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/{0}' -f $TurnId)
                if ($r.Json.state -in @('presented', 'rejected', 'degraded', 'cancelled')) { return $r.Json }
                Start-Sleep -Milliseconds 150
            }
            return $null
        }

        $factTurn = Open-Turn '现在比分多少'
        $fact = Wait-Terminal -TurnId $factTurn
        Check -Name 'C2 事实查询给出文字回应' -Ok ($null -ne $fact -and $fact.state -eq 'presented' -and $fact.reply_class -eq 'fact_query') `
            -Detail ('状态 {0} 类别 {1}' -f $fact.state, $fact.reply_class)

        $emoTurn = Open-Turn '又输了，真没意思'
        $emo = Wait-Terminal -TurnId $emoTurn
        Check -Name 'C2 情绪表达走固定文案' -Ok ($null -ne $emo -and $emo.state -eq 'presented' -and $emo.reply_class -eq 'emotion') `
            -Detail ('状态 {0} 类别 {1}' -f $emo.state, $emo.reply_class)

        $riskTurn = Open-Turn '这场赔率多少，我想下注'
        $risk = Wait-Terminal -TurnId $riskTurn
        Check -Name 'C2 风险内容被拒绝' -Ok ($null -ne $risk -and $risk.state -eq 'rejected') `
            -Detail ('状态 {0} 原因 {1}' -f $risk.state, $risk.blocked_reason)

        $quietTurn = Open-Turn '安静'
        $quiet = Wait-Terminal -TurnId $quietTurn
        Start-Sleep -Milliseconds 300
        $quietFlag = Invoke-Sql ("select quiet from app.watch_sessions where session_id = '{0}'" -f $sessionId)
        Check -Name 'C2 控制命令真的改了会话' -Ok ($quietFlag -eq 't') -Detail ('quiet={0}' -f $quietFlag)
        Check -Name 'C2 控制命令回确认文案' -Ok ($null -ne $quiet -and $quiet.reply_class -eq 'control') `
            -Detail ('类别 {0}' -f $quiet.reply_class)

        # 反例：生成很慢时用户点停止，迟到的结果不得呈现
        Stop-Svc -Proc $companionProc
        $companionProc = Start-Svc -Name 'companion' -Base $companionBase -EnvVars @{
            COMPANION_ADDR              = '127.0.0.1:18082'
            COMPANION_GATEWAY_URL       = $gatewayBase
            COMPANION_FACTS_URL         = $factsBase
            COMPANION_LLM_MODE          = 'stub'
            COMPANION_LLM_STUB_DELAY_MS = '2500'
        }
        $procs[2] = $companionProc
        $slowTurn = Open-Turn '现在比分多少'
        Start-Sleep -Milliseconds 500
        Invoke-Api -Base $companionBase -Method POST -Path ('/v1/companion-turns/{0}/cancel' -f $slowTurn) -Body ([ordered]@{ reason = 'user_stop' }) | Out-Null
        Start-Sleep -Seconds 3
        $late = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/{0}' -f $slowTurn)
        Check -Name 'C2 生成中取消后迟到结果不呈现' -Ok ($late.Json.state -eq 'cancelled' -and $null -eq $late.Json.presented_at) `
            -Detail ('状态 {0} presented_at {1}' -f $late.Json.state, $late.Json.presented_at)

        # 反例：账本里有一个候选进球时，任何路径都不得产出结论性表达
        Invoke-Sql "insert into app.fact_ledger_entries (entry_id, match_id, position, entry_type, slot, payload, operation_id, actor) values ('e_cp_candidate', 'demo-001', 1, 'candidate', 'goal_event', '{}'::jsonb, 'op_cp_candidate', 'acceptance') on conflict (entry_id) do nothing" | Out-Null
        Invoke-Sql "update app.match_snapshots set ledger_position = 1, state = 'waiting' where match_id = 'demo-001'" | Out-Null
        try {
            $pendingTurn = Open-Turn '刚才进球了吗'
            $pending = Wait-Terminal -TurnId $pendingTurn
            Check -Name 'C2 候选槽位不产出结论' -Ok ($null -ne $pending -and $pending.state -eq 'presented' -and $pending.reply_class -eq 'fact_pending') `
                -Detail ('状态 {0} 类别 {1}' -f $pending.state, $pending.reply_class)
        } finally {
            Invoke-Sql "delete from app.fact_ledger_entries where entry_id = 'e_cp_candidate'" | Out-Null
            Invoke-Sql "update app.match_snapshots set ledger_position = 0, state = 'waiting' where match_id = 'demo-001'" | Out-Null
        }

        # 事实不可达：停掉 facts，新回合必须降级而不是空白等待
        Stop-Svc -Proc $procs[1]
        $procs[1] = $null
        $downTurn = Open-Turn '比分多少'
        $down = Wait-Terminal -TurnId $downTurn
        Check -Name 'C2 事实不可达时降级' -Ok ($null -ne $down -and $down.state -in @('degraded', 'presented')) `
            -Detail ('状态 {0}' -f $down.state)
        Check -Name 'C2 降级不留空白' -Ok ($null -ne $down -and -not [string]::IsNullOrEmpty($down.reply_class)) `
            -Detail ('类别 {0}' -f $down.reply_class)
    }
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    try { Invoke-Sql ("delete from app.companion_turns where session_id in ('{0}','{1}')" -f $sessionId, $endedSessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id in ('{0}','{1}')" -f $sessionId, $endedSessionId) | Out-Null } catch { }
    foreach ($k in $oldAddr.Keys) {
        if ([string]::IsNullOrEmpty($oldAddr[$k])) { Remove-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue } else { Set-Item -Path ('Env:' + $k) -Value $oldAddr[$k] }
    }
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $report = [pscustomobject]@{
        Case    = $Case
        Session = $sessionId
        Checks  = $script:checks
        Passed  = ($script:checks.Count - $failed.Count)
        Failed  = $failed.Count
        At      = (Get-Date).ToString('o')
    }
    $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
    Write-Host ('报告：{0}' -f $ReportPath) -ForegroundColor DarkGray
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
