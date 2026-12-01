#Requires -Version 7.0
<#
.SYNOPSIS
    D6 场景验收：共享显示只返回公开字段。

.DESCRIPTION
    验证 45 号施工设计 D6：
      1. 共享显示下，会话响应只含公开与低敏感字段（无 last_seen_at/subject_kind/时间线）
      2. 偏好、主体、观察在共享显示下被服务端拒绝
      3. 响应体不出现偏好用途、共同记录摘要或显示名
      4. 切回个人后恢复完整字段与资料访问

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
$port = 18087
$base = "http://127.0.0.1:$port"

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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0009'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0009；先运行 docker compose run --rm migrate' -ForegroundColor Red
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
    $params = @{ Uri = ($base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 10; Headers = $Headers }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress -Depth 5)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content }
}

$oldAddr = $env:GATEWAY_ADDR
$oldStable = $env:FEATURE_STABLE_IDENTITY
$oldRecovery = $env:FEATURE_IDENTITY_RECOVERY
$proc = $null
$created = New-Object System.Collections.ArrayList
try {
    $env:GATEWAY_ADDR = "127.0.0.1:$port"
    $env:FEATURE_STABLE_IDENTITY = 'true'
    $env:FEATURE_IDENTITY_RECOVERY = 'true'
    $proc = Start-Process -FilePath (Join-Path $binRoot 'gateway.exe') -PassThru -WindowStyle Hidden
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { $ready = $true; break }
        } catch { }
    }
    if (-not $ready) { Write-Host '[FAIL] gateway 未就绪' -ForegroundColor Red; exit 2 }

    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if ($sid) { [void]$created.Add($sid) }
    $hdr = @{ 'X-Watch-Session' = $sid }

    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sid/identity-requests" @{ display_name = '共享测试' } $hdr
    $ch = $r.Json.challenge_id; $code = $r.Json.demo_code
    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $code }
    Check '建立身份' ($r.Status -eq 200 -and $r.Json.kind -eq 'verified')

    $prefText = '大屏不应出现的偏好用途'
    $recordText = '大屏不应出现的共同记录'
    $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = $prefText } ($hdr + @{ 'Idempotency-Key' = 'sd-p1' })
    Check '准备偏好' ($r.Status -eq 201)
    $r = Invoke-Api 'POST' '/v1/shared-records' @{ match_id = 'demo-001'; summary = $recordText } ($hdr + @{ 'Idempotency-Key' = 'sd-r1' })
    Check '准备共同记录' ($r.Status -eq 201)

    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/environment" @{ display_mode = 'shared' } $hdr
    Check '切到共享显示' ($r.Status -eq 200 -and $r.Json.display_mode -eq 'shared')

    $r = Invoke-Api 'GET' "/v1/watch-sessions/$sid" $null $hdr
    Check '共享下会话仍可读' ($r.Status -eq 200)
    Check '共享投影不含 last_seen_at' ($r.Raw -notmatch 'last_seen_at')
    Check '共享投影不含 subject_kind' ($r.Raw -notmatch 'subject_kind')
    Check '共享投影不含时间线字段' (($r.Raw -notmatch 'started_at') -and ($r.Raw -notmatch 'ended_at'))
    Check '共享投影仍含控制与期限' (($r.Raw -match 'control_version') -and ($r.Raw -match 'retained_until'))

    # 写入型响应也不能把主体信息带回共享设备。
    $w = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/controls" @{ quiet = $true } $hdr
    Check '共享下改控制的响应同样走白名单' (
        $w.Status -eq 200 -and
        ($w.Raw -notmatch 'subject_kind') -and
        ($w.Raw -notmatch 'last_seen_at') -and
        ($w.Raw -match 'spoiler_mode')
    )

    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdr
    Check '共享下偏好被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'unauthorized_scope')
    $r = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    Check '共享下主体被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'unauthorized_scope')
    $r = Invoke-Api 'GET' "/v1/watch-sessions/$sid/observations" $null $hdr
    Check '共享下观察被拒' ($r.Status -eq 403)
    $r = Invoke-Api 'GET' '/v1/shared-records' $null $hdr
    Check '共享下共同记录被拒' ($r.Status -eq 403)

    $sessionRaw = (Invoke-Api 'GET' "/v1/watch-sessions/$sid" $null $hdr).Raw
    Check '共享响应不含私人文本或显示名' (
        ($sessionRaw -notmatch '共享测试') -and
        ($sessionRaw -notmatch '大屏不应出现')
    )

    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/environment" @{ display_mode = 'personal' } $hdr
    Check '切回个人显示' ($r.Status -eq 200)
    $r = Invoke-Api 'GET' "/v1/watch-sessions/$sid" $null $hdr
    Check '个人显示恢复完整字段' (($r.Raw -match 'last_seen_at') -and ($r.Raw -match 'subject_kind'))
    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdr
    Check '个人显示可读偏好' ($r.Status -eq 200 -and @($r.Json.preferences).Count -eq 1)
    $r = Invoke-Api 'GET' '/v1/shared-records' $null $hdr
    Check '个人显示可读共同记录' ($r.Status -eq 200 -and @($r.Json.shared_records).Count -eq 1)
} finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; $proc.WaitForExit(3000) | Out-Null }
    if ($null -eq $oldAddr) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldAddr }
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
        scenario = 'shared-display'; stage = 'D6'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
