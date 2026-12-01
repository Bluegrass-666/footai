#Requires -Version 7.0
<#
.SYNOPSIS
    D4 场景验收：快照只能由已确认事实投影，且没有用户写入路径。

.DESCRIPTION
    验证 45 号施工设计 D4：
      1. 投影单元测试通过（内部五值→线上四值；撤回/未确认不给结论）
      2. facts 只提供只读快照；POST/PUT/DELETE 不改变任何状态
      3. 未确认的快照不返回比分；未知场次返回 404
      4. 重复读取不改变版本（读操作没有副作用）

.NOTES
    退出码：0 = 全部通过；1 = 存在失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$factsPort = 18085
$factsBase = "http://127.0.0.1:$factsPort"

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2 }
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2 }

foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

# 1. 投影合同测试：这一步不需要服务
Push-Location (Join-Path $repoRoot 'services/facts')
try {
    $testOut = & go test ./internal/projection -v 2>&1
    $testCode = $LASTEXITCODE
} finally { Pop-Location }
Check '投影单元测试通过' ($testCode -eq 0) (($testOut | Out-String).Trim())
$passCount = @($testOut | Select-String '^--- PASS').Count
Check '六个投影用例全部执行' ($passCount -ge 6) ("passed=" + $passCount)

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'facts.exe') './services/facts/cmd/facts'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 facts 失败' -ForegroundColor Red; exit 2 }
} finally { Pop-Location }

function Invoke-Api {
    param([string]$Method, [string]$Uri)
    $resp = Invoke-WebRequest -Uri $Uri -Method $Method -SkipHttpErrorCheck -TimeoutSec 10
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}

$oldFacts = $env:FACTS_ADDR
$facts = $null
try {
    # 夹具自重置：demo-001 可能被上一次运行推到 confirmed，先恢复到等待态。
    Initialize-ScheduleScenario
    Reset-DemoMatchToWaiting
    $env:FACTS_ADDR = "127.0.0.1:$factsPort"
    $facts = Start-Process -FilePath (Join-Path $binRoot 'facts.exe') -PassThru -WindowStyle Hidden
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri "$factsBase/healthz" -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { $ready = $true; break }
        } catch { }
    }
    if (-not $ready) { Write-Host '[FAIL] facts 未就绪' -ForegroundColor Red; exit 2 }

    $r = Invoke-Api 'GET' "$factsBase/v1/matches/demo-001/snapshot"
    Check '等待中的快照不返回比分' ($r.Status -eq 200 -and $r.Json.state -eq 'waiting' -and $null -eq $r.Json.score_home -and $null -eq $r.Json.score_away) ("state=" + $r.Json.state)

    $v1 = $r.Json.version
    foreach ($m in @('POST', 'PUT', 'DELETE')) {
        $w = Invoke-Api $m "$factsBase/v1/matches/demo-001/snapshot"
        Check ("快照不接受 $m 写入") ($w.Status -eq 404 -or $w.Status -eq 405) ("status=" + $w.Status)
    }

    $r2 = Invoke-Api 'GET' "$factsBase/v1/matches/demo-001/snapshot"
    Check '写尝试后快照未改变' ($r2.Json.state -eq 'waiting' -and $r2.Json.version -eq $v1 -and $null -eq $r2.Json.score_home)

    $r3 = Invoke-Api 'GET' "$factsBase/v1/matches/demo-001/snapshot"
    Check '重复读取不改变版本' ($r3.Json.version -eq $v1)

    $r = Invoke-Api 'GET' "$factsBase/v1/matches/does-not-exist/snapshot"
    Check '未知场次返回 404' ($r.Status -eq 404)
} finally {
    if ($facts -and -not $facts.HasExited) { Stop-Process -Id $facts.Id -Force -ErrorAction SilentlyContinue; $facts.WaitForExit(3000) | Out-Null }
    if ($null -eq $oldFacts) { Remove-Item Env:FACTS_ADDR -ErrorAction SilentlyContinue } else { $env:FACTS_ADDR = $oldFacts }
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
        scenario = 'fact-correction'; stage = 'D4'
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
