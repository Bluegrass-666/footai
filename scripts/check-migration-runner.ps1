#Requires -Version 7.0
<#
.SYNOPSIS
    DB4 持久化门禁：迁移运行器的版本门禁与校验和拒绝。

.DESCRIPTION
    对应 openspec change add-migration-runner-and-retention-config 与 design.md D4：

      · 在空临时库上用运行器跑第一遍：全部迁移执行，applied 必须大于 0；
      · 再跑第二遍：MUST 执行 0 个文件（applied=0）；
      · 把一条已登记版本的校验和改成错误值后再跑：MUST 非零退出并指出文件。

    与 DB2 的分工：DB2 用"空库直接执行两遍文件"证明 SQL 自身幂等；
    本脚本证明运行器确实读登记表，而不是无条件重放。

    无 Docker 或 postgres 未启动时判定为"未验证"（退出码 3），MUST NOT 打印通过。

.NOTES
    退出码：0 = 通过；1 = 失败；2 = 工作区不完整；3 = 未验证。
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'

if (-not (Test-Path -LiteralPath $composeFile -PathType Leaf)) {
    Write-Host ('[FAIL] 工作区不完整：缺少 {0}' -f $composeFile) -ForegroundColor Red
    exit 2
}

function Exit-Unverified {
    param([string]$Reason)
    Write-Host ''
    Write-Host ('[UNVERIFIED] DB4 未验证：{0}' -f $Reason) -ForegroundColor Yellow
    Write-Host '  这不是通过。先启动依赖（pwsh scripts/dev-up.ps1）后重跑。' -ForegroundColor Yellow
    exit 3
}

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Exit-Unverified '缺少 .env.local'
}

$envMap = @{}
foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    $envMap[$t.Substring(0, $i).Trim()] = $t.Substring($i + 1).Trim()
}
$pgUser = $envMap['POSTGRES_USER']; if ([string]::IsNullOrWhiteSpace($pgUser)) { $pgUser = 'app' }
$pgDb = $envMap['POSTGRES_DB']; if ([string]::IsNullOrWhiteSpace($pgDb)) { $pgDb = 'football_companion' }

function Invoke-Compose {
    param([string[]]$ComposeArgs)
    $out = & docker compose --env-file $envFile -f $composeFile @ComposeArgs 2>&1
    return [pscustomobject]@{ Code = $LASTEXITCODE; Output = (($out | Out-String).Trim()) }
}

& docker info --format '{{.ServerVersion}}' *> $null
if ($LASTEXITCODE -ne 0) { Exit-Unverified '未找到可用的 Docker 守护进程' }

$ready = Invoke-Compose -ComposeArgs @('exec', '-T', 'postgres', 'pg_isready', '-U', $pgUser, '-d', $pgDb)
if ($ready.Code -ne 0) { Exit-Unverified ('postgres 未就绪：' + $ready.Output) }

$suffix = -join (1..6 | ForEach-Object { '{0:x}' -f (Get-Random -Maximum 16) })
$tmpDb = 'fc_runner_' + $suffix
$created = $false
$failures = New-Object System.Collections.ArrayList

function Add-Failure { param([string]$Text) [void]$failures.Add($Text) }

function Get-AppliedCount {
    param([string]$Output)
    $m = [regex]::Match($Output, '\[migrate\]\s+applied=(\d+)\s+skipped=(\d+)')
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{ Applied = [int]$m.Groups[1].Value; Skipped = [int]$m.Groups[2].Value }
}

try {
    $create = Invoke-Compose -ComposeArgs @(
        'exec', '-T', 'postgres', 'psql', '-U', $pgUser, '-d', $pgDb,
        '-v', 'ON_ERROR_STOP=1', '-c', ('CREATE DATABASE ' + $tmpDb))
    if ($create.Code -ne 0) {
        Write-Host ('[FAIL] 创建临时库失败：{0}' -f $create.Output) -ForegroundColor Red
        exit 1
    }
    $created = $true

    Write-Host ''
    Write-Host 'DB4 迁移运行器检查' -ForegroundColor Cyan
    Write-Host ('临时库：{0}' -f $tmpDb) -ForegroundColor DarkGray
    Write-Host ''

    $first = Invoke-Compose -ComposeArgs @('run', '--rm', '--no-deps', '-e', ('POSTGRES_DB=' + $tmpDb), 'migrate')
    $c1 = Get-AppliedCount $first.Output
    if ($first.Code -ne 0) {
        Add-Failure ('第一遍执行失败：' + $first.Output)
    } elseif ($null -eq $c1) {
        Add-Failure '第一遍输出缺少 [migrate] applied=N skipped=M 统计行'
    } elseif ($c1.Applied -le 0) {
        Add-Failure ('第一遍应执行全部迁移，实际 applied={0}' -f $c1.Applied)
    }

    $second = Invoke-Compose -ComposeArgs @('run', '--rm', '--no-deps', '-e', ('POSTGRES_DB=' + $tmpDb), 'migrate')
    $c2 = Get-AppliedCount $second.Output
    if ($second.Code -ne 0) {
        Add-Failure ('第二遍执行失败：' + $second.Output)
    } elseif ($null -eq $c2) {
        Add-Failure '第二遍输出缺少统计行'
    } elseif ($c2.Applied -ne 0) {
        Add-Failure ('第二遍 MUST 执行 0 个文件，实际 applied={0}' -f $c2.Applied)
    }

    # 篡改：把已登记版本的校验和改成错误值，运行器 MUST 拒绝。
    $tamper = Invoke-Compose -ComposeArgs @(
        'exec', '-T', 'postgres', 'psql', '-U', $pgUser, '-d', $tmpDb,
        '-v', 'ON_ERROR_STOP=1', '-q', '-c',
        "update app.schema_migrations set checksum='deadbeef' where version='0001'")
    if ($tamper.Code -ne 0) {
        Add-Failure ('准备篡改用例失败：' + $tamper.Output)
    } else {
        $third = Invoke-Compose -ComposeArgs @('run', '--rm', '--no-deps', '-e', ('POSTGRES_DB=' + $tmpDb), 'migrate')
        if ($third.Code -eq 0) {
            Add-Failure '校验和不符时运行器仍返回 0，版本门禁未生效'
        } elseif ($third.Output -notmatch 'checksum mismatch') {
            Add-Failure ('校验和不符时未给出 checksum mismatch：' + $third.Output)
        }
    }

    Write-Host ('第一遍：applied={0} skipped={1}' -f $c1.Applied, $c1.Skipped) -ForegroundColor DarkGray
    Write-Host ('第二遍：applied={0} skipped={1}' -f $c2.Applied, $c2.Skipped) -ForegroundColor DarkGray

    if ($failures.Count -gt 0) {
        Write-Host ('[FAIL] 运行器门禁失败：{0} 项' -f $failures.Count) -ForegroundColor Red
        foreach ($x in $failures) { Write-Host ('  - ' + $x) -ForegroundColor Red }
        exit 1
    }

    Write-Host '[PASS] 第二遍执行 0 个文件；校验和不符被拒绝' -ForegroundColor Green
    exit 0
} catch {
    Write-Host ('[FAIL] ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
} finally {
    if ($created) {
        $null = Invoke-Compose -ComposeArgs @(
            'exec', '-T', 'postgres', 'psql', '-U', $pgUser, '-d', $pgDb,
            '-v', 'ON_ERROR_STOP=1', '-c', ('DROP DATABASE IF EXISTS ' + $tmpDb + ' WITH (FORCE)'))
    }
}
