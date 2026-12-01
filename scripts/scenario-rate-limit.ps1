#Requires -Version 7.0
<#
.SYNOPSIS
    W3 场景验收：动作级限流与控制类豁免。

.DESCRIPTION
    验证 add-action-rate-limit：
      1. 身份发起第 11 次返回 429
      2. 恢复发起第 11 次返回 429
      3. 观察第 31 次返回 429
      4. 语音回合第 11 次返回 429（依赖不可用时记为未验证）
      5. 配额用尽后，控制、环境与结束仍返回 200

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gwPort = 18090
$voicePort = 18091
$gwBase = "http://127.0.0.1:$gwPort"
$voiceBase = "http://127.0.0.1:$voicePort"

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2 }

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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0026'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0026；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'gateway.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 gateway 失败' -ForegroundColor Red; exit 2 }
    & go build -o (Join-Path $binRoot 'voice.exe') './services/voice/cmd/voice'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 voice 失败' -ForegroundColor Red; exit 2 }
} finally { Pop-Location }

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

function Invoke-Api {
    param([string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers = @{}, [string]$Base = $gwBase)
    $params = @{ Uri = ($Base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 10; Headers = $Headers }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress -Depth 5)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{
        Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content
        RetryAfter = [string]($resp.Headers['Retry-After'] | Select-Object -First 1)
    }
}

function Wait-Healthy {
    param([string]$Uri)
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri $Uri -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return $true }
        } catch { }
    }
    return $false
}

$oldGw = $env:GATEWAY_ADDR
$oldVoice = $env:VOICE_ADDR
$oldStable = $env:FEATURE_STABLE_IDENTITY
$oldRecovery = $env:FEATURE_IDENTITY_RECOVERY
$gw = $null; $voice = $null
$created = New-Object System.Collections.ArrayList
$voiceVerified = $false
try {
    $env:GATEWAY_ADDR = "127.0.0.1:$gwPort"
    $env:FEATURE_STABLE_IDENTITY = 'true'
    $env:FEATURE_IDENTITY_RECOVERY = 'true'
    $gw = Start-Process -FilePath (Join-Path $binRoot 'gateway.exe') -PassThru -WindowStyle Hidden
    $env:VOICE_ADDR = "127.0.0.1:$voicePort"
    $voice = Start-Process -FilePath (Join-Path $binRoot 'voice.exe') -PassThru -WindowStyle Hidden
    if (-not (Wait-Healthy "$gwBase/healthz")) { Write-Host '[FAIL] gateway 未就绪' -ForegroundColor Red; exit 2 }
    $voiceReady = Wait-Healthy "$voiceBase/healthz"

    function New-Session {
        $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
        if ($r.Status -ne 201) { throw ('创建会话失败: ' + $r.Status) }
        $id = $r.Json.session_id
        [void]$created.Add($id)
        return $id
    }

    # 身份发起：10 次允许，第 11 次 429
    $sidA = New-Session; $hdrA = @{ 'X-Watch-Session' = $sidA }
    $allowed = 0
    for ($i = 0; $i -lt 10; $i++) {
        $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidA/identity-requests" @{ display_name = '限流测试' } $hdrA
        if ($r.Status -eq 201) { $allowed++ }
    }
    Check '身份发起前 10 次允许' ($allowed -eq 10) ("allowed=" + $allowed)
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidA/identity-requests" @{ display_name = '限流测试' } $hdrA
    Check '身份发起第 11 次 429' ($r.Status -eq 429 -and $r.Json.code -eq 'too_many_requests') ("status=" + $r.Status)
    Check '身份超限带 Retry-After' (-not [string]::IsNullOrWhiteSpace($r.RetryAfter))

    # 建立已验证身份，供恢复发起使用（换一个新会话，避开刚才的发起配额）
    $sidV = New-Session; $hdrV = @{ 'X-Watch-Session' = $sidV }
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidV/identity-requests" @{ display_name = '恢复限流' } $hdrV
    $ch = $r.Json.challenge_id; $code = $r.Json.demo_code
    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $code }
    Check '建立已验证身份' ($r.Status -eq 200 -and $r.Json.kind -eq 'verified')
    $subjectID = $r.Json.subject_id

    $codes = @()
    for ($i = 0; $i -lt 11; $i++) {
        $r = Invoke-Api 'POST' '/v1/subjects/me/recovery/codes' $null $hdrV
        if ($r.Status -eq 201) { $codes += $r.Json.code }
    }
    Check '生成 11 个恢复码' ($codes.Count -eq 11) ("codes=" + $codes.Count)

    $sidB = New-Session; $hdrB = @{ 'X-Watch-Session' = $sidB }
    $allowed = 0
    for ($i = 0; $i -lt 10; $i++) {
        $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/start" @{ subject_id = $subjectID; code = $codes[$i] } $hdrB
        if ($r.Status -eq 202) { $allowed++ }
    }
    Check '恢复发起前 10 次允许' ($allowed -eq 10) ("allowed=" + $allowed)
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/start" @{ subject_id = $subjectID; code = $codes[10] } $hdrB
    Check '恢复发起第 11 次 429' ($r.Status -eq 429 -and $r.Json.code -eq 'too_many_requests') ("status=" + $r.Status)

    # 观察：30 次允许，第 31 次 429
    $sidO = New-Session; $hdrO = @{ 'X-Watch-Session' = $sidO }
    $allowed = 0
    for ($i = 0; $i -lt 30; $i++) {
        $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidO/observations" @{ content = ('观察 ' + $i) } $hdrO
        if ($r.Status -eq 201) { $allowed++ }
    }
    Check '观察前 30 次允许' ($allowed -eq 30) ("allowed=" + $allowed)
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidO/observations" @{ content = '第 31 次' } $hdrO
    Check '观察第 31 次 429' ($r.Status -eq 429 -and $r.Json.code -eq 'too_many_requests') ("status=" + $r.Status)

    # 控制类豁免：配额用尽后仍可控制、切环境、结束
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sidO/controls" @{ quiet = $false } $hdrO
    Check '配额用尽后仍可改控制' ($r.Status -eq 200) ("status=" + $r.Status)
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sidO/environment" @{ display_mode = 'shared' } $hdrO
    Check '配额用尽后仍可切环境' ($r.Status -eq 200) ("status=" + $r.Status)
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidO/end" $null $hdrO
    Check '配额用尽后仍可结束' ($r.Status -eq 200 -and $r.Json.state -eq 'ended') ("status=" + $r.Status)

    # 语音回合：前 10 次任意结果，第 11 次 429
    if ($voiceReady) {
        $sidVoice = New-Session
        $allowedOrFailed = 0
        for ($i = 0; $i -lt 10; $i++) {
            $r = Invoke-Api -Base $voiceBase 'POST' '/v1/voice-turns' @{ session_id = $sidVoice; operation_id = ('op-' + $i); retain_transcript = $false }
            if ($r.Status -ne 429) { $allowedOrFailed++ }
        }
        $r = Invoke-Api -Base $voiceBase 'POST' '/v1/voice-turns' @{ session_id = $sidVoice; operation_id = 'op-10'; retain_transcript = $false }
        Check '语音回合第 11 次 429' ($r.Status -eq 429 -and $r.Json.code -eq 'too_many_requests') ("status=" + $r.Status)
        $voiceVerified = ($r.Status -eq 429)
    } else {
        Write-Host '[SKIP] 语音服务未就绪，语音限流未验证' -ForegroundColor Yellow
    }
} finally {
    if ($gw -and -not $gw.HasExited) { Stop-Process -Id $gw.Id -Force -ErrorAction SilentlyContinue; $gw.WaitForExit(3000) | Out-Null }
    if ($voice -and -not $voice.HasExited) { Stop-Process -Id $voice.Id -Force -ErrorAction SilentlyContinue; $voice.WaitForExit(3000) | Out-Null }
    if ($null -eq $oldGw) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldGw }
    if ($null -eq $oldVoice) { Remove-Item Env:VOICE_ADDR -ErrorAction SilentlyContinue } else { $env:VOICE_ADDR = $oldVoice }
    if ($null -eq $oldStable) { Remove-Item Env:FEATURE_STABLE_IDENTITY -ErrorAction SilentlyContinue } else { $env:FEATURE_STABLE_IDENTITY = $oldStable }
    if ($null -eq $oldRecovery) { Remove-Item Env:FEATURE_IDENTITY_RECOVERY -ErrorAction SilentlyContinue } else { $env:FEATURE_IDENTITY_RECOVERY = $oldRecovery }
    if ($created.Count -gt 0) {
        $ids = ($created | ForEach-Object { "'$_'" }) -join ','
        try { Invoke-Sql ("delete from app.watch_sessions where session_id in ($ids)") | Out-Null } catch { }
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
        scenario = 'rate-limit'; stage = 'W3'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        voice_verified = $voiceVerified
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
