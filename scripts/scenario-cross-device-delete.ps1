#Requires -Version 7.0
<#
.SYNOPSIS
    D6 场景验收：跨设备删除传播。

.DESCRIPTION
    验证 45 号施工设计 D6：
      1. 两台设备恢复为同一主体后，一端删除的资料在另一端立即停止引用
      2. 墓碑只写一条，重复删除不产生第二次副作用
      3. 共同记录与偏好走同一条传播路径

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
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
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
    $sidA = $r.Json.session_id; if ($sidA) { [void]$created.Add($sidA) }
    $hdrA = @{ 'X-Watch-Session' = $sidA }
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidA/identity-requests" @{ display_name = '跨设备' } $hdrA
    $ch = $r.Json.challenge_id; $code = $r.Json.demo_code
    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $code }
    Check 'A 建立身份' ($r.Status -eq 200 -and $r.Json.kind -eq 'verified')
    $subjectID = $r.Json.subject_id

    $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = '跨设备删除' } ($hdrA + @{ 'Idempotency-Key' = 'cd-p1' })
    $prefID = $r.Json.preference_id
    $r = Invoke-Api 'POST' '/v1/shared-records' @{ match_id = 'demo-001'; summary = '跨设备删除的共同记录' } ($hdrA + @{ 'Idempotency-Key' = 'cd-r1' })
    $recID = $r.Json.record_id
    Check 'A 准备偏好与共同记录' ($prefID -and $recID)

    $r = Invoke-Api 'POST' '/v1/subjects/me/recovery/codes' $null $hdrA
    $recoveryCode = $r.Json.code

    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sidB = $r.Json.session_id; if ($sidB) { [void]$created.Add($sidB) }
    $hdrB = @{ 'X-Watch-Session' = $sidB }
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/start" @{ subject_id = $subjectID; code = $recoveryCode } $hdrB
    $challenge = $r.Json.challenge_id
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidB/recovery/confirm" @{ challenge_id = $challenge } $hdrB
    Check 'B 恢复为同一主体' ($r.Status -eq 200 -and $r.Json.subject_id -eq $subjectID)

    # B 删除偏好，A 立即看不到
    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefID" $null ($hdrB + @{ 'Idempotency-Key' = 'cd-del-b' })
    Check 'B 删除偏好' ($r.Status -eq 200 -and $r.Json.state -eq 'deleted')
    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdrA
    Check 'A 立即看不到偏好' ($r.Status -eq 200 -and @($r.Json.preferences).Count -eq 0)
    $r = Invoke-Api 'PATCH' "/v1/preferences/$prefID" @{ state = 'active' } $hdrA
    Check 'A 无法恢复' ($r.Status -eq 410 -and $r.Json.code -eq 'object_deleted')
    $tombP = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'preference' and object_id = '$prefID'")
    Check '偏好墓碑恰好一条' ($tombP -eq '1')

    # A 删除共同记录，B 立即看不到；重复删除幂等
    $r = Invoke-Api 'DELETE' "/v1/shared-records/$recID" $null ($hdrA + @{ 'Idempotency-Key' = 'cd-del-a' })
    Check 'A 删除共同记录' ($r.Status -eq 200 -and $r.Json.state -eq 'deleted')
    $r = Invoke-Api 'GET' '/v1/shared-records' $null $hdrB
    Check 'B 立即看不到共同记录' ($r.Status -eq 200 -and @($r.Json.shared_records).Count -eq 0)
    $r = Invoke-Api 'DELETE' "/v1/shared-records/$recID" $null ($hdrB + @{ 'Idempotency-Key' = 'cd-del-b2' })
    Check '重复删除返回同一记录' ($r.Status -eq 200 -and $r.Json.record_id -eq $recID)
    $tombR = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'shared_record' and object_id = '$recID'")
    Check '共同记录墓碑恰好一条' ($tombR -eq '1')

    $r = Invoke-Api 'GET' "/v1/watch-sessions/$sidA" $null $hdrA
    Check 'A 会话仍可用' ($r.Status -eq 200 -and $r.Json.state -eq 'active')
    $r = Invoke-Api 'GET' "/v1/watch-sessions/$sidB" $null $hdrB
    Check 'B 会话仍可用' ($r.Status -eq 200 -and $r.Json.state -eq 'active')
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
        scenario = 'cross-device-delete'; stage = 'D6'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
