#Requires -Version 7.0
<#
.SYNOPSIS
    CP3a 场景验收：合成合同、播放资格与仅文字边界。

.DESCRIPTION
    按 CP3 施工设计 §10 验证：
      ct1  仅文字会话的文字回合不产生任何音频事件
      ct2  同一回合三次合成只产生一个语音包
      ct3  会话结束后读取音频返回 410
      ct5  合成服务不可达时音频读取失败，文字回合不受影响
      ct6  共享显示下读取音频返回 403
      ct8  TG10：待确认时回复与合成文本都不出现比分；已确认时作为对照给出比分

    脚本自己启动 gateway（18080）、facts（18081）、companion（18082）、tts（18087），
    不触碰已在运行的服务；只使用演示场次 demo-001，结束时清理本脚本建立的会话与语音包。

.PARAMETER Case
    ct1 / ct2 / ct3 / ct5 / ct6 / all（默认 all）。

.PARAMETER ReportPath
    可选。把结果写成 JSON 报告。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [ValidateSet('ct1', 'ct2', 'ct3', 'ct5', 'ct6', 'ct7', 'ct8', 'all')]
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
$ttsBase = 'http://127.0.0.1:18087'

$suffix = [guid]::NewGuid().ToString('N').Substring(0, 8)
$personalSession = 'ws_ct_p_' + $suffix
$endedSession = 'ws_ct_e_' + $suffix
$sharedSession = 'ws_ct_s_' + $suffix
$failSession = 'ws_ct_f_' + $suffix
$pendingSession = 'ws_ct_pending_' + $suffix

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

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'companion'; pkg = './services/companion/cmd/companion' },
            @{ name = 'tts'; pkg = './services/tts/cmd/tts' })) {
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
    if ($Ok) { Write-Host ('[PASS] {0}  {1}' -f $Name, $Detail) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

function Invoke-Api {
    param([string]$Base, [string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers, [int]$TimeoutSec = 10)
    $params = @{
        Uri = ($Base + $Path); Method = $Method; TimeoutSec = $TimeoutSec
        SkipHttpErrorCheck = $true; UseBasicParsing = $true
    }
    if ($null -ne $Headers) { $params['Headers'] = $Headers }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; Content = $resp.Content }
}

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

$procs = @()
$ttsProc = $null
try {
    foreach ($sid in @($personalSession, $endedSession, $sharedSession, $failSession, $pendingSession)) {
        Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, expires_at, last_seen_at) values ('$sid', 'demo-001', 'guest', 'active', 'quiet', now() + interval '2 hours', now()) on conflict (session_id) do nothing") | Out-Null
    }
    Invoke-Sql ("update app.watch_sessions set state = 'ended', ended_at = now() where session_id = '{0}'" -f $endedSession) | Out-Null
    Invoke-Sql ("update app.watch_sessions set display_mode = 'shared' where session_id = '{0}'" -f $sharedSession) | Out-Null
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, quiet, text_only, expires_at, last_seen_at, spoiler_mode) values ('{0}', 'demo-001', 'guest', 'active', 'quiet', false, false, now() + interval '2 hours', now(), 'fast') on conflict (session_id) do nothing" -f $pendingSession) | Out-Null

    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18080' }
    $procs += Start-Svc -Name 'facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18081' }
    $procs += Start-Svc -Name 'companion' -Base $companionBase -EnvVars @{
        COMPANION_ADDR        = '127.0.0.1:18082'
        COMPANION_GATEWAY_URL = $gatewayBase
        COMPANION_FACTS_URL   = $factsBase
        COMPANION_LLM_MODE    = 'stub'
        COMPANION_TTS_URL     = $ttsBase
    }
    $ttsProc = Start-Svc -Name 'tts' -Base $ttsBase -EnvVars @{
        TTS_ADDR        = '127.0.0.1:18087'
        TTS_MODE        = 'stub'
        TTS_GATEWAY_URL = $gatewayBase
    }

    if ($Case -eq 'ct1' -or $Case -eq 'all') {
        $nonce = [guid]::NewGuid().ToString()
        $open = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
            -Body ([ordered]@{ session_id = $personalSession; origin = 'user_text'; text = '现在比分多少'; client_nonce = $nonce }) `
            -Headers @{ 'Idempotency-Key' = $nonce }
        Start-Sleep -Seconds 2
        $turnId = $open.Json.turn_id
        $turn = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/' + $turnId)
        $events = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/' + $turnId + '/events') -TimeoutSec 15
        $hasAudio = $events.Content -match 'event: audio\.ready'
        Check -Name 'C1 仅文字会话有文字无声音' -Ok ($turn.Status -eq 200 -and $turn.Json.state -eq 'presented' -and -not $hasAudio) `
            -Detail ('回合 {0}（{1}），音频事件 {2}' -f $turn.Json.state, $turn.Json.presentation_policy, $(if ($hasAudio) { '出现' } else { '未出现' }))
    }

    if ($Case -eq 'ct2' -or $Case -eq 'all') {
        $body = [ordered]@{
            speech_id = ('sp-' + $suffix + '-1'); turn_id = ('ct-' + $suffix); session_id = $personalSession
            control_version = 1; voice_policy = 'voice_optional'; text = '这场目前一比零，主队领先。'; max_duration_ms = 15000
        }
        $a = Invoke-Api -Base $ttsBase -Method POST -Path '/v1/speech' -Body $body
        $b = Invoke-Api -Base $ttsBase -Method POST -Path '/v1/speech' -Body $body
        $c = Invoke-Api -Base $ttsBase -Method POST -Path '/v1/speech' -Body $body
        Check -Name 'C2 同一回合只产生一个语音包' -Ok ($a.Status -eq 202 -and $b.Status -eq 202 -and $c.Status -eq 202 -and `
                $a.Json.speech_id -eq $b.Json.speech_id -and $b.Json.speech_id -eq $c.Json.speech_id) `
            -Detail ('三次均为 {0}/{1}/{2}，speech_id={3}' -f $a.Status, $b.Status, $c.Status, $a.Json.speech_id)
    }

    if ($Case -eq 'ct3' -or $Case -eq 'all') {
        $body = [ordered]@{
            speech_id = ('sp-' + $suffix + '-3'); turn_id = ('ct3-' + $suffix); session_id = $endedSession
            control_version = 1; voice_policy = 'voice_optional'; text = '先合成一段。'; max_duration_ms = 15000
        }
        $speech = Invoke-Api -Base $ttsBase -Method POST -Path '/v1/speech' -Body $body
        $read = Invoke-Api -Base $ttsBase -Method GET -Path ('/v1/speech/' + $body.speech_id + '/audio?session_id=' + $endedSession)
        Check -Name 'C3 结束后既不能合成也不能读取' -Ok ($speech.Status -eq 409 -and $read.Status -eq 410) `
            -Detail ('合成 {0}，读取 {1}' -f $speech.Status, $read.Status)
    }

    if ($Case -eq 'ct6' -or $Case -eq 'all') {
        $body = [ordered]@{
            speech_id = ('sp-' + $suffix + '-6'); turn_id = ('ct6-' + $suffix); session_id = $personalSession
            control_version = 1; voice_policy = 'voice_optional'; text = '合成一段再切共享。'; max_duration_ms = 15000
        }
        $null = Invoke-Api -Base $ttsBase -Method POST -Path '/v1/speech' -Body $body
        Invoke-Sql ("update app.watch_sessions set display_mode = 'shared' where session_id = '{0}'" -f $personalSession) | Out-Null
        $read = Invoke-Api -Base $ttsBase -Method GET -Path ('/v1/speech/' + $body.speech_id + '/audio?session_id=' + $personalSession)
        Check -Name 'C6 共享显示下音频为 403' -Ok ($read.Status -eq 403 -and $read.Json.code -eq 'unauthorized_scope') `
            -Detail ('状态 {0} {1}' -f $read.Status, $read.Json.code)
        Invoke-Sql ("update app.watch_sessions set display_mode = 'personal' where session_id = '{0}'" -f $personalSession) | Out-Null
    }

    if ($Case -eq 'ct5' -or $Case -eq 'all') {
        $body = [ordered]@{
            speech_id = ('sp-' + $suffix + '-5'); turn_id = ('ct5-' + $suffix); session_id = $failSession
            control_version = 1; voice_policy = 'voice_optional'; text = '停机前先合成。'; max_duration_ms = 15000
        }
        $null = Invoke-Api -Base $ttsBase -Method POST -Path '/v1/speech' -Body $body
        Stop-Svc $ttsProc
        $ttsProc = $null

        $audioOk = $false
        try {
            $r = Invoke-WebRequest -Uri ($ttsBase + '/v1/speech/' + $body.speech_id + '/audio?session_id=' + $failSession) `
                -TimeoutSec 3 -SkipHttpErrorCheck -UseBasicParsing
            $audioOk = [int]$r.StatusCode -lt 500 -and [int]$r.StatusCode -ne 410
        } catch {
            $audioOk = $false
        }

        $nonce = [guid]::NewGuid().ToString()
        $open = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' `
            -Body ([ordered]@{ session_id = $failSession; origin = 'user_text'; text = '现在比分多少'; client_nonce = $nonce }) `
            -Headers @{ 'Idempotency-Key' = $nonce }
        Start-Sleep -Seconds 2
        $turn = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/' + $open.Json.turn_id)

        Check -Name 'C5 合成不可达不影响文字' -Ok (( -not $audioOk) -and $turn.Json.state -eq 'presented') `
            -Detail ('音频 {0}，回合 {1}' -f $(if ($audioOk) { '可读' } else { '不可用' }), $turn.Json.state)
    }

    if ($Case -eq 'ct7' -or $Case -eq 'all') {
        $engine = $env:TTS_ENGINE_URL
        if ([string]::IsNullOrWhiteSpace($engine)) {
            Write-Host '[SKIP] C7 端到端首声：未配置 TTS_ENGINE_URL'
        } else {
            Stop-Svc $ttsProc
            $ttsProc = Start-Svc -Name 'tts' -Base $ttsBase -EnvVars @{
                TTS_ADDR        = '127.0.0.1:18087'
                TTS_MODE        = 'local'
                TTS_ENGINE_URL  = $engine
                TTS_GATEWAY_URL = $gatewayBase
            }
            $texts = @(
                '这场目前一比零，主队领先。',
                '比赛进行到下半场第六十三分钟。',
                '刚才那个进球还在核对，先别急。',
                '客队换了一个前锋，阵型没变。',
                '现在进入补时，还有最后几分钟。',
                '这个角球开得不错，可惜没顶到。',
                '主队控球更多，但射门不多。',
                '你问的越位要看回放才能确认。',
                '我先不猜结果，只说现在看到的。',
                '这场节奏偏慢，两边都在试探。'
            )
            $times = @()
            $allWav = $true
            for ($i = 0; $i -lt $texts.Count; $i++) {
                $speechId = ('sp-ct7-' + $suffix + '-' + $i)
                $body = [ordered]@{
                    speech_id = $speechId; turn_id = ('ct7-' + $suffix + '-' + $i); session_id = $personalSession
                    control_version = 1; voice_policy = 'voice_optional'; text = $texts[$i]; max_duration_ms = 15000
                }
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $created = Invoke-Api -Base $ttsBase -Method POST -Path '/v1/speech' -Body $body
                $audio = Invoke-WebRequest -Uri ($ttsBase + '/v1/speech/' + $speechId + '/audio?session_id=' + $personalSession) `
                    -TimeoutSec 15 -SkipHttpErrorCheck -UseBasicParsing
                $sw.Stop()
                if ([int]$audio.StatusCode -ne 200) { $allWav = $false }
                $times += [int]$sw.ElapsedMilliseconds
                Write-Host ('    ct7 #{0}: {1}ms' -f ($i + 1), $times[-1])
            }
            $sorted = $times | Sort-Object
            $p50 = $sorted[[int]($sorted.Count / 2)]
            $max = ($sorted | Measure-Object -Maximum).Maximum
            Check -Name 'C7 端到端首声 p50 ≤ 3000ms' -Ok ($p50 -le 3000 -and $allWav) `
                -Detail ('p50={0}ms max={1}ms WAV={2}' -f $p50, $max, $allWav)
            if ($p50 -gt 3000) { Write-Host '[提示] p50 超标，把 TTS_MODE 设回 stub' -ForegroundColor Yellow }
        }
    }

    if ($Case -eq 'ct8' -or $Case -eq 'all') {
        # TG10（SC2 声音媒介）：待确认时，回复与送进合成的文本都不许出现比分；已确认时作对照。
        $ask = '现在比分多少'
        $getReply = {
            param([string]$content)
            $idx = $content.IndexOf('event: reply.ready')
            if ($idx -lt 0) { return '' }
            $seg = $content.Substring($idx)
            $m = [regex]::Match($seg, 'data: (\{[^\r\n]+\})')
            if (-not $m.Success) { return '' }
            try { return ($m.Groups[1].Value | ConvertFrom-Json).text } catch { return '' }
        }

        Invoke-Sql ("insert into app.conflict_clusters (cluster_id, match_id, slot, status, strategy) values ('tg10-conflict', 'demo-001', 'goal_event', 'waiting', 'wait') on conflict (cluster_id) do nothing") | Out-Null
        Invoke-Sql ("update app.match_snapshots set completeness='conflicted', state='conflicted' where match_id='demo-001'") | Out-Null
        $n1 = [guid]::NewGuid().ToString()
        $o1 = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' -Body ([ordered]@{ session_id = $pendingSession; origin = 'user_text'; text = $ask; client_nonce = $n1 }) -Headers @{ 'Idempotency-Key' = $n1 }
        Start-Sleep -Seconds 2
        $t1 = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/' + $o1.Json.turn_id)
        $e1 = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/' + $o1.Json.turn_id + '/events') -TimeoutSec 15
        $text1 = & $getReply ([string]$e1.Content)
        Check -Name 'C8 待确认时回复不冒充比分' -Ok ($t1.Json.state -eq 'presented' -and $text1 -match '核对|不一致|不给结论|无法确认|等待' -and $text1 -notmatch '\d+\s*[比:：]\s*\d+') `
            -Detail ('状态 {0} 文本「{1}」' -f $t1.Json.state, $text1)
        $hasAudio1 = $e1.Content -match 'event: audio.ready'
        Check -Name 'C8 待确认时声音同样安全' -Ok (-not ($hasAudio1 -and $text1 -match '\d+\s*[比:：]\s*\d+')) `
            -Detail ('音频事件 {0}；文本「{1}」' -f $(if ($hasAudio1) { '出现' } else { '未出现' }), $text1)

        Invoke-Sql ("delete from app.conflict_clusters where cluster_id='tg10-conflict'") | Out-Null
        Invoke-Sql ("update app.match_snapshots set completeness='confirmed', state='confirmed' where match_id='demo-001'") | Out-Null
        $n2 = [guid]::NewGuid().ToString()
        $o2 = Invoke-Api -Base $companionBase -Method POST -Path '/v1/companion-turns' -Body ([ordered]@{ session_id = $pendingSession; origin = 'user_text'; text = $ask; client_nonce = $n2 }) -Headers @{ 'Idempotency-Key' = $n2 }
        Start-Sleep -Seconds 2
        $t2 = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/' + $o2.Json.turn_id)
        $e2 = Invoke-Api -Base $companionBase -Method GET -Path ('/v1/companion-turns/' + $o2.Json.turn_id + '/events') -TimeoutSec 15
        $text2 = & $getReply ([string]$e2.Content)
        Check -Name 'C8 对照：已确认时给出比分' -Ok ($t2.Json.state -eq 'presented' -and $text2 -match '比分是') `
            -Detail ('状态 {0} 文本「{1}」' -f $t2.Json.state, $text2)
    }

    $failed = @($script:checks | Where-Object { -not $_.Ok })
    Write-Host ''
    if ($failed.Count -eq 0) {
        Write-Host ('结果：{0} 项全部通过' -f $script:checks.Count) -ForegroundColor Green
    } else {
        Write-Host ('结果：{0} 项，失败 {1}' -f $script:checks.Count, $failed.Count) -ForegroundColor Red
    }

    if ($ReportPath) {
        [pscustomobject]@{
            case = $Case; generated_at = (Get-Date).ToString('s'); checks = $script:checks
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding utf8
    }

    if ($failed.Count -gt 0) { exit 1 }

} finally {
    Stop-Svc $ttsProc
    foreach ($p in $procs) { Stop-Svc $p }
    foreach ($sid in @($personalSession, $endedSession, $sharedSession, $failSession, $pendingSession)) {
        try {
            Invoke-Sql ("delete from app.companion_turns where session_id = '{0}'" -f $sid) | Out-Null
            Invoke-Sql ("delete from app.watch_sessions where session_id = '{0}'" -f $sid) | Out-Null
        } catch { }
    }
}
