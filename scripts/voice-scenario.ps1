#Requires -Version 7.0
<#
.SYNOPSIS
    VP1/VP2 场景验收：语音回合的许可、分段、取消与桩转写。

.DESCRIPTION
    按 49 号施工设计 §9.2 任务卡与 §10 情境矩阵验证：
      vp1  创建回合不等于开始录音；未 start 的帧被拒；同 operation_id 只产生一个回合；
           取消后没有任何分段留下
      vp2  有序分段被接收；重复段幂等；跳号被拒；封口返回桩文字；
           本场结束后迟到帧被拒；超量分段被限流；不确定模式不产生可发送文字
      vp3  静默窗口（59 号 SC10）：语音入口已准备但用户未发言时，
           不创建语音回合、不留下分段或转写痕迹、不写入对话记录
      vp4  零帧封口（任务卡 TG9）：一个分段都没有就封口时，按"没听清"返回空文字，
           不调用识别、不产出可采用文字

    只使用合成演示场次 demo-001，自己建一个临时会话并在结束时删除。
    脚本会启动/停止自己的 voice 进程（端口 18086），不触碰已在运行的服务。

.PARAMETER Case
    vp1 / vp2 / vp3 / all（默认 all）。

.PARAMETER ReportPath
    可选。把结果写成 JSON 报告。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
    限制：全程使用合成/桩条件，不含真机噪声与真实语音；vp3 只证明"没人主动开回合时
    系统不会自己开"，不代表电视背景声下的误触发已验证（见 docs/acceptance/VP2-VAD-20261127.md）。
#>
[CmdletBinding()]
param(
    [ValidateSet('vp1', 'vp2', 'vp3', 'vp4', 'all')]
    [string]$Case = 'all',

    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$base = 'http://127.0.0.1:18086'
$sessionId = ('ws_voice_' + ([guid]::NewGuid().ToString('N').Substring(0, 12)))
$stubText = '刚才那个判罚是怎么回事'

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
if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0013'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0013；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'voice.exe') './services/voice/cmd/voice'
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[FAIL] 构建 voice 失败' -ForegroundColor Red
        exit 2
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
    param([string]$Method, [string]$Path, [object]$Body)
    $params = @{
        Uri                = ($base + $Path)
        Method             = $Method
        SkipHttpErrorCheck = $true
        TimeoutSec         = 10
    }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}

function Start-Voice {
    param([string]$AsrMode)
    $env:VOICE_ADDR = '127.0.0.1:18086'
    $env:VOICE_ASR_MODE = $AsrMode
    $p = Start-Process -FilePath (Join-Path $binRoot 'voice.exe') -PassThru -WindowStyle Hidden
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { $ready = $true; break }
        } catch { }
    }
    if (-not $ready) { throw 'voice 未在 10 秒内就绪' }
    return $p
}

function Stop-Voice {
    param($Proc)
    if ($null -ne $Proc -and -not $Proc.HasExited) {
        Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
    }
}

$newOp = { [guid]::NewGuid().ToString() }
$frame = {
    param([int]$Seq, [int]$DurMs = 20)
    [ordered]@{
        segment_id     = ('seg_{0:d4}' -f $Seq)
        sequence       = $Seq
        audio_offset_ms = (($Seq - 1) * $DurMs)
        duration_ms    = $DurMs
        format_version = 'v1'
        capture_state  = 'speech_active'
    }
}

$oldAddr = $env:VOICE_ADDR
$oldMode = $env:VOICE_ASR_MODE
$proc = $null
try {
    Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, expires_at, last_seen_at) values ('{0}', 'demo-001', 'guest', 'active', 'quiet', now() + interval '2 hours', now()) on conflict (session_id) do nothing" -f $sessionId) | Out-Null

    $proc = Start-Voice -AsrMode 'final_fixed'

    if ($Case -eq 'vp1' -or $Case -eq 'all') {
        $create = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{
                operation_id = (& $newOp); session_id = $sessionId; mode = 'push_to_talk'; retain_transcript = $false
            })
        Check -Name 'V1 创建回合返回协商结果' -Ok ($create.Status -eq 201 -and $null -ne $create.Json.audio_contract) `
            -Detail ('状态 {0}' -f $create.Status)
        Check -Name 'V1 响应标明识别来自桩' -Ok ($create.Json.asr_stub -eq $true) -Detail 'asr_stub'
        $turnId = $create.Json.turn_id

        $early = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turnId) -Body (& $frame 1)
        Check -Name 'V1 未开始就上传帧被拒' -Ok ($early.Status -eq 409 -and $early.Json.code -eq 'VOICE_TURN_NOT_ACTIVE') `
            -Detail ('状态 {0} {1}' -f $early.Status, $early.Json.code)
        $segCount = Invoke-Sql ("select count(*) from app.voice_segments where turn_id = '{0}'" -f $turnId)
        Check -Name 'V1 被拒的帧没有留下记录' -Ok ($segCount -eq '0') -Detail ('分段数 {0}' -f $segCount)

        $opDup = & $newOp
        $first = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = $opDup; session_id = $sessionId })
        $second = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = $opDup; session_id = $sessionId })
        Check -Name 'V1 同 operation_id 只产生一个回合' -Ok ($first.Json.turn_id -eq $second.Json.turn_id) `
            -Detail ('{0} vs {1}' -f $first.Json.turn_id, $second.Json.turn_id)

        $start = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/start' -f $turnId) -Body ([ordered]@{ operation_id = (& $newOp) })
        Check -Name 'V1 开始后进入可接收' -Ok ($start.Status -eq 200 -and $start.Json.state -eq 'active') `
            -Detail ('状态 {0} {1}' -f $start.Status, $start.Json.state)

        $cancel = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/cancel' -f $turnId) -Body ([ordered]@{ operation_id = (& $newOp); reason = 'user_cancelled' })
        Check -Name 'V1 取消立即生效' -Ok ($cancel.Status -eq 200 -and $cancel.Json.state -eq 'cancelled') `
            -Detail ('状态 {0} {1}' -f $cancel.Status, $cancel.Json.state)

        $late = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turnId) -Body (& $frame 1)
        Check -Name 'V1 取消后迟到帧被拒' -Ok ($late.Status -eq 409 -and $late.Json.code -eq 'VOICE_TURN_CANCELLED') `
            -Detail ('状态 {0} {1}' -f $late.Status, $late.Json.code)
        $segAfter = Invoke-Sql ("select count(*) from app.voice_segments where turn_id = '{0}'" -f $turnId)
        Check -Name 'V1 取消后没有遗留分段' -Ok ($segAfter -eq '0') -Detail ('分段数 {0}' -f $segAfter)

        $ghost = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = (& $newOp); session_id = 'ws_not_exists' })
        Check -Name 'V1 未知会话无法开回合' -Ok ($ghost.Status -eq 404 -and $ghost.Json.code -eq 'session_not_found') `
            -Detail ('状态 {0} {1}' -f $ghost.Status, $ghost.Json.code)
    }

    if ($Case -eq 'vp2' -or $Case -eq 'all') {
        $create = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = (& $newOp); session_id = $sessionId })
        $turnId = $create.Json.turn_id
        Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/start' -f $turnId) -Body ([ordered]@{ operation_id = (& $newOp) }) | Out-Null

        $ok = $true
        foreach ($seq in 1..3) {
            $r = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turnId) -Body (& $frame $seq)
            if ($r.Status -ne 200) { $ok = $false }
        }
        Check -Name 'V4 有序分段被接收' -Ok $ok -Detail 'seq 1..3'

        $dup = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turnId) -Body (& $frame 2)
        Check -Name 'V4 重复分段幂等' -Ok ($dup.Status -eq 200 -and $dup.Json.last_sequence -eq 3) `
            -Detail ('状态 {0} last_sequence={1}' -f $dup.Status, $dup.Json.last_sequence)

        $skip = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turnId) -Body (& $frame 7)
        Check -Name 'V4 跳号被拒' -Ok ($skip.Status -eq 409 -and $skip.Json.code -eq 'SEGMENT_OUT_OF_ORDER') `
            -Detail ('状态 {0} {1}' -f $skip.Status, $skip.Json.code)

        $seal = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/seal' -f $turnId) -Body ([ordered]@{
                operation_id = (& $newOp); last_segment_id = 'seg_0003'; last_sequence = 3
            })
        Check -Name 'VP2 封口返回桩文字' -Ok ($seal.Status -eq 200 -and $seal.Json.transcript.text -eq $stubText -and $seal.Json.transcript.stub -eq $true) `
            -Detail ('状态 {0} text={1}' -f $seal.Status, $seal.Json.transcript.text)

        $again = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/seal' -f $turnId) -Body ([ordered]@{ operation_id = (& $newOp); last_sequence = 3 })
        Check -Name 'VP2 重复封口返回同一结论' -Ok ($again.Json.state -eq $seal.Json.state) `
            -Detail ('{0} vs {1}' -f $again.Json.state, $seal.Json.state)

        $state = Invoke-Api -Method GET -Path ('/v1/voice-turns/{0}' -f $turnId)
        Check -Name 'VP2 读取状态不含转写文本' -Ok ($state.Status -eq 200 -and $null -eq $state.Json.transcript) `
            -Detail ('状态 {0}' -f $state.Status)

        # 本场结束后，仍 active 的回合必须拒收迟到帧
        $create2 = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = (& $newOp); session_id = $sessionId })
        $turn2 = $create2.Json.turn_id
        Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/start' -f $turn2) -Body ([ordered]@{ operation_id = (& $newOp) }) | Out-Null
        Invoke-Sql ("update app.watch_sessions set state = 'ended', ended_at = now() where session_id = '{0}'" -f $sessionId) | Out-Null
        $afterEnd = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turn2) -Body (& $frame 1)
        Check -Name 'V8 本场结束后迟到帧被拒' -Ok ($afterEnd.Status -eq 409 -and $afterEnd.Json.code -eq 'VOICE_TURN_CANCELLED') `
            -Detail ('状态 {0} {1}' -f $afterEnd.Status, $afterEnd.Json.code)

        $newAfterEnd = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = (& $newOp); session_id = $sessionId })
        Check -Name 'V8 结束后不能再开新回合' -Ok ($newAfterEnd.Status -eq 409 -and $newAfterEnd.Json.code -eq 'session_not_active') `
            -Detail ('状态 {0} {1}' -f $newAfterEnd.Status, $newAfterEnd.Json.code)

        # 超量分段：本场重新激活，一直发到限流
        Invoke-Sql ("update app.watch_sessions set state = 'active', ended_at = null where session_id = '{0}'" -f $sessionId) | Out-Null
        $create3 = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = (& $newOp); session_id = $sessionId })
        $turn3 = $create3.Json.turn_id
        Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/start' -f $turn3) -Body ([ordered]@{ operation_id = (& $newOp) }) | Out-Null
        # 上限按音频时间轴判断（合同 max_turn_seconds=30 秒），与帧数无关。
        # 用 60 毫秒帧：501 段即 30.06 秒，越过上限。
        $limited = $false
        $sentMs = 0
        for ($seq = 1; $seq -le 520; $seq++) {
            $r = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turn3) -Body (& $frame $seq 60)
            if ($r.Status -eq 429) { $limited = $true; break }
            $sentMs += 60
        }
        Check -Name 'V9 超过音频时长上限被限流' -Ok $limited -Detail ('在第 {0} 段被拒，已发送 {1} 毫秒' -f $seq, $sentMs)

        # 不确定模式：重启服务，封口必须返回 uncertain 且没有可发送文字
        Stop-Voice -Proc $proc
        $proc = Start-Voice -AsrMode 'uncertain'
        $create4 = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{ operation_id = (& $newOp); session_id = $sessionId })
        $turn4 = $create4.Json.turn_id
        Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/start' -f $turn4) -Body ([ordered]@{ operation_id = (& $newOp) }) | Out-Null
        Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/frames' -f $turn4) -Body (& $frame 1) | Out-Null
        $unc = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/seal' -f $turn4) -Body ([ordered]@{ operation_id = (& $newOp); last_sequence = 1 })
        Check -Name 'V7 低可信不产生可发送文字' -Ok ($unc.Json.transcript.state -eq 'uncertain' -and [string]::IsNullOrEmpty($unc.Json.transcript.text)) `
            -Detail ('状态 {0} text={1}' -f $unc.Json.transcript.state, $unc.Json.transcript.text)

        $adopt = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/adopt' -f $turn4) -Body ([ordered]@{ operation_id = (& $newOp) })
        Check -Name 'V7 未终稿的回合不能采用' -Ok ($adopt.Status -eq 409 -and $adopt.Json.code -eq 'TRANSCRIPT_NOT_FINAL') `
            -Detail ('状态 {0} {1}' -f $adopt.Status, $adopt.Json.code)
    }

    if ($Case -eq 'vp3' -or $Case -eq 'all') {
        # SC10（59 号）：语音入口已准备、用户未发言。只证明"没人主动开回合时系统不会自己开"；
        # 真机电视噪声下的误触发仍未验证（见 docs/acceptance/VP2-VAD-20261127.md）。
        $silentSessionId = ('ws_voice_silent_' + [guid]::NewGuid().ToString('N').Substring(0, 12))
        Invoke-Sql ("insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode, expires_at, last_seen_at) values ('{0}', 'demo-001', 'guest', 'active', 'quiet', now() + interval '2 hours', now()) on conflict (session_id) do nothing" -f $silentSessionId) | Out-Null
        $countTurns = {
            param([string]$Sid)
            Invoke-Sql ("select count(*) from app.voice_turns where session_id = '{0}'" -f $Sid)
        }

        # 静默窗口：不调用任何接口，等 5 秒。
        Start-Sleep -Seconds 5
        $turns = & $countTurns $silentSessionId
        $segs = Invoke-Sql ("select count(*) from app.voice_segments s join app.voice_turns t on t.turn_id = s.turn_id where t.session_id = '{0}'" -f $silentSessionId)
        $cmds = Invoke-Sql ("select count(*) from app.companion_turns where session_id = '{0}'" -f $silentSessionId)
        Check -Name 'SC10 静默窗口内没有创建语音回合' -Ok ($turns -eq '0') -Detail ('回合数 {0}' -f $turns)
        Check -Name 'SC10 静默窗口内没有分段或转写痕迹' -Ok ($segs -eq '0') -Detail ('分段数 {0}' -f $segs)
        Check -Name 'SC10 静默窗口内没有对话或命令记录' -Ok ($cmds -eq '0') -Detail ('陪看回合数 {0}' -f $cmds)

        # 正控：用户主动开一个回合后，同一查询必须看到 1 行，证明上面的 0 不是因为查错表。
        $ctrl = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{
                operation_id = (& $newOp); session_id = $silentSessionId; mode = 'push_to_talk'; retain_transcript = $false
            })
        $ctrlCount = & $countTurns $silentSessionId
        Check -Name 'SC10 正控：用户主动开回合后计数变为 1' -Ok ($ctrl.Status -eq 201 -and $ctrlCount -eq '1') `
            -Detail ('状态 {0} 回合数 {1}' -f $ctrl.Status, $ctrlCount)
    }

    if ($Case -eq 'vp4' -or $Case -eq 'all') {
        # TG9：一个分段都没有就封口，不得凭空产出可采用文字。
        $empty = Invoke-Api -Method POST -Path '/v1/voice-turns' -Body ([ordered]@{
                operation_id = (& $newOp); session_id = $sessionId; mode = 'push_to_talk'; retain_transcript = $false
            })
        $emptyId = $empty.Json.turn_id
        Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/start' -f $emptyId) -Body ([ordered]@{ operation_id = (& $newOp) }) | Out-Null
        $emptySeal = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/seal' -f $emptyId) -Body ([ordered]@{
                operation_id = (& $newOp); last_sequence = 0
            })
        Check -Name 'TG9 零帧封口按不确定返回' -Ok ($emptySeal.Status -eq 200 -and $emptySeal.Json.state -eq 'uncertain' -and $emptySeal.Json.transcript.state -eq 'uncertain') `
            -Detail ('状态 {0} {1}' -f $emptySeal.Status, $emptySeal.Json.state)
        Check -Name 'TG9 零帧封口不带任何文字' -Ok ([string]::IsNullOrEmpty($emptySeal.Json.transcript.text) -and $emptySeal.Json.transcript.reason -eq 'no_speech') `
            -Detail ('text={0} reason={1}' -f $emptySeal.Json.transcript.text, $emptySeal.Json.transcript.reason)
        $emptyAdopt = Invoke-Api -Method POST -Path ('/v1/voice-turns/{0}/adopt' -f $emptyId) -Body ([ordered]@{ operation_id = (& $newOp) })
        Check -Name 'TG9 零帧结果不能被采用' -Ok ($emptyAdopt.Status -eq 409 -and $emptyAdopt.Json.code -eq 'TRANSCRIPT_NOT_FINAL') `
            -Detail ('状态 {0} {1}' -f $emptyAdopt.Status, $emptyAdopt.Json.code)
    }
} finally {
    Stop-Voice -Proc $proc
    try { Invoke-Sql ("delete from app.voice_turns where session_id = '{0}'" -f $sessionId) | Out-Null } catch { }
    try { Invoke-Sql ("delete from app.watch_sessions where session_id = '{0}'" -f $sessionId) | Out-Null } catch { }
    if (-not [string]::IsNullOrWhiteSpace($silentSessionId)) {
        try { Invoke-Sql ("delete from app.voice_turns where session_id = '{0}'" -f $silentSessionId) | Out-Null } catch { }
        try { Invoke-Sql ("delete from app.watch_sessions where session_id = '{0}'" -f $silentSessionId) | Out-Null } catch { }
    }
    $env:VOICE_ADDR = $oldAddr
    $env:VOICE_ASR_MODE = $oldMode
}

$failed = @($script:checks | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $report = [pscustomobject]@{
        Case     = $Case
        Session  = $sessionId
        Checks   = $script:checks
        Passed   = ($script:checks.Count - $failed.Count)
        Failed   = $failed.Count
        At       = (Get-Date).ToString('o')
        Limitations = '合成/桩条件：不含真机噪声与真实语音；vp3 只证明无人主动开回合时系统不自行创建，不代表背景电视声下的误触发已验证。'
    }
    $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
    Write-Host ('报告：{0}' -f $ReportPath) -ForegroundColor DarkGray
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
