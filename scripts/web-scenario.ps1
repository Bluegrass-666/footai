#Requires -Version 7.0
<#
.SYNOPSIS
    CP6a 场景验收：呈现模式派生、防剧透入口与窄屏大字号可用性。

.DESCRIPTION
    验证 53 号施工设计 CP6a 任务卡的 w1–w5：
      w1 进房三秒内可读到会话与控制（widget 断言 + 接口时延）
      w2 四种模式派生的控制字段正确，不改事实快照，且不产生权限 / 音频调用
      w3 切模式失败回滚：版本冲突不改字段，确定性单测覆盖回滚分支
      w4 防剧透切到 strict 后舞台状态为 quiet
      w5 200% 字号、360×640 下四模式与三件控制仍可见（widget 断言）

    脚本自己启动 gateway（18110）、facts（18111）、director（18115），
    只使用演示场次 demo-001；结束时停止本脚本启动的服务。

.PARAMETER Case
    w1..w5 或 all（默认 all）。

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$Case = 'all',
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$clientDir = Join-Path $repoRoot 'apps/companion_client'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$gatewayBase = 'http://127.0.0.1:18110'
$factsBase = 'http://127.0.0.1:18111'
$directorBase = 'http://127.0.0.1:18115'

$validCases = @('w1', 'w2', 'w3', 'w4', 'w5')
$caseList = if ($Case -eq 'all') { $validCases } else { @($Case) }
foreach ($c in $caseList) {
    if ($validCases -notcontains $c) { Write-Host ("[FAIL] 未知用例 {0}" -f $c) -ForegroundColor Red; exit 2 }
}
function Want([string]$c) { return $caseList -contains $c }

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2 }
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 flutter 命令' -ForegroundColor Red; exit 2 }

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    foreach ($svc in @(
            @{ name = 'gateway'; pkg = './services/gateway/cmd/gateway' },
            @{ name = 'web-facts'; pkg = './services/facts/cmd/facts' },
            @{ name = 'web-director'; pkg = './services/director/cmd/director' })) {
        & go build -o (Join-Path $binRoot ($svc.name + '.exe')) $svc.pkg
        if ($LASTEXITCODE -ne 0) { Write-Host ('[FAIL] 构建 {0} 失败' -f $svc.name) -ForegroundColor Red; exit 2 }
    }
} finally { Pop-Location }

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Case, [string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Case = $Case; Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0} {1}' -f $Case, $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0} {1}  {2}' -f $Case, $Name, $Detail) -ForegroundColor Red }
}

function Invoke-Api {
    param([string]$Base, [string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers)
    $params = @{ Uri = ($Base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 15 }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress)
    }
    if ($null -ne $Headers) { $params['Headers'] = $Headers }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}

function Wait-Healthy {
    param([string]$Base, [string]$Name)
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($Base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return }
        } catch { }
    }
    throw ("{0} 未在 15 秒内就绪" -f $Name)
}

function Start-Svc {
    param([string]$Name, [hashtable]$EnvVars, [string]$Base)
    foreach ($k in $EnvVars.Keys) { Set-Item -Path ('Env:' + $k) -Value $EnvVars[$k] }
    $p = Start-Process -FilePath (Join-Path $binRoot ($Name + '.exe')) -PassThru -WindowStyle Hidden
    Wait-Healthy -Base $Base -Name $Name
    return $p
}

function Stop-Svc { param($Proc) if ($null -ne $Proc -and -not $Proc.HasExited) { Stop-Process -Id $Proc.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 300 } }

function Test-Flutter {
    param([string]$Pattern, [string[]]$Files)
    Push-Location $clientDir
    try {
        $flutterArgs = @('test', '--plain-name', $Pattern) + $Files
        & flutter @flutterArgs *> $null
        return ($LASTEXITCODE -eq 0)
    } finally { Pop-Location }
}

$script:created = New-Object System.Collections.ArrayList
$oldEnv = @{}
foreach ($k in @('GATEWAY_ADDR', 'FACTS_ADDR', 'DIRECTOR_ADDR', 'FACTS_BASE_URL', 'GATEWAY_BASE_URL')) {
    $oldEnv[$k] = (Get-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue).Value
}
$procs = @()
try {
    $procs += Start-Svc -Name 'gateway' -Base $gatewayBase -EnvVars @{ GATEWAY_ADDR = '127.0.0.1:18110' }
    $procs += Start-Svc -Name 'web-facts' -Base $factsBase -EnvVars @{ FACTS_ADDR = '127.0.0.1:18111' }
    $procs += Start-Svc -Name 'web-director' -Base $directorBase -EnvVars @{
        DIRECTOR_ADDR = '127.0.0.1:18115'; FACTS_BASE_URL = $factsBase; GATEWAY_BASE_URL = $gatewayBase
    }

    $r = Invoke-Api -Base $gatewayBase -Method POST -Path '/v1/watch-sessions' -Body @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    if (-not $sid) { throw ('创建演示会话失败：状态 {0}' -f $r.Status) }
    [void]$script:created.Add($sid)
    $hdr = @{ 'X-Watch-Session' = $sid }
    $s = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr

    if (Want 'w1') {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $read = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        $sw.Stop()
        Check 'w1' '进房会话可读且在 3 秒内' ($read.Status -eq 200 -and $sw.ElapsedMilliseconds -lt 3000) ('状态 {0} 耗时 {1}ms' -f $read.Status, $sw.ElapsedMilliseconds)
        Check 'w1' '会话返回控制版本与防剧透档位' ($null -ne $s.Json.control_version -and -not [string]::IsNullOrWhiteSpace($s.Json.spoiler_mode)) ('档位 {0}' -f $s.Json.spoiler_mode)
        Check 'w1' '进房第一帧就有模式与三件控制（widget 断言）' (Test-Flutter -Pattern '房间页：3 秒内可读到比赛、模式与结束入口' -Files @('test/widget_test.dart')) '见 widget_test.dart'
    }

    if (Want 'w2') {
        $before = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        $modes = @(
            @{ name = 'text_first'; quiet = $true; lowMotion = $true },
            @{ name = 'quiet'; quiet = $true; lowMotion = $null },
            @{ name = 'compact'; quiet = $false; lowMotion = $false },
            @{ name = 'stage'; quiet = $false; lowMotion = $false }
        )
        foreach ($m in $modes) {
            $body = @{ quiet = $m.quiet }
            if ($null -ne $m.lowMotion) { $body['low_motion'] = $m.lowMotion }
            $body['expected_version'] = $s.Json.control_version
            $p = Invoke-Api -Base $gatewayBase -Method PATCH -Path ("/v1/watch-sessions/$sid/controls") -Body $body -Headers $hdr
            if ($p.Status -ne 200) {
                Check 'w2' ("模式 {0} 写入成功" -f $m.name) $false ('状态 {0}' -f $p.Status)
                continue
            }
            $s = $p
            $quietOk = ([bool]$p.Json.quiet -eq $m.quiet)
            $motionOk = if ($null -eq $m.lowMotion) { $true } else { ([bool]$p.Json.low_motion -eq $m.lowMotion) }
            Check 'w2' ("模式 {0} 派生字段正确" -f $m.name) ($quietOk -and $motionOk) ('quiet={0} low_motion={1}' -f $p.Json.quiet, $p.Json.low_motion)
        }
        $after = Invoke-Api -Base $factsBase -Method GET -Path '/v1/matches/demo-001/snapshot'
        Check 'w2' '切模式不改事实快照版本' ($before.Json.version -eq $after.Json.version) ('{0} -> {1}' -f $before.Json.version, $after.Json.version)
        Check 'w2' '切模式只有控制与舞台两个出口（无权限 / 音频调用）' (Test-Flutter -Pattern '只有控制与舞台两个出口' -Files @('test/mode_switch_test.dart')) '见 mode_switch_test.dart'
    }

    if (Want 'w3') {
        $cur = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        $conflict = Invoke-Api -Base $gatewayBase -Method PATCH -Path ("/v1/watch-sessions/$sid/controls") -Body @{ quiet = $true; expected_version = 999 } -Headers $hdr
        Check 'w3' '旧版本写入返回 409' ($conflict.Status -eq 409) ('状态 {0}' -f $conflict.Status)
        $after = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        Check 'w3' '冲突后会话字段未被改动' (($after.Json.quiet -eq $cur.Json.quiet) -and ($after.Json.control_version -eq $cur.Json.control_version)) ('版本 {0}' -f $after.Json.control_version)
        Check 'w3' '失败回滚到原模式与舞台（确定性单测）' (Test-Flutter -Pattern '回滚' -Files @('test/mode_switch_test.dart')) '见 mode_switch_test.dart'
    }

    if (Want 'w4') {
        $fresh = Invoke-Api -Base $gatewayBase -Method GET -Path ("/v1/watch-sessions/$sid") -Headers $hdr
        $p = Invoke-Api -Base $gatewayBase -Method PATCH -Path ("/v1/watch-sessions/$sid/controls") -Body @{ spoiler_mode = 'strict'; expected_version = $fresh.Json.control_version } -Headers $hdr
        Check 'w4' '防剧透切到 strict' ($p.Status -eq 200 -and $p.Json.spoiler_mode -eq 'strict') ('状态 {0} 档位 {1}' -f $p.Status, $p.Json.spoiler_mode)
        $g = Invoke-Api -Base $directorBase -Method GET -Path ("/v1/watch-sessions/$sid/stage") -Headers $hdr
        Check 'w4' '严格保护下舞台状态为 quiet' ($g.Status -eq 200 -and $g.Json.state -eq 'quiet') ('状态 {0}' -f $g.Json.state)
    }

    if (Want 'w5') {
        Check 'w5' '360×640、200% 字号下四模式与三件控制仍可见' (Test-Flutter -Pattern '200% 字号' -Files @('test/match_room_test.dart')) '见 match_room_test.dart'
    }
} finally {
    foreach ($p in $procs) { Stop-Svc -Proc $p }
    foreach ($k in $oldEnv.Keys) {
        if ($null -eq $oldEnv[$k]) { Remove-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue } else { Set-Item -Path ('Env:' + $k) -Value $oldEnv[$k] }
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
        scenario = 'web'; stage = 'CP6a'; cases = $caseList
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
