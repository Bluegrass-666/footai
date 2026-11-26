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
    param([string]$Base, [string]$Method = 'GET', [string]$Path = '/', [object]$Body = $null)
    $params = @{ Uri = ($Base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 10 }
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
    Invoke-Sql "delete from app.matches where source_id='demo-fixture'" | Out-Null
    Reset-SourceHealth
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
