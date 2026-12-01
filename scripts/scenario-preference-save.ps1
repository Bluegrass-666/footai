#Requires -Version 7.0
<#
.SYNOPSIS
    D3 场景验收：身份建立、偏好保存、幂等与共享环境拒绝。

.DESCRIPTION
    验证 45 号施工设计 D3 任务卡的关键结果：
      1. FEATURE_STABLE_IDENTITY 关闭时，身份与资料路径不可达（404）
      2. 访客不能保存偏好；建立身份必须由用户主动确认（stub）
      3. 保存/删除需要幂等键；同键重放返回同一结果，同键不同体被拒
      4. 共享显示下服务端直接拒绝私人资料，不依赖前端隐藏
      5. 注销身份后资料与主体消失，会话仍可作为访客继续

    只使用 demo-001 与测试字符串，不写入真实用户内容。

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
$port = 18081
$base = "http://127.0.0.1:$port"

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2
}
if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2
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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0007'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0007；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'gateway.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 gateway 失败' -ForegroundColor Red; exit 2 }
} finally { Pop-Location }

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

function Invoke-Api {
    param([string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers = @{})
    $params = @{
        Uri = ($base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 10
        Headers = $Headers
    }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress -Depth 5)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}

function Start-Gateway {
    param([string]$Flag)
    $env:GATEWAY_ADDR = "127.0.0.1:$port"
    $env:FEATURE_STABLE_IDENTITY = $Flag
    $p = Start-Process -FilePath (Join-Path $binRoot 'gateway.exe') -PassThru -WindowStyle Hidden
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return $p }
        } catch { }
    }
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    throw 'gateway 未在 10 秒内就绪'
}

function Stop-Gateway {
    param($p)
    if ($p -and -not $p.HasExited) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        $p.WaitForExit(3000) | Out-Null
    }
}

$oldAddr = $env:GATEWAY_ADDR
$oldFlag = $env:FEATURE_STABLE_IDENTITY
$proc = $null
$created = New-Object System.Collections.ArrayList
try {
    # ---------- A. flag 关闭：整条路径不可达 ----------
    $proc = Start-Gateway 'false'
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $offSid = $r.Json.session_id
    if ($offSid) { [void]$created.Add($offSid) }
    $r = Invoke-Api 'GET' '/v1/subjects/me' $null @{ 'X-Watch-Session' = $offSid }
    Check 'flag 关闭时 /subjects/me 404' ($r.Status -eq 404) ("status=" + $r.Status)
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$offSid/identity-requests" @{} @{ 'X-Watch-Session' = $offSid }
    Check 'flag 关闭时身份建立 404' ($r.Status -eq 404) ("status=" + $r.Status)
    Stop-Gateway $proc; $proc = $null

    # ---------- B. flag 打开：完整身份与资料流程 ----------
    $proc = Start-Gateway 'true'
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if ($sid) { [void]$created.Add($sid) }
    $hdr = @{ 'X-Watch-Session' = $sid }

    $r = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    Check '访客读取 /me 被拒为 identity_required' ($r.Status -eq 403 -and $r.Json.code -eq 'identity_required') ("status=" + $r.Status)

    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sid/identity-requests" @{ display_name = '测试球友' } $hdr
    Check '发起身份确认返回 201 与 stub 码' ($r.Status -eq 201 -and $r.Json.provider -eq 'stub' -and $r.Json.demo_code.Length -eq 6) ("status=" + $r.Status)
    $challenge = $r.Json.challenge_id
    $code = $r.Json.demo_code

    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$challenge" @{ code = '000000' }
    Check '错误确认码被拒' ($r.Status -eq 400 -and $r.Json.code -eq 'invalid_code') ("status=" + $r.Status)

    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$challenge" @{ code = $code }
    Check '正确确认码升级为 verified' ($r.Status -eq 200 -and $r.Json.kind -eq 'verified') ("status=" + $r.Status)

    $r = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    Check '升级后可读取主体与显示名' ($r.Status -eq 200 -and $r.Json.display_name -eq '测试球友')

    $prefBody = @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = '下一场沿用信息密度' }
    $r = Invoke-Api 'POST' '/v1/preferences' $prefBody $hdr
    Check '缺少幂等键被拒' ($r.Status -eq 400 -and $r.Json.code -eq 'idempotency_key_required') ("status=" + $r.Status)

    $r = Invoke-Api 'POST' '/v1/preferences' $prefBody ($hdr + @{ 'Idempotency-Key' = 'pref-1' })
    Check '保存偏好返回 201 与版本 1' ($r.Status -eq 201 -and $r.Json.version -eq 1) ("status=" + $r.Status)
    $prefID = $r.Json.preference_id

    $r = Invoke-Api 'POST' '/v1/preferences' $prefBody ($hdr + @{ 'Idempotency-Key' = 'pref-1' })
    Check '同键重放返回同一结果' ($r.Status -eq 201 -and $r.Json.preference_id -eq $prefID)

    $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'sound_mode'; value = @{ mode = 'text_only' }; purpose = '保持文字' } ($hdr + @{ 'Idempotency-Key' = 'pref-1' })
    Check '同键不同体被拒为 idempotency_conflict' ($r.Status -eq 409 -and $r.Json.code -eq 'idempotency_conflict') ("status=" + $r.Status)

    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdr
    Check '列表包含刚保存的偏好' ($r.Status -eq 200 -and @($r.Json.preferences).Count -eq 1)

    $r = Invoke-Api 'PATCH' "/v1/preferences/$prefID" @{ state = 'paused' } $hdr
    Check '偏好可暂停' ($r.Status -eq 200 -and $r.Json.state -eq 'paused')

    # 共享显示：服务端拒绝私人资料
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/environment" @{ display_mode = 'shared' } $hdr
    Check '切到共享显示' ($r.Status -eq 200 -and $r.Json.display_mode -eq 'shared')
    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdr
    Check '共享显示下读取偏好被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'unauthorized_scope') ("status=" + $r.Status)
    $r = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    Check '共享显示下读取主体被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'unauthorized_scope')
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/environment" @{ display_mode = 'personal' } $hdr
    Check '切回个人显示' ($r.Status -eq 200 -and $r.Json.visibility_profile -eq 'private')

    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefID" $null $hdr
    Check '删除缺少幂等键被拒' ($r.Status -eq 400 -and $r.Json.code -eq 'idempotency_key_required')
    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefID" $null ($hdr + @{ 'Idempotency-Key' = 'del-1' })
    Check '删除偏好返回 deleted' ($r.Status -eq 200 -and $r.Json.state -eq 'deleted')
    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdr
    Check '删除后列表不再出现' ($r.Status -eq 200 -and @($r.Json.preferences).Count -eq 0)
    $r = Invoke-Api 'PATCH' "/v1/preferences/$prefID" @{ state = 'active' } $hdr
    Check '已删除偏好不可恢复' ($r.Status -eq 410 -and $r.Json.code -eq 'object_deleted') ("status=" + $r.Status)

    # 访客不能保存偏好
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $guestSid = $r.Json.session_id
    if ($guestSid) { [void]$created.Add($guestSid) }
    $r = Invoke-Api 'POST' '/v1/preferences' $prefBody (@{ 'X-Watch-Session' = $guestSid; 'Idempotency-Key' = 'guest-1' })
    Check '访客保存偏好被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'identity_required') ("status=" + $r.Status)

    # 注销身份
    $r = Invoke-Api 'DELETE' '/v1/subjects/me' $null ($hdr + @{ 'Idempotency-Key' = 'close-1' })
    Check '注销身份返回 closed' ($r.Status -eq 200 -and $r.Json.state -eq 'closed')
    $r = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    Check '注销后不再有可管理身份' ($r.Status -eq 403 -and $r.Json.code -eq 'identity_required')
    $subjectRows = Invoke-Sql "select count(*) from app.subjects where kind = 'verified' and display_name = '测试球友'"
    Check '主体记录已删除' ($subjectRows -eq '0') ("remaining=" + $subjectRows)
} finally {
    Stop-Gateway $proc
    if ($null -eq $oldAddr) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldAddr }
    if ($null -eq $oldFlag) { Remove-Item Env:FEATURE_STABLE_IDENTITY -ErrorAction SilentlyContinue } else { $env:FEATURE_STABLE_IDENTITY = $oldFlag }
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
        scenario = 'preference-save'; stage = 'D3'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
