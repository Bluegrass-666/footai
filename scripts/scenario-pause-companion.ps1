#Requires -Version 7.0
<#
.SYNOPSIS
    SP3 场景：声音暂停时陪看回合只走文字，不生成语音。

.DESCRIPTION
    companion-on   未暂停：回合策略为 voice_optional，事件里有 audio.ready
    companion-off  暂停 voice 后：新回合策略为 text_only，有 reply.ready，无 audio.ready

    自己启动 gateway(18380)、facts(18381)、companion(18382) 与 TTS 桩(18387)，
    只使用 demo fixture 场次与临时会话。proactive 暂停没有可测行为，不在本场景
    （见 design §6.2 与 docs/acceptance/SP3 未证明项）。
#>
[CmdletBinding()]
param([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

Initialize-ScheduleScenario
Clear-FixtureDependents
Reset-FixtureData
Build-Facts

$fixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $fixture
Check '赛程 fixture 就绪' ($code -eq 0) ('exit=' + $code)
$matchId = Get-MatchID 'match-demo-001'
if ([string]::IsNullOrWhiteSpace($matchId)) { Check '演练场次存在' $false; exit 1 }

$null = New-OperatorRoster $matchId

$sessionId = 'ws_sp_companion_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$gatewayBase = 'http://127.0.0.1:18380'
$factsBase = 'http://127.0.0.1:18381'
$companionBase = 'http://127.0.0.1:18382'
$ttsBase = 'http://127.0.0.1:18387'

New-Item -ItemType Directory -Force -Path $script:BinRoot | Out-Null
Push-Location $script:RepoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'companion'; pkg = './services/companion/cmd/companion' },
            @{ name = 'tts'; pkg = './services/tts/cmd/tts' })) {
        & go build -o (Join-Path $script:BinRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { throw ('构建 {0} 失败' -f $svc.name) }
    }
} finally { Pop-Location }

function Wait-Healthy {
    param([string]$Base, [string]$Name)
    for ($i = 0; $i -lt 80; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($Base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return }
        } catch { }
    }
    throw ("{0} 未在 20 秒内就绪" -f $Name)
}

function Start-Svc {
    param([string]$Name, [hashtable]$EnvVars, [string]$Base)
    foreach ($k in $EnvVars.Keys) { Set-Item -Path ('Env:' + $k) -Value $EnvVars[$k] }
    $p = Start-Process -FilePath (Join-Path $script:BinRoot ($Name + '.exe')) -PassThru -WindowStyle Hidden
    Wait-Healthy -Base $Base -Name $Name
    return $p
}

function Stop-Svc { param($Proc) if ($null -ne $Proc -and -not $Proc.HasExited) { Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 300 } }

function Open-Turn {
    param([string]$Text)
    $r = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
        -Body ([ordered]@{ session_id = $sessionId; origin = 'user_text'; text = $Text }) `
        -Headers @{ 'Idempotency-Key' = ([guid]::NewGuid().ToString()) }
    return $r.Json.turn_id
}

function Wait-Terminal {
    param([string]$TurnId, [int]$TimeoutMs = 12000)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) {
        $r = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/{0}' -f $TurnId)
        if ($r.Json.state -in @('presented', 'rejected', 'degraded', 'cancelled')) { return $r.Json }
        Start-Sleep -Milliseconds 150
    }
    return $null
}

# 会话必须显式关掉仅文字，否则策略本来就是 text_only，测不出暂停的效果。
Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}','{1}','guest','active','quiet',false,false,now()+interval '2 hours',now(),'balanced') on conflict (session_id) do nothing" -f $sessionId, $matchId) | Out-Null

$procs = @()
try {
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18381' }
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18380'; FACTS_BASE_URL = $factsBase }
    $procs += Start-Svc -Name 'tts' -Base $ttsBase -EnvVars @{
        TTS_ADDR        = '127.0.0.1:18387'
        TTS_MODE        = 'stub'
        TTS_GATEWAY_URL = $gatewayBase
    }
    $procs += Start-Svc -Name 'companion' -Base $companionBase -EnvVars @{
        COMPANION_ADDR        = '127.0.0.1:18382'
        COMPANION_GATEWAY_URL = $gatewayBase
        COMPANION_FACTS_URL   = $factsBase
        COMPANION_LLM_MODE    = 'stub'
        COMPANION_TTS_URL     = $ttsBase
    }

    # 1. 未暂停：允许声音，事件里有 audio.ready。
    $turnOn = Open-Turn '现在比分多少'
    $on = Wait-Terminal -TurnId $turnOn
    Check '未暂停时回合已呈现' ($null -ne $on -and $on.state -eq 'presented') ('状态 ' + $on.state)
    Check '未暂停时策略为 voice_optional' ($on.presentation_policy -eq 'voice_optional') ('策略 ' + $on.presentation_policy)
    $eventsOn = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/{0}/events' -f $turnOn)
    Check '未暂停时出现 audio.ready' ($eventsOn.Raw -match 'event: audio\.ready') '事件流'

    # 2. 暂停声音。
    $env:OPERATOR_TOKEN = $script:OperatorTokenSafety
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-pause.ps1') `
        -Scope match -Match $matchId -Targets voice -ReasonCategory safety -ReasonText '陪看回合暂停演练' `
        -Base $factsBase 2>&1 | Out-String
    $pauseId = $null
    try { $pauseId = (@(($out | ConvertFrom-Json).items)[0]).pause_id } catch { }
    Check '声音暂停创建成功' (-not [string]::IsNullOrWhiteSpace($pauseId)) ('raw=' + $out.Trim())

    # 3. 暂停后：策略降为 text_only，文字仍在，不再合成。
    $turnOff = Open-Turn '那现在该看什么'
    $off = Wait-Terminal -TurnId $turnOff
    Check '暂停后回合仍以文字呈现' ($null -ne $off -and $off.state -eq 'presented') ('状态 ' + $off.state)
    Check '暂停后策略降为 text_only' ($off.presentation_policy -eq 'text_only') ('策略 ' + $off.presentation_policy)
    $eventsOff = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/{0}/events' -f $turnOff)
    Check '暂停后仍有 reply.ready' ($eventsOff.Raw -match 'event: reply\.ready') '事件流'
    Check '暂停后不再出现 audio.ready' (-not ($eventsOff.Raw -match 'event: audio\.ready')) '事件流'
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    try { Invoke-Sql ("delete from app.companion_turns where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id='{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.operator_safety_pause where match_id='{0}'" -f $matchId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.operator_safety_version where scope='match' and match_id='{0}'" -f $matchId) | Out-Null } catch { }
    Clear-OperatorMode
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
}

$failed = Write-ScenarioResult -Name 'pause-companion' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
