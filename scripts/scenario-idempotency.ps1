#Requires -Version 7.0
<#
.SYNOPSIS
    D5 场景验收：契约版本、幂等与旧版本写入。

.DESCRIPTION
    验证 45 号施工设计 D5：
      1. 服务报告的 contract_version 与契约文件一致（1.0.0）
      2. 控制写入带陈旧 expected_version 被拒，不覆盖新值
      3. 同键同请求返回首次结果，不产生第二条资料
      4. 同键不同请求 409；缺少幂等键 400
      5. 结束后写入优先返回 session_ended，而不是版本冲突

    只使用 demo-001 与测试字符串。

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
$port = 18086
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
$oldFlag = $env:FEATURE_STABLE_IDENTITY
$proc = $null
$created = New-Object System.Collections.ArrayList
try {
    $env:GATEWAY_ADDR = "127.0.0.1:$port"
    $env:FEATURE_STABLE_IDENTITY = 'true'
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

    $v = Invoke-Api 'GET' '/version' $null
    $contractFile = Join-Path $repoRoot 'packages/contracts/openapi/openapi.yaml'
    $declared = (Select-String -Path $contractFile -Pattern '^\s+version:\s*(\d+\.\d+\.\d+)\s*$' |
        Select-Object -First 1).Matches[0].Groups[1].Value
    Check '服务报告的契约版本与文件一致' ($v.Status -eq 200 -and $v.Json.contract_version -eq $declared) ("service=" + $v.Json.contract_version + " file=" + $declared)

    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if ($sid) { [void]$created.Add($sid) }
    $hdr = @{ 'X-Watch-Session' = $sid }
    $startVersion = $r.Json.control_version

    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/controls" @{ quiet = $false; expected_version = 999 } $hdr
    Check '陈旧版本被拒' ($r.Status -eq 409 -and $r.Json.code -eq 'version_conflict') ("status=" + $r.Status)
    $r = Invoke-Api 'GET' "/v1/watch-sessions/$sid" $null $hdr
    Check '拒绝后版本未被覆盖' ($r.Json.control_version -eq $startVersion -and $r.Json.quiet -eq $true)

    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/controls" @{ quiet = $false; expected_version = $startVersion } $hdr
    Check '正确版本写入成功并递增' ($r.Status -eq 200 -and $r.Json.control_version -eq ($startVersion + 1) -and $r.Json.quiet -eq $false)
    $currentVersion = $r.Json.control_version

    # 建立身份
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sid/identity-requests" @{ display_name = '幂等测试' } $hdr
    $ch = $r.Json.challenge_id; $code = $r.Json.demo_code
    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $code }
    Check '身份建立成功' ($r.Status -eq 200 -and $r.Json.kind -eq 'verified')
    $subjectID = $r.Json.subject_id

    $prefBody = @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = '幂等测试用途' }
    $r = Invoke-Api 'POST' '/v1/preferences' $prefBody $hdr
    Check '缺少幂等键被拒' ($r.Status -eq 400 -and $r.Json.code -eq 'idempotency_key_required')
    $r = Invoke-Api 'POST' '/v1/preferences' $prefBody ($hdr + @{ 'Idempotency-Key' = 'k-1' })
    Check '首次保存 201' ($r.Status -eq 201)
    $prefID = $r.Json.preference_id
    $r = Invoke-Api 'POST' '/v1/preferences' $prefBody ($hdr + @{ 'Idempotency-Key' = 'k-1' })
    Check '同键同体重放同一对象' ($r.Status -eq 201 -and $r.Json.preference_id -eq $prefID)
    $count = Invoke-Sql ("select count(*) from app.preferences where subject_id = '$subjectID'")
    Check '重放未产生第二条资料' ($count -eq '1') ("rows=" + $count)

    $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'sound_mode'; value = @{ mode = 'text_only' }; purpose = '不同请求体' } ($hdr + @{ 'Idempotency-Key' = 'k-1' })
    Check '同键不同体 409' ($r.Status -eq 409 -and $r.Json.code -eq 'idempotency_conflict')

    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefID" $null ($hdr + @{ 'Idempotency-Key' = 'd-1' })
    Check '删除成功' ($r.Status -eq 200 -and $r.Json.state -eq 'deleted')
    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefID" $null ($hdr + @{ 'Idempotency-Key' = 'd-1' })
    Check '删除重放返回同一结果' ($r.Status -eq 200 -and $r.Json.preference_id -eq $prefID)
    $idemRows = Invoke-Sql ("select count(*) from app.idempotency_keys where scope = '{0}:preferences'" -f $subjectID)
    Check '幂等键只记录两次写意图' ($idemRows -eq '2') ("rows=" + $idemRows)

    # 结束后：状态优先于版本
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sid/end" $null $hdr
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sid/controls" @{ quiet = $true; expected_version = $currentVersion } $hdr
    Check '结束后写入返回 session_ended' ($r.Status -eq 409 -and $r.Json.code -eq 'session_ended') ("code=" + $r.Json.code)
} finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; $proc.WaitForExit(3000) | Out-Null }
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
        scenario = 'idempotency'; stage = 'D5'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
