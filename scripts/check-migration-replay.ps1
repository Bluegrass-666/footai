#Requires -Version 7.0
<#
.SYNOPSIS
    DB2 持久化门禁：全量重放幂等——同一批迁移连续执行两遍，结构必须一致。

.DESCRIPTION
    对应 56 号施工设计 §7 与 design.md D4：

      · 在临时数据库中执行全部迁移（第一遍）；
      · 导出结构，再执行第二遍；
      · 再次导出结构，两次导出的差异 MUST 为空；
      · 结束时删除临时数据库与容器内临时目录。

    本脚本不修改 compose 的 migrate 服务，也不碰开发库：
    临时库名带随机后缀，只删除本次创建的库。

    无 Docker、postgres 未启动或缺少 .env.local 时，
    判定为"未验证"（退出码 3），MUST NOT 打印"通过"。

.PARAMETER MigrationsDir
    可选。迁移目录，默认 infrastructure/database/migrations。

.NOTES
    退出码：0 = 两遍结构一致；1 = 存在差异或执行失败；2 = 工作区不完整；
    3 = 未验证（无 Docker / 服务未启动 / 缺少 .env.local）。
#>
[CmdletBinding()]
param(
    [string]$MigrationsDir
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env.local'
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'

if ([string]::IsNullOrWhiteSpace($MigrationsDir)) {
    $MigrationsDir = Join-Path $repoRoot 'infrastructure/database/migrations'
}

if (-not (Test-Path -LiteralPath $composeFile -PathType Leaf)) {
    Write-Host ('[FAIL] 工作区不完整：缺少 {0}' -f $composeFile) -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $MigrationsDir -PathType Container)) {
    Write-Host ('[FAIL] 工作区不完整：缺少迁移目录 {0}' -f $MigrationsDir) -ForegroundColor Red
    exit 2
}

function Exit-Unverified {
    param([string]$Reason)
    Write-Host ''
    Write-Host ('[UNVERIFIED] DB2 未验证：{0}' -f $Reason) -ForegroundColor Yellow
    Write-Host '  这不是通过。先在本地启动依赖（pwsh scripts/dev-up.ps1）后重跑。' -ForegroundColor Yellow
    exit 3
}

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Exit-Unverified ('缺少 .env.local（需要 POSTGRES_USER / POSTGRES_DB）')
}

# 读取环境变量（只取本脚本需要的两项，其余忽略）
$envMap = @{}
foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    $envMap[$t.Substring(0, $i).Trim()] = $t.Substring($i + 1).Trim()
}
$pgUser = $envMap['POSTGRES_USER']
$pgDb = $envMap['POSTGRES_DB']
if ([string]::IsNullOrWhiteSpace($pgUser)) { $pgUser = 'app' }
if ([string]::IsNullOrWhiteSpace($pgDb)) { $pgDb = 'football_companion' }

function Invoke-Compose {
    param([string[]]$ComposeArgs)
    $out = & docker compose --env-file $envFile -f $composeFile @ComposeArgs 2>&1
    return [pscustomobject]@{ Code = $LASTEXITCODE; Output = (($out | Out-String).Trim()) }
}

# ---------------------------------------------------------------------------
# 环境判定
# ---------------------------------------------------------------------------
& docker info --format '{{.ServerVersion}}' *> $null
if ($LASTEXITCODE -ne 0) {
    Exit-Unverified '未找到可用的 Docker 守护进程'
}

$ready = Invoke-Compose -ComposeArgs @('exec', '-T', 'postgres', 'pg_isready', '-U', $pgUser, '-d', $pgDb)
if ($ready.Code -ne 0) {
    Exit-Unverified ('postgres 未就绪：' + $ready.Output)
}

# ---------------------------------------------------------------------------
# 临时库与容器内目录
# ---------------------------------------------------------------------------
$suffix = -join (1..6 | ForEach-Object { '{0:x}' -f (Get-Random -Maximum 16) })
$tmpDb = 'fc_replay_' + $suffix
$tmpDir = '/tmp/fc-replay-' + $suffix
$created = $false
$copied = $false

function Remove-TempDb {
    if ($created) {
        $null = Invoke-Compose -ComposeArgs @(
            'exec', '-T', 'postgres', 'psql', '-U', $pgUser, '-d', $pgDb,
            '-v', 'ON_ERROR_STOP=1', '-c', ('DROP DATABASE IF EXISTS ' + $tmpDb + ' WITH (FORCE)'))
    }
    if ($copied) {
        $null = Invoke-Compose -ComposeArgs @('exec', '-T', 'postgres', 'sh', '-c', ('rm -rf ' + $tmpDir))
    }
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

    $cp = Invoke-Compose -ComposeArgs @('cp', $MigrationsDir, ('postgres:' + $tmpDir))
    if ($cp.Code -ne 0) {
        Write-Host ('[FAIL] 复制迁移目录到容器失败：{0}' -f $cp.Output) -ForegroundColor Red
        exit 1
    }
    $copied = $true

    $files = @(Get-ChildItem -LiteralPath $MigrationsDir -Filter '*.sql' -File | Sort-Object Name)
    if ($files.Count -eq 0) {
        Write-Host '[FAIL] 迁移目录为空' -ForegroundColor Red
        exit 1
    }

    $runPass = {
        param([string]$PassLabel)
        foreach ($f in $files) {
            $r = Invoke-Compose -ComposeArgs @(
                'exec', '-T', 'postgres', 'psql', '-U', $pgUser, '-d', $tmpDb,
                '-v', 'ON_ERROR_STOP=1', '-q', '-f', ($tmpDir + '/' + $f.Name))
            if ($r.Code -ne 0) {
                throw ('{0}遍执行 {1} 失败：{2}' -f $PassLabel, $f.Name, $r.Output)
            }
        }
    }

    $dumpSchema = {
        $out = & docker compose --env-file $envFile -f $composeFile exec -T postgres `
            pg_dump -U $pgUser -d $tmpDb --schema-only --no-owner --no-privileges 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw ('导出结构失败：' + (($out | Out-String).Trim()))
        }
        # pg_dump 在 16.x 后期版本会输出带随机令牌的 \restrict / \unrestrict 行；
        # 每次导出都不同，与结构无关，比较前剔除。
        return [string[]]@($out | Where-Object { $_ -notmatch '^\\(un)?restrict\b' })
    }

    Write-Host ''
    Write-Host 'DB2 全量重放检查' -ForegroundColor Cyan
    Write-Host ('临时库：{0}；迁移文件：{1} 个' -f $tmpDb, $files.Count) -ForegroundColor DarkGray
    Write-Host ''

    & $runPass '第一'
    $dump1 = & $dumpSchema
    & $runPass '第二'
    $dump2 = & $dumpSchema

    $diff = @(Compare-Object -ReferenceObject $dump1 -DifferenceObject $dump2)
    if ($diff.Count -gt 0) {
        Write-Host ('[FAIL] 两遍执行后结构不一致：{0} 行差异' -f $diff.Count) -ForegroundColor Red
        foreach ($d in ($diff | Select-Object -First 20)) {
            $side = if ($d.SideIndicator -eq '<=') { '仅第一遍' } else { '仅第二遍' }
            Write-Host ('  [{0}] {1}' -f $side, $d.InputObject) -ForegroundColor Red
        }
        exit 1
    }

    Write-Host ('[PASS] 两遍执行后结构一致（{0} 行结构导出无差异）' -f $dump1.Count) -ForegroundColor Green
    exit 0
} catch {
    Write-Host ('[FAIL] ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
} finally {
    Remove-TempDb
}
