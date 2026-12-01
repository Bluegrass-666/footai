#Requires -Version 5.1
<#
.SYNOPSIS
    运行工程 Evals：启动依赖服务 → 执行确定性用例 → 输出报告 → 停止服务。

.DESCRIPTION
    只跑确定性判定（57 号 §2 第一层离线/集成），不调用任何模型或外部供应商。

    行为约束：
      · 使用 .env.local 启动 facts / gateway / privacy，结束后一律停止
      · 用例只含合成材料（demo-001 演示场次）
      · P0 / P1 失败或基线覆盖缺失 → 退出码 1
      · 报告写入 docs/acceptance/evals-<日期>.json

.PARAMETER ReportPath
    报告输出路径，默认 docs/acceptance/evals-<yyyyMMdd>.json

.EXAMPLE
    pwsh scripts/run-evals.ps1

.NOTES
    退出码：0 = 全通过；1 = 存在阻断；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
New-Item -ItemType Directory -Force -Path $binRoot | Out-Null

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red
    exit 2
}
if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red
    exit 2
}

# 注入本机变量（不打印值）
foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

Push-Location $repoRoot
try {
    Write-Host '构建被测服务与 runner ...' -ForegroundColor Cyan
    $targets = @{
        'facts'     = './services/facts/cmd/facts'
        'gateway'   = './services/gateway/cmd/gateway'
        'privacy'   = './services/privacy/cmd/privacy'
        'companion' = './services/companion/cmd/companion'
        'evals'     = './packages/evaluation/runner'
    }
    foreach ($name in $targets.Keys) {
        & go build -o (Join-Path $binRoot ($name + '.exe')) $targets[$name]
        if ($LASTEXITCODE -ne 0) {
            Write-Host ("[FAIL] 构建 {0} 失败" -f $name) -ForegroundColor Red
            exit 1
        }
    }

    $procs = @()
    # CP4b：关系用例需要身份与召回同时打开；只影响本次进程，不改任何文件里的默认值。
    $oldIdentity = $env:FEATURE_STABLE_IDENTITY
    $oldRelationship = $env:FEATURE_RELATIONSHIP_MEMORY
    $oldVoice = $env:VOICE_CAPABILITY
    $env:FEATURE_STABLE_IDENTITY = 'true'
    $env:FEATURE_RELATIONSHIP_MEMORY = 'true'
    # 评测前置：CTRL-TEXT-001 断言"能力不存在时不假装支持"。
    # 声音默认值已改为 local（2026-11-30），这里固定为 off，避免用例随默认值漂移。
    $env:VOICE_CAPABILITY = 'off'
    # companion 需要生成桩与两个依赖地址；必须在起进程之前设好。
    $oldCompanion = @{
        COMPANION_ADDR        = $env:COMPANION_ADDR
        COMPANION_GATEWAY_URL = $env:COMPANION_GATEWAY_URL
        COMPANION_FACTS_URL   = $env:COMPANION_FACTS_URL
        COMPANION_LLM_MODE    = $env:COMPANION_LLM_MODE
    }
    $env:COMPANION_ADDR = '127.0.0.1:8082'
    $env:COMPANION_GATEWAY_URL = 'http://127.0.0.1:8080'
    $env:COMPANION_FACTS_URL = 'http://127.0.0.1:8081'
    $env:COMPANION_LLM_MODE = 'stub'
    foreach ($svc in @('facts', 'gateway', 'privacy', 'companion')) {
        $procs += Start-Process -FilePath (Join-Path $binRoot ($svc + '.exe')) -PassThru -WindowStyle Hidden
    }
    if ($null -eq $oldIdentity) { Remove-Item Env:FEATURE_STABLE_IDENTITY -ErrorAction SilentlyContinue } else { $env:FEATURE_STABLE_IDENTITY = $oldIdentity }
    if ($null -eq $oldRelationship) { Remove-Item Env:FEATURE_RELATIONSHIP_MEMORY -ErrorAction SilentlyContinue } else { $env:FEATURE_RELATIONSHIP_MEMORY = $oldRelationship }
    if ($null -eq $oldVoice) { Remove-Item Env:VOICE_CAPABILITY -ErrorAction SilentlyContinue } else { $env:VOICE_CAPABILITY = $oldVoice }
    foreach ($k in $oldCompanion.Keys) {
        if ($null -eq $oldCompanion[$k]) { Remove-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue } else { Set-Item -Path ('Env:' + $k) -Value $oldCompanion[$k] }
    }
    Start-Sleep -Seconds 3

    try {
        $dateTag = Get-Date -Format 'yyyyMMdd'
        if ([string]::IsNullOrWhiteSpace($ReportPath)) {
            $ReportPath = "docs/acceptance/evals-$dateTag.json"
        }
        $reportFull = $ReportPath
        if (-not [System.IO.Path]::IsPathRooted($reportFull)) {
            $reportFull = Join-Path $repoRoot $reportFull
        }
        $reportDir = Split-Path -Parent $reportFull
        if (-not (Test-Path -LiteralPath $reportDir)) {
            New-Item -ItemType Directory -Force -Path $reportDir | Out-Null
        }

        & (Join-Path $binRoot 'evals.exe') `
            -cases (Join-Path $repoRoot 'packages\evaluation\cases') `
            -baseline (Join-Path $repoRoot 'packages\evaluation\baselines\baseline.json') `
            -out $reportFull
        $rc = $LASTEXITCODE

        if ($rc -eq 0) {
            Write-Host '[PASS] Evals 全部通过' -ForegroundColor Green
        } else {
            Write-Host '[FAIL] Evals 存在阻断项' -ForegroundColor Red
        }
        exit $rc
    } finally {
        foreach ($p in $procs) {
            if ($null -ne $p -and -not $p.HasExited) {
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            }
        }
    }
} finally {
    Pop-Location
}
