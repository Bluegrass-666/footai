#Requires -Version 7.0
<#
.SYNOPSIS
    D3 场景验收：资料删除先立屏障，再传播到所有入口。

.DESCRIPTION
    验证 45 号施工设计 D3 的删除语义：
      1. 删除偏好前先写墓碑；列表与更新同时停止引用
      2. 重复删除幂等，墓碑不重复
      3. 已删除对象不可恢复；其它资料不受影响
      4. 注销身份后主体与资料消失，会话仍可作为访客继续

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
$port = 18082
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

    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if ($sid) { [void]$created.Add($sid) }
    $hdr = @{ 'X-Watch-Session' = $sid }

    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sid/identity-requests" @{ display_name = '删除测试' } $hdr
    $ch = $r.Json.challenge_id; $code = $r.Json.demo_code
    $r = Invoke-Api 'POST' "/v1/identity-confirmations/$ch" @{ code = $code }
    Check '建立可管理身份' ($r.Status -eq 200 -and $r.Json.kind -eq 'verified')
    $subjectID = $r.Json.subject_id

    $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = '待删除' } ($hdr + @{ 'Idempotency-Key' = 'a-1' })
    $prefA = $r.Json.preference_id
    $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'sound_mode'; value = @{ mode = 'text_only' }; purpose = '保留' } ($hdr + @{ 'Idempotency-Key' = 'b-1' })
    $prefB = $r.Json.preference_id
    Check '准备两条偏好' ($prefA -and $prefB -and $prefA -ne $prefB)

    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefA" $null ($hdr + @{ 'Idempotency-Key' = 'del-a' })
    Check '删除 A 返回 deleted' ($r.Status -eq 200 -and $r.Json.state -eq 'deleted')
    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdr
    Check '列表只剩 B' ($r.Status -eq 200 -and @($r.Json.preferences).Count -eq 1 -and $r.Json.preferences[0].preference_id -eq $prefB)

    $tomb = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'preference' and object_id = '$prefA'")
    Check '删除前已写墓碑' ($tomb -eq '1') ("tombstones=" + $tomb)

    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefA" $null ($hdr + @{ 'Idempotency-Key' = 'del-a' })
    Check '重复删除返回同一结果' ($r.Status -eq 200 -and $r.Json.preference_id -eq $prefA)
    $tomb2 = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'preference' and object_id = '$prefA'")
    Check '墓碑不重复' ($tomb2 -eq '1')

    $r = Invoke-Api 'PATCH' "/v1/preferences/$prefA" @{ state = 'active' } $hdr
    Check '已删除偏好不可恢复' ($r.Status -eq 410 -and $r.Json.code -eq 'object_deleted')

    $r = Invoke-Api 'DELETE' "/v1/preferences/$prefB" $null ($hdr + @{ 'Idempotency-Key' = 'del-b' })
    Check '删除 B 成功' ($r.Status -eq 200 -and $r.Json.state -eq 'deleted')
    $r = Invoke-Api 'GET' '/v1/preferences' $null $hdr
    Check '列表清空' ($r.Status -eq 200 -and @($r.Json.preferences).Count -eq 0)

    # 注销身份：主体与资料一起消失
    $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'quiet_default'; value = @{ quiet = $true }; purpose = '注销前保存' } ($hdr + @{ 'Idempotency-Key' = 'c-1' })
    Check '注销前再存一条' ($r.Status -eq 201)
    $r = Invoke-Api 'DELETE' '/v1/subjects/me' $null ($hdr + @{ 'Idempotency-Key' = 'close-1' })
    Check '注销返回 closed' ($r.Status -eq 200 -and $r.Json.state -eq 'closed')
    $subj = Invoke-Sql ("select count(*) from app.subjects where subject_id = '$subjectID'")
    $prefs = Invoke-Sql ("select count(*) from app.preferences where subject_id = '$subjectID'")
    $subjTomb = Invoke-Sql ("select count(*) from app.privacy_tombstones where object_type = 'identity_subject' and object_id = '$subjectID'")
    Check '主体已删除' ($subj -eq '0') ("subjects=" + $subj)
    Check '资料已删除' ($prefs -eq '0') ("preferences=" + $prefs)
    Check '注销留下墓碑' ($subjTomb -eq '1')

    $r = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    Check '注销后 /me 不可用' ($r.Status -eq 403 -and $r.Json.code -eq 'identity_required')

    # 会话仍可作为访客继续
    $r = Invoke-Api 'GET' "/v1/watch-sessions/$sid" $null $hdr
    Check '原会话仍可读取（访客）' ($r.Status -eq 200 -and $r.Json.state -eq 'active')

    # 尝试计数随会话删除级联清理（W2-A / 0026）
    Invoke-Sql ("insert into app.auth_attempts (session_id, kind, failures) values ('$sid', 'identity', 2)") | Out-Null
    Invoke-Sql ("delete from app.watch_sessions where session_id = '$sid'") | Out-Null
    $attemptsLeft = Invoke-Sql ("select count(*) from app.auth_attempts where session_id = '$sid'")
    Check '会话删除后尝试计数级联清理' ($attemptsLeft -eq '0') ("auth_attempts=" + $attemptsLeft)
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
        scenario = 'deletion'; stage = 'D3'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
