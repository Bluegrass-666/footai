#Requires -Version 7.0
# I2/I3 场景共用工具：只读 fixture 与本地服务，不访问外部网络。

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$script:EnvFile = Join-Path $script:RepoRoot '.env.local'
$script:ComposeFile = Join-Path $script:RepoRoot 'infrastructure/compose/compose.yaml'
$script:BinRoot = Join-Path $env:TEMP 'football-companion-bin'
$script:Checks = New-Object System.Collections.ArrayList

function Initialize-ScheduleScenario {
    if (-not (Test-Path -LiteralPath $script:EnvFile -PathType Leaf)) {
        throw '缺少 .env.local'
    }
    foreach ($line in [System.IO.File]::ReadAllLines($script:EnvFile, [System.Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
    }
    $script:PgUser = $env:POSTGRES_USER
    $script:PgDb = $env:POSTGRES_DB
}

function Invoke-Sql {
    param([string]$Sql)
    $out = & docker compose --env-file $script:EnvFile -f $script:ComposeFile exec -T postgres `
        psql -U $script:PgUser -d $script:PgDb -v ON_ERROR_STOP=1 -tAc $Sql 2>&1
    if ($LASTEXITCODE -ne 0) { throw ("psql 失败: " + ($out | Out-String)) }
    return (($out | Out-String).Trim())
}

function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:Checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

function Invoke-Api {
    param([string]$Base, [string]$Method = 'GET', [string]$Path = '/', [object]$Body = $null,
        [hashtable]$Headers = @{})
    $params = @{ Uri = ($Base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 10 }
    if ($Headers.Count -gt 0) { $params['Headers'] = $Headers }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress -Depth 6)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content }
}

function Build-Facts {
    New-Item -ItemType Directory -Force -Path $script:BinRoot | Out-Null
    Push-Location $script:RepoRoot
    try {
        & go build -o (Join-Path $script:BinRoot 'facts.exe') './services/facts/cmd/facts'
        if ($LASTEXITCODE -ne 0) { throw '构建 facts 失败' }
    } finally { Pop-Location }
}

function Start-Facts {
    param([int]$Port)
    $env:FACTS_ADDR = "127.0.0.1:$Port"
    $p = Start-Process -FilePath (Join-Path $script:BinRoot 'facts.exe') -PassThru -WindowStyle Hidden
    $base = "http://127.0.0.1:$Port"
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri "$base/healthz" -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return [pscustomobject]@{ Proc = $p; Base = $base } }
        } catch { }
    }
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    throw 'facts 未在 10 秒内就绪'
}

function Stop-Facts {
    param($Service)
    if ($Service -and $Service.Proc -and -not $Service.Proc.HasExited) {
        Stop-Process -Id $Service.Proc.Id -Force -ErrorAction SilentlyContinue
        $Service.Proc.WaitForExit(3000) | Out-Null
    }
}

function Invoke-Refresh {
    param(
        [string]$Fixture,
        [int]$SimulateFailures = 0,
        [switch]$LicenseExpired
    )
    $script = Join-Path $script:RepoRoot 'scripts/refresh-schedule.ps1'
    $argv = @('-Source', 'fixture')
    if ($Fixture) { $argv += @('-Fixture', $Fixture) }
    if ($SimulateFailures -gt 0) { $argv += @('-SimulateFailures', $SimulateFailures) }
    if ($LicenseExpired) { $argv += '-LicenseExpired' }
    & pwsh -NoProfile -File $script @argv | Out-Null
    return $LASTEXITCODE
}

function New-FixtureVariant {
    param([string]$BasePath, [string]$OutPath, [scriptblock]$Mutate)
    $fx = Get-Content -LiteralPath $BasePath -Raw | ConvertFrom-Json
    & $Mutate $fx
    $fx | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $OutPath -Encoding utf8
}

function Get-MatchID {
    param([string]$ExternalID)
    return (Invoke-Sql ("select internal_id from app.fact_source_refs where source_id='demo-fixture' and entity_type='match' and external_id='{0}' and valid_to is null order by valid_from desc limit 1" -f $ExternalID))
}

function Reset-SourceHealth {
    Invoke-Sql "update app.source_health set state='unknown', consecutive_failures=0, reachability='unknown', timeliness='unknown', completeness='unknown', consistency='unknown', license_state='unknown', quota_state='unknown', updated_at=now() where source_id='demo-fixture'" | Out-Null
}

function Reset-FixtureData {
    # 运营表引用 matches；先清运营派生数据，再删场次。
    $m = "match_id in (select match_id from app.matches where source_id='demo-fixture')"
    Invoke-Sql "delete from app.operator_drafts where $m" | Out-Null
    Invoke-Sql "delete from app.operator_match_state where $m" | Out-Null
    Invoke-Sql "delete from app.operator_safety_pause where $m or scope='global'" | Out-Null
    Invoke-Sql "delete from app.operator_safety_version" | Out-Null
    Invoke-Sql "delete from app.operator_audit where $m" | Out-Null
    Invoke-Sql "delete from app.match_snapshots where $m" | Out-Null
    Invoke-Sql "delete from app.matches where source_id='demo-fixture'" | Out-Null
    Reset-SourceHealth
}

function Reset-LedgerForMatch {
    param([string]$ExternalID)
    $id = Get-MatchID $ExternalID
    if ([string]::IsNullOrWhiteSpace($id)) { return }
    Invoke-Sql ("delete from app.conflict_members where cluster_id in (select cluster_id from app.conflict_clusters where match_id='$id')") | Out-Null
    Invoke-Sql ("delete from app.conflict_clusters where match_id='$id'") | Out-Null
    Invoke-Sql ("delete from app.fact_ledger_entries where match_id='$id'") | Out-Null
    Invoke-Sql ("delete from app.match_snapshots where match_id='$id'") | Out-Null
}

# 只用于本机验收：把演示场次恢复成迁移 0002 的种子状态（账本、冲突与快照）。
# 不依赖 fact_source_refs，全新库也能用；非 local 环境拒绝执行。
function Reset-DemoMatchToWaiting {
    if ($env:APP_ENV -and $env:APP_ENV -ne 'local') {
        throw '拒绝在非本机环境重置演示场次'
    }
    $id = 'demo-001'
    Invoke-Sql ("delete from app.conflict_members where cluster_id in (select cluster_id from app.conflict_clusters where match_id='$id')") | Out-Null
    Invoke-Sql ("delete from app.conflict_clusters where match_id='$id'") | Out-Null
    Invoke-Sql ("delete from app.fact_ledger_entries where match_id='$id'") | Out-Null
    Invoke-Sql ("delete from app.match_snapshots where match_id='$id'") | Out-Null
    Invoke-Sql ("insert into app.match_snapshots (match_id, version, state) values ('$id', 1, 'waiting')") | Out-Null
}

function Invoke-Candidate {
    param([string]$Fixture, [switch]$DryRun)
    $script = Join-Path $script:RepoRoot 'scripts/apply-candidate.ps1'
    $argv = @('-Fixture', $Fixture)
    if ($DryRun) { $argv += '-DryRun' }
    & pwsh -NoProfile -File $script @argv | Out-Null
    return $LASTEXITCODE
}

function Invoke-Replay {
    param([string]$Match, [int64]$Position = 0, [switch]$Write)
    # 子进程输出是 UTF-8；Windows 默认按控制台代码页解码会把中文截断，导致 JSON 解析失败。
    $prevOut = [Console]::OutputEncoding
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
    Push-Location (Join-Path $script:RepoRoot 'services/facts')
    try {
        $argv = @('run', './cmd/ledger-replay', '-match', $Match)
        if ($Position -gt 0) { $argv += @('-position', "$Position") }
        if ($Write) { $argv += '-write' }
        $out = & go @argv 2>&1
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
        [Console]::OutputEncoding = $prevOut
    }
    if ($code -ne 0) { return $null }
    try { return ($out | Out-String | ConvertFrom-Json) } catch { return $null }
}

function Set-AdminToken {    # 本机演练令牌；.env.local 有值时以它为准。
    if ([string]::IsNullOrWhiteSpace($env:LEDGER_ADMIN_TOKEN)) {
        $env:LEDGER_ADMIN_TOKEN = 'local-ledger-token'
    }
    return $env:LEDGER_ADMIN_TOKEN
}

function Invoke-Admin {
    param(
        [string]$Base,
        [string]$Method = 'GET',
        [string]$Path = '/',
        [object]$Body = $null,
        [string]$IdempotencyKey,
        [string]$Token
    )
    if ([string]::IsNullOrWhiteSpace($Token)) { $Token = Set-AdminToken }
    $headers = @{ 'X-Admin-Token' = $Token }
    if (-not [string]::IsNullOrWhiteSpace($IdempotencyKey)) { $headers['Idempotency-Key'] = $IdempotencyKey }
    $params = @{ Uri = ($Base + $Path); Method = $Method; Headers = $headers; SkipHttpErrorCheck = $true; TimeoutSec = 15 }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json; charset=utf-8'
        $params['Body'] = ($Body | ConvertTo-Json -Compress -Depth 6)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content }
}

function Invoke-Resolve {
    param(
        [string]$ClusterID,
        [string]$Decision = 'accept',
        [string]$EntryID,
        [string]$Reason = '',
        [string]$IdempotencyKey,
        [string]$Base
    )
    $script = Join-Path $script:RepoRoot 'scripts/ledger-resolve.ps1'
    $argv = @('-ClusterID', $ClusterID, '-Decision', $Decision)
    if (-not [string]::IsNullOrWhiteSpace($EntryID)) { $argv += @('-EntryID', $EntryID) }
    if (-not [string]::IsNullOrWhiteSpace($Reason)) { $argv += @('-Reason', $Reason) }
    if (-not [string]::IsNullOrWhiteSpace($IdempotencyKey)) { $argv += @('-IdempotencyKey', $IdempotencyKey) }
    if (-not [string]::IsNullOrWhiteSpace($Base)) { $argv += @('-Base', $Base) }
    & pwsh -NoProfile -File $script @argv | Out-Null
    return $LASTEXITCODE
}

function Get-OpenCluster {
    param([string]$MatchID, [string]$Slot = 'goal_event')
    return (Invoke-Sql ("select cluster_id from app.conflict_clusters where match_id='{0}' and slot='{1}' and status in ('collecting','waiting') order by created_at desc limit 1" -f $MatchID, $Slot))
}

function Get-ClusterCandidate {
    param([string]$ClusterID)
    return (Invoke-Sql ("select entry_id from app.conflict_members where cluster_id='{0}' and role='candidate' order by entry_id limit 1" -f $ClusterID))
}

function Get-SnapshotField {
    param([string]$MatchID, [string]$Column)
    return (Invoke-Sql ("select coalesce({0}::text,'') from app.match_snapshots where match_id='{1}' order by version desc limit 1" -f $Column, $MatchID))
}

function Find-Match {
    param($Matches, [string]$HomeName, [string]$AwayName)
    return @($Matches | Where-Object { $_.home_team -eq $HomeName -and $_.away_team -eq $AwayName })[0]
}

function Write-ScenarioResult {
    param([string]$Name, [string]$ReportPath)
    $failed = @($script:Checks | Where-Object { -not $_.Ok })
    Write-Host ''
    Write-Host ('结果：通过 {0} / 失败 {1}' -f ($script:Checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan
    if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
        $payload = [pscustomobject]@{
            scenario = $Name
            generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            passed = ($script:Checks.Count - $failed.Count)
            failed = $failed.Count
            checks = $script:Checks
        }
        [System.IO.File]::WriteAllText($ReportPath, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    }
    return $failed.Count
}
