#Requires -Version 7.0
<#
.SYNOPSIS
    W2-A 场景验收：身份确认与恢复的失败尝试限制。

.DESCRIPTION
    验证 58 号施工设计 W2-A：
      1. 身份确认挑战 5 次失败后作废，正确码也不能再用
      2. 作废后同一会话 15 分钟冷却，发起与确认返回 429 与 Retry-After
      3. 冷却期满可重新发起并成功确认
      4. 恢复开始连续 5 次失败后锁定，正确码同样返回 429
      5. 冷却期满可恢复；成功不泄露显示名或主体标识

    只使用 demo-001 与合成字符串。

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
$port = 18089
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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0026'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0026；先运行 docker compose run --rm migrate' -ForegroundColor Red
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
    return [pscustomobject]@{
        Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content
        RetryAfter = [string]($resp.Headers['Retry-After'] | Select-Object -First 1)
    }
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

    # 会话 A：身份确认尝试限制
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sidA = $r.Json.session_id; if ($sidA) { [void]$created.Add($sidA) }
    $hdrA = @{ 'X-Watch-Session' = $sidA }

    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidA/identity-requests" @{ display_name = '尝试限制' } $hdrA
    $ch = $r.Json.challenge_id; $code = $r.Json.demo_code
    Check '发起身份挑战' ($r.Status -eq 201 -and $ch -and $code)

    $wrong = '000000'; if ($code -eq $wrong) { $wrong = '111111' }
    $allFourHundred = $true
    for ($i = 0; $i -lt 5; $i++) {
        $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $wrong }
        if ($r.Status -ne 400 -or $r.Json.code -ne 'invalid_code') { $allFourHundred = $false }
    }
    Check '5 次错误码均为 invalid_code' $allFourHundred

    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $code }
    Check '冷却期正确码返回 429' ($r.Status -eq 429 -and $r.Json.code -eq 'too_many_attempts')

    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidA/identity-requests" @{ display_name = '尝试限制' } $hdrA
    Check '冷却期发起返回 429' ($r.Status -eq 429 -and $r.Json.code -eq 'too_many_attempts')
    Check '冷却响应带 Retry-After' (-not [string]::IsNullOrWhiteSpace($r.RetryAfter))
    Check '冷却响应不泄露资料' ([string]::IsNullOrEmpty([string]$r.Json.display_name) -and [string]::IsNullOrEmpty([string]$r.Json.subject_id))

    Invoke-Sql ("update app.auth_attempts set locked_until = now() - interval '1 second' where session_id = '$sidA' and kind = 'identity'") | Out-Null
    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $code }
    Check '冷却期满原挑战仍不可用' ($r.Status -eq 400 -and $r.Json.code -eq 'invalid_code')
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidA/identity-requests" @{ display_name = '尝试限制' } $hdrA
    Check '冷却期满可重新发起' ($r.Status -eq 201 -and $r.Json.challenge_id)
    $ch2 = $r.Json.challenge_id; $code2 = $r.Json.demo_code
    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch2" @{ code = $code2 }
    Check '冷却期满确认成功' ($r.Status -eq 200 -and $r.Json.kind -eq 'verified')
    $subjectID = $r.Json.subject_id

    # 会话 B：恢复码尝试限制
    $r = Invoke-Api 'POST' '/v1/subjects/me/recovery/codes' $null $hdrA
    Check '生成恢复码' ($r.Status -eq 201 -and $r.Json.code.Length -eq 8)
    $recoveryCode = $r.Json.code

    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sidB = $r.Json.session_id; if ($sidB) { [void]$created.Add($sidB) }
    $hdrB = @{ 'X-Watch-Session' = $sidB }
    $wrongRecovery = '99999999'; if ($recoveryCode -eq $wrongRecovery) { $wrongRecovery = '88888888' }

    $allRecoveryRejected = $true
    for ($i = 0; $i -lt 5; $i++) {
        $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/start" @{ subject_id = $subjectID; code = $wrongRecovery } $hdrB
        if ($r.Status -ne 400 -or $r.Json.code -ne 'invalid_recovery_code') { $allRecoveryRejected = $false }
    }
    Check '5 次错误恢复码均为 400' $allRecoveryRejected

    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/start" @{ subject_id = $subjectID; code = $recoveryCode } $hdrB
    Check '恢复锁定后正确码返回 429' ($r.Status -eq 429 -and $r.Json.code -eq 'too_many_attempts')
    Check '恢复锁定带 Retry-After' (-not [string]::IsNullOrWhiteSpace($r.RetryAfter))
    Check '恢复锁定响应不预览' ([string]::IsNullOrEmpty([string]$r.Json.display_name) -and [string]::IsNullOrEmpty([string]$r.Json.subject_id))

    Invoke-Sql ("update app.auth_attempts set locked_until = now() - interval '1 second' where session_id = '$sidB' and kind = 'recovery'") | Out-Null
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/start" @{ subject_id = $subjectID; code = $recoveryCode } $hdrB
    Check '冷却期满恢复开始成功' ($r.Status -eq 202 -and $r.Json.challenge_id)
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/confirm" @{ challenge_id = $r.Json.challenge_id } $hdrB
    Check '恢复确认挂接同一主体' ($r.Status -eq 200 -and $r.Json.subject_id -eq $subjectID)
} finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; $proc.WaitForExit(3000) | Out-Null }
    if ($null -eq $oldAddr) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldAddr }
    if ($null -eq $oldStable) { Remove-Item Env:FEATURE_STABLE_IDENTITY -ErrorAction SilentlyContinue } else { $env:FEATURE_STABLE_IDENTITY = $oldStable }
    if ($null -eq $oldRecovery) { Remove-Item Env:FEATURE_IDENTITY_RECOVERY -ErrorAction SilentlyContinue } else { $env:FEATURE_IDENTITY_RECOVERY = $oldRecovery }
    if ($created.Count -gt 0) {
        $ids = ($created | ForEach-Object { "'$_'" }) -join ','
        try {
            Invoke-Sql ("delete from app.subjects where subject_id in (select subject_id from app.watch_sessions where session_id in ($ids) and subject_id is not null)") | Out-Null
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
        scenario = 'identity-attempts'; stage = 'W2-A'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
