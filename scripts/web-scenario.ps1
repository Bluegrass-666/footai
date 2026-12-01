#Requires -Version 7.0
<#
.SYNOPSIS
    CP6 场景验收：呈现模式派生（w1–w5）与快照版本收敛（w6–w10）。

.DESCRIPTION
    验证 53 号施工设计 CP6a / CP6b 任务卡：
      w1 进房三秒内可读到会话与控制（widget 断言 + 接口时延）
      w2 四种模式派生的控制字段正确，不改事实快照，且不产生权限 / 音频调用
      w3 切模式失败回滚：版本冲突不改字段，确定性单测覆盖回滚分支
      w4 防剧透切到 strict 后舞台状态为 quiet
      w5 200% 字号、360×640 下四模式与三件控制仍可见（widget 断言）
      w6 读不到快照时说明"暂不可确认"，不给 0:0
      w7 连续读取版本相同（读无副作用），迟到旧回执不覆盖新内容
      w8 更正到达只给一次最小说明，且房间页可关掉
      w9 版本跳号回到"正在同步"并重取
      w10 轮询失败保留最后确认与时间，快照自带可解析的 updated_at
      w11 关掉舞台、舞台资源不可用时，六项核心任务仍可用
      w12 未点"开启声音"时不出声、也不探测播放能力
      w13 麦克风不支持时点一次就说明，不反复请求
      w14 连续失败三次进 D2，且 D2 下不允许自动声音
      w15 能力探测四态各有可行动文案
      w21 首次进入、不开任何许可时五项同屏：事实、保护、静音、结束在首屏，文字入口同页可用（59 号 SC1）

    脚本自己启动 gateway（18110）、facts（18111）、director（18115），
    只使用演示场次 demo-001；结束时停止本脚本启动的服务。

.PARAMETER Case
    w1..w15、逗号分隔的多个用例，或 all（默认 all）。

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
$clientDir = Join-Path $repoRoot 'apps/companion_client'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gatewayBase = 'http://127.0.0.1:18110'
$factsBase = 'http://127.0.0.1:18111'
$directorBase = 'http://127.0.0.1:18115'

$validCases = @('w1', 'w2', 'w3', 'w4', 'w5', 'w6', 'w7', 'w8', 'w9', 'w10', 'w11', 'w12', 'w13', 'w14', 'w15', 'w21')
$caseList = if ($Case -eq 'all') { $validCases } else { @($Case -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }) }
foreach ($c in $caseList) {
    if ($validCases -notcontains $c) { Write-Host ("[FAIL] 未知用例 {0}" -f $c) -ForegroundColor Red; exit 2 }
}
function Want([string]$c) { return $caseList -contains $c }

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2 }
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 flutter 命令' -ForegroundColor Red; exit 2 }

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'web-facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'web-director'; pkg = './services/director/cmd/director' })) {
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

function Test-Flutter {
    param([string]$Pattern, [string[]]$Files)
    Push-Location $clientDir
    try {
        $flutterArgs = @('test', '--plain-name', $Pattern) + $Files
        & flutter @flutterArgs *> $null
        return ($LASTEXITCODE -eq 0)
    } finally { Pop-Location }
}

$script:created = New-Object System.Collections.ArrayList
$oldEnv = @{}
foreach ($k in @('GATEWAY_ADDR', 'FACTS_ADDR', 'DIRECTOR_ADDR', 'FACTS_BASE_URL', 'GATEWAY_BASE_URL')) {
    $oldEnv[$k] = (Get-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue).Value
}
$procs = @()
try {
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18110' }
    $procs += Start-Svc -Name 'web-facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18111' }
    $procs += Start-Svc -Name 'web-director' -Base $directorBase -EnvVars @{
        DIRECTOR_ADDR = '127.0.0.1:18115'; FACTS_BASE_URL = $factsBase; GATEWAY_BASE_URL = $gatewayBase
    }

    $r = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/watch-sessions' -Body @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if (-not $sid) { throw ('创建演示会话失败：状态 {0}' -f $r.Status) }
    [void]$script:created.Add($sid)
    $hdr = @{ 'X-Watch-Session' = $sid }
    $s = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr

    if (Want 'w1') {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $read = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        $sw.Stop()
        Check 'w1' '进房会话可读且在 3 秒内' ($read.Status -eq 200 -and $sw.ElapsedMilliseconds -lt 3000) ('状态 {0} 耗时 {1}ms' -f $read.Status, $sw.ElapsedMilliseconds)
        Check 'w1' '会话返回控制版本与防剧透档位' ($null -ne $s.Json.control_version -and -not [string]::IsNullOrWhiteSpace($s.Json.spoiler_mode)) ('档位 {0}' -f $s.Json.spoiler_mode)
        Check 'w1' '进房第一帧就有模式与三件控制（widget 断言）' (Test-Flutter -Pattern '房间页：3 秒内可读到比赛、模式与结束入口' -Files @('test/widget_test.dart')) '见 widget_test.dart'
    }

    if (Want 'w2') {
        $before = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        $modes = @(
            @{ name = 'text_first'; quiet = $true; lowMotion = $true },
            @{ name = 'quiet'; quiet = $true; lowMotion = $null },
            @{ name = 'compact'; quiet = $false; lowMotion = $false },
            @{ name = 'stage'; quiet = $false; lowMotion = $false }
        )
        foreach ($m in $modes) {
            $body = @{ quiet = $m.quiet }
            if ($null -ne $m.lowMotion) { $body['low_motion'] = $m.lowMotion }
            $body['expected_version'] = $s.Json.control_version
            $p = Invoke-Api -Base $gatewayBase -Method PATCH -Path ("/v1/watch-sessions/$sid/controls") -Body $body -Headers $hdr
            if ($p.Status -ne 200) {
                Check 'w2' ("模式 {0} 写入成功" -f $m.name) $false ('状态 {0}' -f $p.Status)
                continue
            }
            $s = $p
            $quietOk = ([bool]$p.Json.quiet -eq $m.quiet)
            $motionOk = if ($null -eq $m.lowMotion) { $true } else { ([bool]$p.Json.low_motion -eq $m.lowMotion) }
            Check 'w2' ("模式 {0} 派生字段正确" -f $m.name) ($quietOk -and $motionOk) ('quiet={0} low_motion={1}' -f $p.Json.quiet, $p.Json.low_motion)
        }
        $after = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        Check 'w2' '切模式不改事实快照版本' ($before.Json.version -eq $after.Json.version) ('{0} -> {1}' -f $before.Json.version, $after.Json.version)
        Check 'w2' '切模式只有控制与舞台两个出口（无权限 / 音频调用）' (Test-Flutter -Pattern '只有控制与舞台两个出口' -Files @('test/mode_switch_test.dart')) '见 mode_switch_test.dart'
    }

    if (Want 'w3') {
        $cur = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        $conflict = Invoke-Api -Base $gatewayBase -Method PATCH -Path ("/v1/watch-sessions/$sid/controls") -Body @{ quiet = $true; expected_version = 999 } -Headers $hdr
        Check 'w3' '旧版本写入返回 409' ($conflict.Status -eq 409) ('状态 {0}' -f $conflict.Status)
        $after = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        Check 'w3' '冲突后会话字段未被改动' (($after.Json.quiet -eq $cur.Json.quiet) -and ($after.Json.control_version -eq $cur.Json.control_version)) ('版本 {0}' -f $after.Json.control_version)
        Check 'w3' '失败回滚到原模式与舞台（确定性单测）' (Test-Flutter -Pattern '回滚' -Files @('test/mode_switch_test.dart')) '见 mode_switch_test.dart'
    }

    if (Want 'w4') {
        $fresh = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        $p = Invoke-Api -Base $gatewayBase -Method PATCH -Path ("/v1/watch-sessions/$sid/controls") -Body @{ spoiler_mode = 'strict'; expected_version = $fresh.Json.control_version } -Headers $hdr
        Check 'w4' '防剧透切到 strict' ($p.Status -eq 200 -and $p.Json.spoiler_mode -eq 'strict') ('状态 {0} 档位 {1}' -f $p.Status, $p.Json.spoiler_mode)
        $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$sid/stage") -Headers $hdr
        Check 'w4' '严格保护下舞台状态为 quiet' ($g.Status -eq 200 -and $g.Json.state -eq 'quiet') ('状态 {0}' -f $g.Json.state)
    }

    if (Want 'w5') {
        Check 'w5' '360×640、200% 字号下四模式与三件控制仍可见' (Test-Flutter -Pattern '200% 字号' -Files @('test/match_room_test.dart')) '见 match_room_test.dart'
    }

    if (Want 'w6') {
        $missing = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/no-such-match/snapshot'
        Check 'w6' '未知场次返回 404 而不是默认比分' ($missing.Status -eq 404) ('状态 {0}' -f $missing.Status)
        Check 'w6' '读不到快照时界面说暂不可确认且不给 0:0（widget 断言）' (Test-Flutter -Pattern 'w6 读不到快照' -Files @('test/room_connection_test.dart')) '见 room_connection_test.dart'
    }

    if (Want 'w7') {
        $first = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        $second = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        Check 'w7' '连续读取版本相同（读无副作用）' ($first.Status -eq 200 -and $second.Status -eq 200 -and $first.Json.version -eq $second.Json.version) ('{0} vs {1}' -f $first.Json.version, $second.Json.version)
        Check 'w7' '版本文本为正整数' ([int]$first.Json.version -ge 1) ('version={0}' -f $first.Json.version)
        Check 'w7' '迟到的旧回执不覆盖新内容（确定性单测）' (Test-Flutter -Pattern '迟到的旧版本被丢弃' -Files @('test/snapshot_store_test.dart')) '见 snapshot_store_test.dart'
        Check 'w7' '版本推进后页面更新且不闪回（确定性单测）' (Test-Flutter -Pattern '更高版本被采用' -Files @('test/snapshot_store_test.dart')) '见 snapshot_store_test.dart'
    }

    if (Want 'w8') {
        Check 'w8' '更正只给一次最小说明、首读不提示（确定性单测）' (Test-Flutter -Pattern '更正说明' -Files @('test/snapshot_store_test.dart')) '见 snapshot_store_test.dart'
        Check 'w8' '房间页出现更正说明且可关掉（widget 断言）' (Test-Flutter -Pattern 'w8 更正到达' -Files @('test/room_connection_test.dart')) '见 room_connection_test.dart'
    }

    if (Want 'w9') {
        Check 'w9' '跳号回到正在同步并重取、不猜中间值（确定性单测）' (Test-Flutter -Pattern '跳号' -Files @('test/snapshot_store_test.dart')) '见 snapshot_store_test.dart'
    }

    if (Want 'w11') {
        Check 'w11' '会话仍返回语音能力开关（决定入口是否出现）' (-not [string]::IsNullOrWhiteSpace([string]$s.Json.voice_capability)) ('voice_capability={0}' -f $s.Json.voice_capability)
        Check 'w11' '关掉舞台后六项核心任务仍可用（widget 断言）' (Test-Flutter -Pattern 'w11 关闭舞台后六项核心任务仍在' -Files @('test/room_capability_test.dart')) '见 room_capability_test.dart'
        Check 'w11' '舞台资源不可用时选动态呈现也不显示角色（widget 断言）' (Test-Flutter -Pattern 'w11 舞台资源不可用' -Files @('test/room_capability_test.dart')) '见 room_capability_test.dart'
    }

    if (Want 'w12') {
        Check 'w12' '未点"开启声音"时不出声也不探测（widget 断言）' (Test-Flutter -Pattern 'w12 未点' -Files @('test/room_capability_test.dart')) '见 room_capability_test.dart'
    }

    if (Want 'w13') {
        Check 'w13' '麦克风不支持时点一次就说明、不反复请求（widget 断言）' (Test-Flutter -Pattern 'w13 麦克风不支持' -Files @('test/room_capability_test.dart')) '见 room_capability_test.dart'
        Check 'w13' '拒绝许可映射到"需用户动作"而非永久不支持（确定性单测）' (Test-Flutter -Pattern '失败码映射' -Files @('test/capability_probe_test.dart')) '见 capability_probe_test.dart'
    }

    if (Want 'w14') {
        Check 'w14' '连续失败三次进 D2 且模式收敛（widget 断言）' (Test-Flutter -Pattern 'w14 降级后' -Files @('test/room_capability_test.dart')) '见 room_capability_test.dart'
        Check 'w14' 'D2 及以下不允许自动声音（确定性单测）' (Test-Flutter -Pattern 'D0/D1 允许舞台与语音' -Files @('test/client_degradation_test.dart')) '见 client_degradation_test.dart'
    }

    if (Want 'w15') {
        Check 'w15' '声音能力不支持时说明原因且入口不可点（widget 断言）' (Test-Flutter -Pattern 'w15 声音能力不支持' -Files @('test/room_capability_test.dart')) '见 room_capability_test.dart'
        Check 'w15' '四态各有可行动文案（确定性单测）' (Test-Flutter -Pattern '四态文案' -Files @('test/capability_probe_test.dart')) '见 capability_probe_test.dart'
    }

    if (Want 'w21') {
        # SC1（59 号）：首次进入、不开任何许可。编号从 w21 起，避开 CP6d 的证据编号 w16–w20。
        $snap = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        Check 'w21' '首次进入即可读到事实快照，不需要任何许可' ($snap.Status -eq 200 -and -not [string]::IsNullOrWhiteSpace([string]$snap.Json.state)) ('状态 {0} 快照 {1}' -f $snap.Status, $snap.Json.state)
        Check 'w21' '会话同时返回防剧透档位、控制版本与仅文字状态' ($null -ne $s.Json.control_version -and -not [string]::IsNullOrWhiteSpace([string]$s.Json.spoiler_mode) -and $null -ne $s.Json.text_only) ('档位 {0} 版本 {1} 仅文字 {2}' -f $s.Json.spoiler_mode, $s.Json.control_version, $s.Json.text_only)
        Check 'w21' '五项同屏：事实、保护、静音、结束在首屏，文字入口同页可用（widget 断言）' (Test-Flutter -Pattern 'SC1 五项同屏' -Files @('test/room_first_screen_test.dart')) '见 room_first_screen_test.dart'
    }

    if (Want 'w10') {
        $snap = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        $stampOk = $false
        try {
            if ($null -ne $snap.Json.updated_at) {
                [void][datetimeoffset]::Parse([string]$snap.Json.updated_at, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                $stampOk = $true
            }
        } catch { $stampOk = $false }
        Check 'w10' '快照带可解析的 updated_at（"最后确认 · 时间"的来源）' ($snap.Status -eq 200 -and $stampOk) ('updated_at={0}' -f $snap.Json.updated_at)
        Check 'w10' '轮询失败保留最后确认并带时间与重试（widget 断言）' (Test-Flutter -Pattern 'w10 轮询失败' -Files @('test/room_connection_test.dart')) '见 room_connection_test.dart'
        Check 'w10' '断网时保留最后确认不冒充实时（确定性单测）' (Test-Flutter -Pattern '读到过之后失败是最后确认' -Files @('test/snapshot_store_test.dart')) '见 snapshot_store_test.dart'
    }
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    foreach ($k in $oldEnv.Keys) {
        if ($null -eq $oldEnv[$k]) { Remove-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue } else { Set-Item -Path ('Env:' + $k) -Value $oldEnv[$k] }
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
        scenario = 'web'; stage = $(if ($caseList -contains 'w11') { 'CP6c' } elseif ($caseList -contains 'w6') { 'CP6b' } else { 'CP6a' }); cases = $caseList
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
