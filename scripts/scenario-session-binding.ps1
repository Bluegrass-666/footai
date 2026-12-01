#Requires -Version 7.0
<#
.SYNOPSIS
    W2-B/C 场景验收：会话控制与整场删除的凭据绑定。

.DESCRIPTION
    验证 require-session-header：
      1. 控制类端点缺 X-Watch-Session → 400 session_required，状态不变
      2. 请求头与路径不一致 → 404 session_not_found，目标会话不变
      3. 头与路径一致 → 写入成功、控制版本推进
      4. 共享显示带正确头仍可结束
      5. 删除端点缺头 → 400；头与体不一致 → 404；两者都不建立墓碑
      6. 访客带一致的头与体可以删除自己的本场

    只使用 demo-001 与合成会话。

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
$gwPort = 18086
$privacyPort = 18087
$gwBase = "http://127.0.0.1:$gwPort"
$privacyBase = "http://127.0.0.1:$privacyPort"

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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0005'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0005；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'gateway.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 gateway 失败' -ForegroundColor Red; exit 2 }
    & go build -o (Join-Path $binRoot 'privacy.exe') './services/privacy/cmd/privacy'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 privacy 失败' -ForegroundColor Red; exit 2 }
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
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content }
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
$oldPrivacy = $env:PRIVACY_ADDR
$gw = $null; $privacy = $null
$created = New-Object System.Collections.ArrayList
try {
    $env:PRIVACY_ADDR = "127.0.0.1:$privacyPort"
    $privacy = Start-Process -FilePath (Join-Path $binRoot 'privacy.exe') -PassThru -WindowStyle Hidden
    $env:GATEWAY_ADDR = "127.0.0.1:$gwPort"
    $gw = Start-Process -FilePath (Join-Path $binRoot 'gateway.exe') -PassThru -WindowStyle Hidden
    if (-not (Wait-Healthy "$privacyBase/healthz") -or -not (Wait-Healthy "$gwBase/healthz")) {
        Write-Host '[FAIL] 服务未就绪' -ForegroundColor Red; exit 2
    }

    function New-Session {
        $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
        if ($r.Status -ne 201) { throw ('创建会话失败: ' + $r.Status) }
        $id = $r.Json.session_id
        [void]$created.Add($id)
        return $id
    }

    $sidA = New-Session; $hdrA = @{ 'X-Watch-Session' = $sidA }
    $sidB = New-Session; $hdrB = @{ 'X-Watch-Session' = $sidB }
    $sidC = New-Session; $hdrC = @{ 'X-Watch-Session' = $sidC }
    $sidD = New-Session; $hdrD = @{ 'X-Watch-Session' = $sidD }

    # 1. 缺头
    $beforeA0 = Invoke-Api 'GET' "/v1/watch-sessions/$sidA" $null $hdrA
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sidA/controls" @{ quiet = $false }
    Check '缺头返回 400' ($r.Status -eq 400 -and $r.Json.code -eq 'session_required') ("status=" + $r.Status)
    $s = Invoke-Api 'GET' "/v1/watch-sessions/$sidA" $null $hdrA
    Check '缺头未写入' ($s.Json.control_version -eq $beforeA0.Json.control_version) ("version=" + $s.Json.control_version)

    # 2. 头与路径不一致
    $beforeB = Invoke-Api 'GET' "/v1/watch-sessions/$sidB" $null $hdrB
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sidB/controls" @{ quiet = $false } $hdrA
    Check '头与路径不一致返回 404' ($r.Status -eq 404 -and $r.Json.code -eq 'session_not_found') ("status=" + $r.Status)
    $afterB = Invoke-Api 'GET' "/v1/watch-sessions/$sidB" $null $hdrB
    Check '不一致未写入 B' ($afterB.Json.control_version -eq $beforeB.Json.control_version) ("version=" + $afterB.Json.control_version)

    # 3. 一致
    $beforeA = Invoke-Api 'GET' "/v1/watch-sessions/$sidA" $null $hdrA
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sidA/controls" @{ quiet = $true } $hdrA
    Check '一致时写入成功并推进版本' ($r.Status -eq 200 -and $r.Json.quiet -eq $true -and $r.Json.control_version -eq ($beforeA.Json.control_version + 1))

    # 4. 共享显示仍可结束
    $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$sidC/environment" @{ display_mode = 'shared' } $hdrC
    Check '切到共享显示' ($r.Status -eq 200 -and $r.Json.display_mode -eq 'shared')
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sidC/end" $null $hdrC
    Check '共享显示带正确头可结束' ($r.Status -eq 200 -and $r.Json.state -eq 'ended') ("status=" + $r.Status)

    # 5. 删除缺头
    $r = Invoke-Api -Base $privacyBase 'POST' '/v1/privacy/deletions' @{ session_id = $sidD }
    Check '删除缺头返回 400' ($r.Status -eq 400 -and $r.Json.code -eq 'session_required') ("status=" + $r.Status)
    $tomb = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'watch_session' and object_id = '$sidD'")
    Check '缺头不建立墓碑' ($tomb -eq '0') ("tombstones=" + $tomb)

    # 6. 删除头与体不一致
    $r = Invoke-Api -Base $privacyBase 'POST' '/v1/privacy/deletions' @{ session_id = $sidD } $hdrA
    Check '删除头与体不一致返回 404' ($r.Status -eq 404 -and $r.Json.code -eq 'session_not_found') ("status=" + $r.Status)
    $tomb = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'watch_session' and object_id = '$sidD'")
    Check '不一致不建立墓碑' ($tomb -eq '0') ("tombstones=" + $tomb)

    # 7. 访客删除自己的本场
    $r = Invoke-Api -Base $privacyBase 'POST' '/v1/privacy/deletions' @{ session_id = $sidD } $hdrD
    Check '访客可删除自己的本场' ($r.Status -eq 200 -and $r.Json.session_id -eq $sidD) ("status=" + $r.Status)
    $tomb = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'watch_session' and object_id = '$sidD'")
    Check '删除时先立墓碑' ($tomb -eq '1') ("tombstones=" + $tomb)
} finally {
    if ($gw -and -not $gw.HasExited) { Stop-Process -Id $gw.Id -Force -ErrorAction SilentlyContinue; $gw.WaitForExit(3000) | Out-Null }
    if ($privacy -and -not $privacy.HasExited) { Stop-Process -Id $privacy.Id -Force -ErrorAction SilentlyContinue; $privacy.WaitForExit(3000) | Out-Null }
    if ($null -eq $oldGw) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldGw }
    if ($null -eq $oldPrivacy) { Remove-Item Env:PRIVACY_ADDR -ErrorAction SilentlyContinue } else { $env:PRIVACY_ADDR = $oldPrivacy }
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
        scenario = 'session-binding'; stage = 'W2-B/C'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
