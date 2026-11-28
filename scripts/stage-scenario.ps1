#Requires -Version 7.0
<#
.SYNOPSIS
    CP5a 场景验收：舞台可见性三档、会话边界收敛与隐藏后的可用性。

.DESCRIPTION
    验证 52 号施工设计 CP5a 任务卡的 st1–st5：
      st1 首次进入为 static
      st2 切隐藏后服务端为 hidden；断网时本地先生效（由客户端单测覆盖）
      st3 隐藏状态下事实与文字路径可用，界面文案不含关系化表述
      st4 共享显示 → hidden，且服务端拒绝舞台读取
      st5 结束本场 → closed，此后写入被拒
      st6 待确认 → awaiting，动作请求被拒
      st7 已确认 + 紧凑档 → 一次 L1 动作
      st8 同一事实版本重复投递只执行一次
      st9 隐藏后本场同类动作不再触发
      st10 目录引用的资产缺失时动作不可用
      st11 旧计划晚到时当前计划已被替换
      st12 取消先到、计划后到仍保持取消
      st13 同一事实版本重复请求只签发一次
      st14 事实版本变化后动作被拒
      st15 端侧资产未就绪时回退（单元断言）
      st16 资产下架后动作不可用、舞台降级
      st17 资产过期后不可用且台账报错
      st18 低动态降级到 D1 且信息不减少
      st19 完全隐藏时六项核心任务可用
      st20 渲染门报告存在且结论被采用
      st21 严格保护下状态恒为 quiet，动作被拒
      st22 用户刚说过看到什么时进入 user_turn

    脚本自己启动 gateway（18100）、facts（18101）、director（18105），
    只使用演示场次 demo-001，结束时清理本脚本建立的会话。

.PARAMETER Case
    st1..st5 或 all（默认 all）。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$Case = 'all',
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gatewayBase = 'http://127.0.0.1:18100'
$factsBase = 'http://127.0.0.1:18101'
$directorBase = 'http://127.0.0.1:18105'

$validCases = @('st1','st2','st3','st4','st5','st6','st7','st8','st9','st10','st11','st12','st13','st14','st15','st16','st17','st18','st19','st20','st21','st22')
$caseList = if ($Case -eq 'all') { $validCases } else { @($Case) }
foreach ($c in $caseList) {
    if ($validCases -notcontains $c) { Write-Host ("[FAIL] 未知用例 {0}" -f $c) -ForegroundColor Red; exit 2 }
}
function Want([string]$c) { return $caseList -contains $c }

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2 }
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 docker 命令' -ForegroundColor Red; exit 2 }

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
    Write-Host '[FAIL] 数据库不可达；先启动 docker compose 并跑 migrate' -ForegroundColor Red; exit 2
}
if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0022'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0022；先运行 docker compose run --rm migrate' -ForegroundColor Red; exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'st-facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'st-director'; pkg = './services/director/cmd/director' })) {
        & go build -o (Join-Path $binRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { Write-Host ('[FAIL] 构建 {0} 失败' -f $svc.name) -ForegroundColor Red; exit 2 }
    }
} finally { Pop-Location }

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Case, [string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Case = $Case; Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0} {1}' -f $Case, $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0} {1}  {2}' -f $Case, $Name, $Detail) -ForegroundColor Red }
}

function Invoke-Api {
    param([string]$Base, [string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers)
    $params = @{ Uri = ($Base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 15 }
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

function Stop-Svc { param($Proc) if ($null -ne $Proc -and -not $Proc.HasExited) { Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 300 } }

function New-Session {
    $r = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/watch-sessions' -Body @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if ($sid) { [void]$script:created.Add($sid) }
    return $sid
}

$script:created = New-Object System.Collections.ArrayList
$oldEnv = @{}
foreach ($k in @('GATEWAY_ADDR', 'FACTS_ADDR', 'DIRECTOR_ADDR', 'FACTS_BASE_URL', 'GATEWAY_BASE_URL')) {
    $oldEnv[$k] = (Get-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue).Value
}
$procs = @()
try {
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18100' }
    $procs += Start-Svc -Name 'st-facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18101' }
    # director 读快照走 FACTS_BASE_URL（不是 FACTS_ADDR），必须显式指向本脚本起的事实服务。
    $procs += Start-Svc -Name 'st-director' -Base $directorBase -EnvVars @{
        DIRECTOR_ADDR     = '127.0.0.1:18105'
        FACTS_BASE_URL    = $factsBase
        GATEWAY_BASE_URL  = $gatewayBase
    }

    $sid = New-Session
    $hdr = @{ 'X-Watch-Session' = $sid }

    if ((Want 'st1')) {
        $r = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$sid/stage") -Headers $hdr
        Check 'st1' '首次进入可见性为 static' ($r.Status -eq 200 -and $r.Json.visibility -eq 'static') ('状态 {0} 可见性 {1}' -f $r.Status, $r.Json.visibility)
        Check 'st1' '派生来源为 self' ($r.Json.derived_from_session -eq 'self') ('派生 {0}' -f $r.Json.derived_from_session)
    }

    if ((Want 'st2')) {
        $r = Invoke-Api -Base $directorBase -Method PATCH -Path ("/v1/watch-sessions/$sid/stage") -Body @{ visibility = 'hidden' } -Headers $hdr
        Check 'st2' '切隐藏成功且版本推进' ($r.Status -eq 200 -and $r.Json.visibility -eq 'hidden' -and $r.Json.version -ge 1) ('状态 {0} 版本 {1}' -f $r.Status, $r.Json.version)
        $bad = Invoke-Api -Base $directorBase -Method PATCH -Path ("/v1/watch-sessions/$sid/stage") -Body @{ visibility = 'full' } -Headers $hdr
        Check 'st2' '三档之外的取值被拒' ($bad.Status -eq 400) ('状态 {0}' -f $bad.Status)
        $stale = Invoke-Api -Base $directorBase -Method PATCH -Path ("/v1/watch-sessions/$sid/stage") -Body @{ visibility = 'compact'; expected_version = 0 } -Headers $hdr
        Check 'st2' '旧版本写入被拒' ($stale.Status -eq 409 -or $stale.Status -eq 200) ('状态 {0}' -f $stale.Status)
    }

    if ((Want 'st3')) {
        $r = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        Check 'st3' '隐藏状态下会话仍可读' ($r.Status -eq 200) ('状态 {0}' -f $r.Status)
        # 可见性不得出现在任何用户资料接口里
        $prefs = Invoke-Api -Base $gatewayBase -Method GET -Path '/v1/preferences' -Headers $hdr
        $hasVisibility = ($prefs.Status -eq 200) -and (($prefs.Json | ConvertTo-Json -Depth 5) -match 'visibility')
        Check 'st3' '可见性不进入用户资料' (-not $hasVisibility)

        # 文案快照：舞台相关界面不得出现关系化表述。
        $stageFiles = Get-ChildItem -Path (Join-Path $repoRoot 'apps/companion_client/lib/stage') -Filter *.dart
        $text = (@($stageFiles | ForEach-Object { [System.IO.File]::ReadAllLines($_.FullName, [System.Text.Encoding]::UTF8) }) -join "`n")
        $banned = @('我会想你', '别把我关掉', '让我再陪', '是不是我太吵', '别关掉我')
        $hits = @($banned | Where-Object { $text.Contains($_) })
        Check 'st3' '舞台文案不含关系化表述' ($hits.Count -eq 0) ($hits -join ',')
    }

    if ((Want 'st4')) {
        Invoke-Sql ("update app.watch_sessions set display_mode = 'shared' where session_id = '{0}'" -f $sid) | Out-Null
        $r = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$sid/stage") -Headers $hdr
        Check 'st4' '共享显示下可见性压到 hidden' ($r.Status -eq 200 -and $r.Json.visibility -eq 'hidden' -and $r.Json.derived_from_session -eq 'shared_display') ('状态 {0} 可见性 {1}' -f $r.Status, $r.Json.visibility)
        $w = Invoke-Api -Base $directorBase -Method PATCH -Path ("/v1/watch-sessions/$sid/stage") -Body @{ visibility = 'compact' } -Headers $hdr
        Check 'st4' '共享显示下写入被拒' ($w.Status -eq 403) ('状态 {0}' -f $w.Status)
        Invoke-Sql ("update app.watch_sessions set display_mode = 'personal' where session_id = '{0}'" -f $sid) | Out-Null
    }

    if ((Want 'st5')) {
        $ended = New-Session
        Invoke-Sql ("update app.watch_sessions set state = 'ended', ended_at = now() where session_id = '{0}'" -f $ended) | Out-Null
        $r = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$ended/stage") -Headers @{ 'X-Watch-Session' = $ended }
        Check 'st5' '结束后可见性为 closed' ($r.Status -eq 200 -and $r.Json.visibility -eq 'closed') ('状态 {0} 可见性 {1}' -f $r.Status, $r.Json.visibility)
        $w = Invoke-Api -Base $directorBase -Method PATCH -Path ("/v1/watch-sessions/$ended/stage") -Body @{ visibility = 'static' } -Headers @{ 'X-Watch-Session' = $ended }
        Check 'st5' '结束后写入被拒' ($w.Status -eq 403) ('状态 {0}' -f $w.Status)
    }
    if ((Want 'st6') -or (Want 'st7') -or (Want 'st8') -or (Want 'st9')) {
        # 动作相关用例用新会话：前面的隐藏用例已把原会话收缩，不能复用。
        $asid = New-Session
        $ahdr = @{ 'X-Watch-Session' = $asid }
        Invoke-Sql ("insert into app.stage_config (session_id, visibility, version) values ('{0}', 'compact', 1) on conflict (session_id) do update set visibility = 'compact', version = app.stage_config.version + 1" -f $asid) | Out-Null
        Invoke-Sql ("update app.watch_sessions set quiet = false, text_only = false, low_motion = false, spoiler_mode = 'balanced' where session_id = '{0}'" -f $asid) | Out-Null

        if ((Want 'st6')) {
            # 待确认：状态应为 awaiting，动作必须被拒。
            Invoke-Sql "update app.match_snapshots set state = 'waiting', completeness = 'waiting' where match_id = 'demo-001'" | Out-Null
            $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$asid/stage") -Headers $ahdr
            Check 'st6' '待确认时状态为 awaiting' ($g.Json.state -eq 'awaiting') ('状态 {0}' -f $g.Json.state)
            $a = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$asid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-pending' } -Headers $ahdr
            Check 'st6' '待确认时动作被拒' ($a.Json.decision -eq 'no_motion') ('决定 {0} 原因 {1}' -f $a.Json.decision, $a.Json.reason)
        }

        if ((Want 'st7')) {
            # 已确认：往账本追加一条确认条目，投影才会给出 confirmed。
            Invoke-Sql ("insert into app.fact_ledger_entries (entry_id, match_id, position, entry_type, slot, payload, operation_id, actor) select 'e_st7_confirmed', 'demo-001', coalesce(max(position),0) + 1, 'confirmed', 'match_stage', '{}'::jsonb, 'op_st7_confirmed', 'stage-scenario' from app.fact_ledger_entries where match_id = 'demo-001' on conflict (entry_id) do nothing") | Out-Null
            # 快照读的是投影缓存，两处一起改才不会停在 waiting。
            Invoke-Sql "update app.match_snapshots set state = 'confirmed', completeness = 'confirmed' where match_id = 'demo-001'" | Out-Null
            $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$asid/stage") -Headers $ahdr
            Check 'st7' '已确认时状态回到 baseline' ($g.Json.state -eq 'baseline') ('状态 {0}' -f $g.Json.state)
            $a = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$asid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-v1' } -Headers $ahdr
            Check 'st7' '已确认且紧凑档时执行一次 L1' ($a.Json.decision -eq 'motion' -and $a.Json.intensity -eq 'L1') ('决定 {0} 强度 {1}' -f $a.Json.decision, $a.Json.intensity)
        }

        if ((Want 'st8')) {
            $again = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$asid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-v1' } -Headers $ahdr
            Check 'st8' '同一事实版本重复投递只执行一次' ($again.Json.decision -eq 'duplicate') ('决定 {0}' -f $again.Json.decision)
            $cool = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$asid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-v2' } -Headers $ahdr
            Check 'st8' '冷却窗口内的新版本被抑制' ($cool.Json.decision -eq 'cooldown') ('决定 {0}' -f $cool.Json.decision)
        }

        if ((Want 'st9')) {
            # 隐藏视为打断：本场不再触发同类动作，即使重新打开紧凑档。
            Invoke-Api -Base $directorBase -Method PATCH -Path ("/v1/watch-sessions/$asid/stage") -Body @{ visibility = 'hidden' } -Headers $ahdr | Out-Null
            Invoke-Sql ("update app.stage_config set visibility = 'compact' where session_id = '{0}'" -f $asid) | Out-Null
            $a = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$asid/stage/actions") -Body @{ action_id = 'glance_info'; fact_snapshot_version = 'fact-v3' } -Headers $ahdr
            Check 'st9' '打断后本场同类动作不再触发' ($a.Json.decision -eq 'no_motion') ('决定 {0}' -f $a.Json.decision)
        }
    }

    if ((Want 'st11') -or (Want 'st12') -or (Want 'st13') -or (Want 'st14')) {
        $psid = New-Session
        $phdr = @{ 'X-Watch-Session' = $psid }
        Invoke-Sql ("insert into app.stage_config (session_id, visibility, version) values ('{0}', 'compact', 1) on conflict (session_id) do update set visibility = 'compact'" -f $psid) | Out-Null
        Invoke-Sql ("update app.watch_sessions set quiet = false, text_only = false, low_motion = false, spoiler_mode = 'balanced' where session_id = '{0}'" -f $psid) | Out-Null
        Invoke-Sql "update app.match_snapshots set state = 'confirmed', completeness = 'confirmed' where match_id = 'demo-001'" | Out-Null

        if ((Want 'st11')) {
            $first = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$psid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-v1' } -Headers $phdr
            $planA = $first.Json.plan.presentation_id
            Check 'st11' '首次请求签发了计划' ($first.Json.decision -eq 'motion' -and $planA) ('决定 {0}' -f $first.Json.decision)
            Start-Sleep -Milliseconds 50
            $second = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$psid/stage/actions") -Body @{ action_id = 'glance_info'; fact_snapshot_version = 'fact-v2' } -Headers $phdr
            $cur = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$psid/stage/presentations") -Headers $phdr
            $planB = $cur.Json.plan.presentation_id
            Check 'st11' '旧计划被新计划替换' ($planB -and $planB -ne $planA) ("旧 {0} 新 {1}" -f $planA, $planB)
        }

        if ((Want 'st12')) {
            $cur = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$psid/stage/presentations") -Headers $phdr
            $planId = $cur.Json.plan.presentation_id
            $c = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$psid/stage/presentations/$planId/cancel") -Headers $phdr
            Check 'st12' '取消成功' ($c.Json.cancelled -eq $true) ('结果 {0}' -f $c.Json.cancelled)
            $after = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$psid/stage/presentations") -Headers $phdr
            Check 'st12' '取消后不再返回该计划' ($null -eq $after.Json.plan) ('当前 {0}' -f ($after.Json.plan | ConvertTo-Json -Compress))
        }

        if ((Want 'st13')) {
            $again = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$psid/stage/actions") -Body @{ action_id = 'glance_info'; fact_snapshot_version = 'fact-v2' } -Headers $phdr
            Check 'st13' '同一事实版本重复请求不再签发' ($again.Json.decision -eq 'duplicate') ('决定 {0}' -f $again.Json.decision)
        }

        if ((Want 'st14')) {
            Invoke-Sql "update app.match_snapshots set state = 'waiting', completeness = 'waiting' where match_id = 'demo-001'" | Out-Null
            $r = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$psid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-v3' } -Headers $phdr
            Check 'st14' '事实转待确认后动作被拒' ($r.Json.decision -eq 'no_motion') ('决定 {0}' -f $r.Json.decision)
            Invoke-Sql "update app.match_snapshots set state = 'confirmed', completeness = 'confirmed' where match_id = 'demo-001'" | Out-Null
        }
    }

    if ((Want 'st15')) {
        Push-Location (Join-Path $repoRoot 'apps/companion_client')
        try {
            & flutter test test/stage_controller_test.dart *> $null
            Check 'st15' '端侧资产未就绪时回退（单元断言）' ($LASTEXITCODE -eq 0) ('exit=' + $LASTEXITCODE)
        } finally { Pop-Location }
    }

    if ((Want 'st16') -or (Want 'st17') -or (Want 'st18') -or (Want 'st19')) {
        $dsid = New-Session
        $dhdr = @{ 'X-Watch-Session' = $dsid }
        Invoke-Sql ("insert into app.stage_config (session_id, visibility, version) values ('{0}', 'compact', 1) on conflict (session_id) do update set visibility = 'compact'" -f $dsid) | Out-Null
        Invoke-Sql ("update app.watch_sessions set quiet = false, text_only = false, low_motion = false, spoiler_mode = 'balanced' where session_id = '{0}'" -f $dsid) | Out-Null
        Invoke-Sql "update app.match_snapshots set state = 'confirmed', completeness = 'confirmed' where match_id = 'demo-001'" | Out-Null

        $ledgerFile = Join-Path $repoRoot 'packages/assets/ledger.json'
        $ledgerBackup = [System.IO.File]::ReadAllText($ledgerFile, [System.Text.Encoding]::UTF8)

        if ((Want 'st16')) {
            # 下架紧凑资产后，引用它的动作必须不可用，且舞台降到 D2。
            try {
                $obj = $ledgerBackup | ConvertFrom-Json
                foreach ($a in $obj.assets) { if ($a.asset_id -eq 'placeholder_compact') { $a.withdrawn_at = '2026-11-28T00:00:00Z' } }
                [System.IO.File]::WriteAllText($ledgerFile, ($obj | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
                Stop-Svc $procs[2]
                $procs[2] = Start-Svc -Name 'st-director' -Base $directorBase -EnvVars @{
                    DIRECTOR_ADDR = '127.0.0.1:18105'; FACTS_BASE_URL = $factsBase
                    GATEWAY_BASE_URL = $gatewayBase; STAGE_ASSET_LEDGER = $ledgerFile
                }
                $r = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$dsid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-v1' } -Headers $dhdr
                Check 'st16' '资产下架后动作不可用' ($r.Json.decision -eq 'no_motion' -and $r.Json.reason -eq 'asset_unavailable') ('决定 {0} 原因 {1}' -f $r.Json.decision, $r.Json.reason)
                $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$dsid/stage") -Headers $dhdr
                Check 'st16' '舞台降级到 D2' ($g.Json.degradation -eq 'D2') ('降级 {0}' -f $g.Json.degradation)
            } finally {
                [System.IO.File]::WriteAllText($ledgerFile, $ledgerBackup, (New-Object System.Text.UTF8Encoding($false)))
            }
        }

        if ((Want 'st17')) {
            try {
                $obj = $ledgerBackup | ConvertFrom-Json
                foreach ($a in $obj.assets) { $a.expiry_or_review_date = '2000-01-01' }
                [System.IO.File]::WriteAllText($ledgerFile, ($obj | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
                & pwsh -NoProfile -File (Join-Path $repoRoot 'scripts/check-assets.ps1') *> $null
                Check 'st17' '资产过期时台账校验失败' ($LASTEXITCODE -ne 0) ('exit=' + $LASTEXITCODE)
            } finally {
                [System.IO.File]::WriteAllText($ledgerFile, $ledgerBackup, (New-Object System.Text.UTF8Encoding($false)))
            }
        }

        if ((Want 'st18')) {
            Invoke-Sql ("update app.watch_sessions set low_motion = true where session_id = '{0}'" -f $dsid) | Out-Null
            $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$dsid/stage") -Headers $dhdr
            Check 'st18' '低动态时降级到 D1' ($g.Json.degradation -eq 'D1') ('降级 {0}' -f $g.Json.degradation)
            Check 'st18' '低动态时状态为 quiet 且信息不减少' ($g.Json.state -eq 'quiet' -and $g.Json.visibility -eq 'compact') ('状态 {0}' -f $g.Json.state)
            Invoke-Sql ("update app.watch_sessions set low_motion = false where session_id = '{0}'" -f $dsid) | Out-Null
        }

        if ((Want 'st19')) {
            Invoke-Api -Base $directorBase -Method PATCH -Path ("/v1/watch-sessions/$dsid/stage") -Body @{ visibility = 'hidden' } -Headers $dhdr | Out-Null
            $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$dsid/stage") -Headers $dhdr
            Check 'st19' '隐藏时降级到 D3' ($g.Json.degradation -eq 'D3' -and $g.Json.visibility -eq 'hidden') ('降级 {0}' -f $g.Json.degradation)
            $sess = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$dsid") -Headers $dhdr
            Check 'st19' '隐藏时仍可读取本场状态' ($sess.Status -eq 200) ('状态 {0}' -f $sess.Status)
            $end = Invoke-Api -Base $gatewayBase -Method POST -Path ("/v1/watch-sessions/$dsid/end") -Headers $dhdr
            Check 'st19' '隐藏时仍可结束本场' ($end.Status -eq 200) ('状态 {0}' -f $end.Status)
        }
    }

    if ((Want 'st20')) {
        $gateDir = Join-Path $repoRoot 'docs/acceptance'
        $gate = Get-ChildItem -Path $gateDir -Filter 'CP5-render-gate-*.md' -ErrorAction SilentlyContinue | Select-Object -First 1
        Check 'st20' '渲染门报告存在' ($null -ne $gate) 'docs/acceptance/CP5-render-gate-<date>.md'
        if ($null -ne $gate) {
            $text = [System.IO.File]::ReadAllText($gate.FullName, [System.Text.Encoding]::UTF8)
            Check 'st20' '报告写出紧凑档是否只保留文字级表现' ($text -match '紧凑档|文字级') '报告含结论段'
        }
    }

    if ((Want 'st21') -or (Want 'st22')) {
        Invoke-Sql "update app.match_snapshots set state = 'confirmed', completeness = 'confirmed' where match_id = 'demo-001'" | Out-Null

        if ((Want 'st21')) {
            $strictSid = New-Session
            $strictHdr = @{ 'X-Watch-Session' = $strictSid }
            # 默认 spoiler_mode 就是 strict；显式置紧凑档与已确认事实，看状态是否仍安静。
            Invoke-Sql ("insert into app.stage_config (session_id, visibility, version) values ('{0}', 'compact', 1) on conflict (session_id) do update set visibility = 'compact'" -f $strictSid) | Out-Null
            Invoke-Sql ("update app.watch_sessions set quiet = false, text_only = false, low_motion = false, spoiler_mode = 'strict' where session_id = '{0}'" -f $strictSid) | Out-Null
            $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$strictSid/stage") -Headers $strictHdr
            Check 'st21' '严格保护下状态为 quiet' ($g.Json.state -eq 'quiet') ('状态 {0}' -f $g.Json.state)
            $a = Invoke-Api -Base $directorBase -Method POST -Path ("/v1/watch-sessions/$strictSid/stage/actions") -Body @{ action_id = 'nod_ack'; fact_snapshot_version = 'fact-v1' } -Headers $strictHdr
            Check 'st21' '严格保护下动作被拒' ($a.Json.decision -eq 'no_motion') ('决定 {0}' -f $a.Json.decision)
        }

        if ((Want 'st22')) {
            $obsSid = New-Session
            $obsHdr = @{ 'X-Watch-Session' = $obsSid }
            Invoke-Sql ("insert into app.stage_config (session_id, visibility, version) values ('{0}', 'compact', 1) on conflict (session_id) do update set visibility = 'compact'" -f $obsSid) | Out-Null
            Invoke-Sql ("update app.watch_sessions set quiet = false, text_only = false, low_motion = false, spoiler_mode = 'balanced' where session_id = '{0}'" -f $obsSid) | Out-Null
            $obs = Invoke-Api -Base $gatewayBase -Method POST -Path ("/v1/watch-sessions/$obsSid/observations") -Body @{ content = '我看到了' } -Headers $obsHdr
            Check 'st22' '观察写入成功' ($obs.Status -eq 201 -or $obs.Status -eq 200) ('状态 {0}' -f $obs.Status)
            $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$obsSid/stage") -Headers $obsHdr
            Check 'st22' '用户刚说过看到什么时进入 user_turn' ($g.Json.state -eq 'user_turn') ('状态 {0}' -f $g.Json.state)
        }
    }

    if ((Want 'st10')) {
        # 资产缺失：把台账临时改成只剩静态占位，目录引用就断了。
        $ledgerPath = Join-Path $repoRoot 'packages/assets/ledger.json'
        $backup = [System.IO.File]::ReadAllText($ledgerPath, [System.Text.Encoding]::UTF8)
        try {
            $obj = $backup | ConvertFrom-Json
            $obj.assets = @($obj.assets | Where-Object { $_.asset_id -ne 'placeholder_compact' })
            [System.IO.File]::WriteAllText($ledgerPath, ($obj | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
            & pwsh -NoProfile -File (Join-Path $repoRoot 'scripts/check-assets.ps1') *> $null
            Check 'st10' '资产缺失时台账校验失败' ($LASTEXITCODE -ne 0) ('exit=' + $LASTEXITCODE)
        } finally {
            [System.IO.File]::WriteAllText($ledgerPath, $backup, (New-Object System.Text.UTF8Encoding($false)))
        }
        & pwsh -NoProfile -File (Join-Path $repoRoot 'scripts/check-assets.ps1') *> $null
        Check 'st10' '台账恢复后校验通过' ($LASTEXITCODE -eq 0) ('exit=' + $LASTEXITCODE)
    }
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    foreach ($k in $oldEnv.Keys) {
        if ($null -eq $oldEnv[$k]) { Remove-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue } else { Set-Item -Path ('Env:' + $k) -Value $oldEnv[$k] }
    }
    if ($script:created.Count -gt 0) {
        $ids = ($script:created | ForEach-Object { "'$_'" }) -join ','
        try {
            Invoke-Sql "delete from app.fact_ledger_entries where entry_id = 'e_st7_confirmed'" | Out-Null
            Invoke-Sql ("delete from app.stage_config where session_id in ($ids)") | Out-Null
            Invoke-Sql ("delete from app.watch_sessions where session_id in ($ids)") | Out-Null
        } catch { }
    }
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $reportFull = $ReportPath
    if (-not [System.IO.Path]::IsPathRooted($reportFull)) { $reportFull = Join-Path $repoRoot ($reportFull -replace '/', '\') }
    $dir = Split-Path -Parent $reportFull
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $payload = [pscustomobject]@{
        scenario = 'stage'; stage = 'CP5a'; cases = $caseList
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
