#Requires -Version 7.0
<#
.SYNOPSIS
    CP4b 场景验收：召回资格、暂停与删除对召回的即时生效。

.DESCRIPTION
    验证 51 号施工设计 CP4b 任务卡的 ml1–ml10：
      1. 没保存过就不召回；开关关闭时入口不存在
      2. 保存且有效时召回，并带来源说明与版本
      3. 暂停后 0 次召回；指定该项时给出 MEMORY_PAUSED
      4. 删除后不再召回，召回版本推进（companion 据此丢弃旧生成）
      5. 恢复后按资格重新判断，不因为曾经暂停而跳过
      6. 删除处理期间整体返回 DELETE_IN_PROGRESS
      7. 删除完成后的迟到写入被拒
      8. 结束后不再召回
      9. 召回结果不含事实字段，不给出比分
     10. 到期的对象自动不可召回，能力集同步减少

    只使用 demo-001 与测试字符串，不写入真实用户内容。

.PARAMETER Case
    ml1..ml10 或 all（默认 all）。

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
$composeFile = Join-Path $repoRoot 'infrastructure/compose/compose.yaml'
$binRoot = Join-Path $env:TEMP 'football-companion-bin'
$port = 18086
$base = "http://127.0.0.1:$port"

$validCases = @('ml1', 'ml2', 'ml3', 'ml4', 'ml5', 'ml6', 'ml7', 'ml8', 'ml9', 'ml10')
$caseList = if ($Case -eq 'all') { $validCases } else { @($Case) }
foreach ($c in $caseList) {
    if ($validCases -notcontains $c) { Write-Host ("[FAIL] 未知用例 {0}" -f $c) -ForegroundColor Red; exit 2 }
}

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Write-Host '[FAIL] 缺少 .env.local' -ForegroundColor Red; exit 2
}
if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 go 命令' -ForegroundColor Red; exit 2
}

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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0020'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0020；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'gateway-recall.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] 构建 gateway 失败' -ForegroundColor Red; exit 2 }
} finally { Pop-Location }

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Case, [string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Case = $Case; Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0} {1}' -f $Case, $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0} {1}  {2}' -f $Case, $Name, $Detail) -ForegroundColor Red }
}

function Want([string]$c) { return $caseList -contains $c }

function Invoke-Api {
    param([string]$Method, [string]$Path, [object]$Body, [hashtable]$Headers = @{})
    $params = @{
        Uri = ($base + $Path); Method = $Method; SkipHttpErrorCheck = $true; TimeoutSec = 10
        Headers = $Headers
    }
    if ($null -ne $Body) {
        $params['ContentType'] = 'application/json'
        $params['Body'] = ($Body | ConvertTo-Json -Compress -Depth 6)
    }
    $resp = Invoke-WebRequest @params
    $json = $null
    try { $json = $resp.Content | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json; Raw = $resp.Content }
}

function Start-Gateway {
    param([string]$Identity, [string]$Relationship)
    $env:GATEWAY_ADDR = "127.0.0.1:$port"
    $env:FEATURE_STABLE_IDENTITY = $Identity
    $env:FEATURE_RELATIONSHIP_MEMORY = $Relationship
    # 留住结构化日志：memory.paused 的发射点只能从日志证明。
    $script:logPath = Join-Path $env:TEMP ('gateway-recall-' + $Relationship + '.log')
    if (Test-Path -LiteralPath $script:logPath) { Remove-Item -LiteralPath $script:logPath -Force }
    $p = Start-Process -FilePath (Join-Path $binRoot 'gateway-recall.exe') -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $script:logPath
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h = Invoke-WebRequest -Uri ($base + '/healthz') -TimeoutSec 2 -SkipHttpErrorCheck
            if ([int]$h.StatusCode -eq 200) { return $p }
        } catch { }
    }
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    throw 'gateway 未在 10 秒内就绪'
}

function Stop-Gateway {
    param($p)
    if ($p -and -not $p.HasExited) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        $p.WaitForExit(3000) | Out-Null
    }
}

function New-VerifiedSession {
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    [void]$script:created.Add($sid)
    $hdr = @{ 'X-Watch-Session' = $sid }
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sid/identity-requests" @{ display_name = '召回测试' } $hdr
    [void](Invoke-Api 'POST' "/v1/identity-confirmations/$($r.Json.challenge_id)" @{ code = $r.Json.demo_code })
    $me = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    [void]$script:subjects.Add($me.Json.subject_id)
    return [pscustomobject]@{ SessionID = $sid; SubjectID = $me.Json.subject_id; Headers = $hdr }
}

function Grant([hashtable]$hdr, [string]$type, [string]$scope) {
    $key = 'ml-' + $type + '-' + $scope + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    return (Invoke-Api 'POST' '/v1/consents' @{ consent_type = $type; scope = $scope } ($hdr + @{ 'Idempotency-Key' = $key }))
}

function SavePreference([hashtable]$hdr, [string]$kind, [object]$value) {
    $key = 'ml-pref-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    return (Invoke-Api 'POST' '/v1/preferences' @{ kind = $kind; value = $value; purpose = '召回测试用途' } ($hdr + @{ 'Idempotency-Key' = $key }))
}

$script:created = New-Object System.Collections.ArrayList
$script:subjects = New-Object System.Collections.ArrayList
$oldAddr = $env:GATEWAY_ADDR
$oldIdentity = $env:FEATURE_STABLE_IDENTITY
$oldRel = $env:FEATURE_RELATIONSHIP_MEMORY
$proc = $null

try {
    # ---------- 开关关闭 ----------
    if (Want 'ml1') {
        $proc = Start-Gateway 'true' 'false'
        $s = New-VerifiedSession
        $r = Invoke-Api 'GET' '/v1/recall-context' $null $s.Headers
        Check 'ml1' '关系开关关闭时召回入口不可达' ($r.Status -eq 404) ("status=" + $r.Status)
        Stop-Gateway $proc; $proc = $null
    }

    $proc = Start-Gateway 'true' 'true'

    # ---------- ml1 没保存过就不召回 ----------
    if (Want 'ml1') {
        $s = New-VerifiedSession
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $s.Headers
        Check 'ml1' '没有保存过时召回为空' ($r.Status -eq 200 -and @($r.Json.items).Count -eq 0) ("status=" + $r.Status + " items=" + @($r.Json.items).Count)
        Check 'ml1' '空召回也带版本' (-not [string]::IsNullOrWhiteSpace($r.Json.recall_version) -and $r.Json.recall_version -match '^\d+\.\d+\.') ("version=" + $r.Json.recall_version)
        $g = Invoke-Api 'GET' '/v1/recall-context' $null @{ 'X-Watch-Session' = ($script:created[-1]) }
        Check 'ml1' '访客召回为空且不引导身份' ($g.Status -eq 200 -and @($g.Json.items).Count -eq 0)
    }

    $s = New-VerifiedSession
    $hdr = $s.Headers

    # ---------- ml2 保存且有效：召回并带来源 ----------
    if (Want 'ml2') {
        [void](Grant $hdr 'expression_preference' 'info_density')
        $p = SavePreference $hdr 'info_density' @{ level = 'low' }
        Check 'ml2' '保存表达偏好成功' ($p.Status -eq 201) ("status=" + $p.Status)
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        $items = @($r.Json.items)
        Check 'ml2' '有效对象被召回' ($r.Status -eq 200 -and $items.Count -eq 1 -and $items[0].kind -eq 'info_density') ("items=" + $items.Count)
        Check 'ml2' '召回带来源说明与用途' ([string]::IsNullOrEmpty($items[0].recalled_because) -eq $false -and [string]::IsNullOrEmpty($items[0].purpose) -eq $false)
        Check 'ml2' '未设置到期时标记需复核' ($items[0].needs_review -eq $true)
    }

    # ---------- ml9 召回结果不含事实字段 ----------
    if (Want 'ml9') {
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        $raw = $r.Raw
        $hasFactField = ($raw -match 'score_home|score_away|snapshot|ledger')
        Check 'ml9' '召回结果不含比分或事实字段' (-not $hasFactField)
        $kinds = @($r.Json.items | ForEach-Object { $_.kind })
        $allowed = @('info_density', 'sound_mode', 'low_motion_default', 'quiet_default', 'team_preference', 'explains_terms', 'shared_record')
        $unknown = @($kinds | Where-Object { $allowed -notcontains $_ })
        Check 'ml9' '召回类别都在允许集合内' ($unknown.Count -eq 0) ($unknown -join ',')
    }

    # ---------- ml3 暂停后 0 次召回 ----------
    if (Want 'ml3' -or Want 'ml5') {
        $list = Invoke-Api 'GET' '/v1/preferences' $null $hdr
        $pref = @($list.Json.preferences)[0]
        $r = Invoke-Api 'PATCH' ("/v1/preferences/" + $pref.preference_id) @{ state = 'paused' } $hdr
        Check 'ml3' '暂停对象成功' ($r.Status -eq 200 -and $r.Json.state -eq 'paused') ("status=" + $r.Status)
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        Check 'ml3' '暂停后不再被召回' (@($r.Json.items).Count -eq 0) ("items=" + @($r.Json.items).Count)
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup&scope=info_density' $null $hdr
        Check 'ml3' '指定被暂停项时给出 MEMORY_PAUSED' ($r.Status -eq 409 -and $r.Json.code -eq 'MEMORY_PAUSED') ("status=" + $r.Status + " code=" + $r.Json.code)

        # memory.paused 只进结构化日志：证明有发射点，且不写对象内容。
        Start-Sleep -Milliseconds 300
        $logText = ''
        if (Test-Path -LiteralPath $script:logPath) {
            # 进程仍在写：用共享读打开，不独占、不截断。
            $fs = [System.IO.File]::Open($script:logPath, [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                $logText = $sr.ReadToEnd()
                $sr.Dispose()
            } finally { $fs.Dispose() }
        }
        $pausedLines = @($logText -split "`r?`n" | Where-Object { $_ -match 'memory\.paused' })
        Check 'ml3' '暂停时发出 memory.paused' ($pausedLines.Count -ge 1) ("lines=" + $pausedLines.Count)
        $carriesValue = @($pausedLines | Where-Object { $_ -match '"value"' }).Count
        Check 'ml3' 'memory.paused 不携带对象内容' ($carriesValue -eq 0) ("含 value 的行=" + $carriesValue)

        # ml5 恢复后按资格重新判断
        $r = Invoke-Api 'PATCH' ("/v1/preferences/" + $pref.preference_id) @{ state = 'active' } $hdr
        Check 'ml5' '恢复对象成功' ($r.Status -eq 200 -and $r.Json.state -eq 'active')
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        Check 'ml5' '恢复后重新可召回' (@($r.Json.items).Count -eq 1) ("items=" + @($r.Json.items).Count)
    }

    # ---------- ml4 删除后不再召回，版本推进 ----------
    if (Want 'ml4') {
        $before = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        $list = Invoke-Api 'GET' '/v1/preferences' $null $hdr
        $pref = @($list.Json.preferences)[0]
        $key = 'ml-del-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $del = Invoke-Api 'DELETE' ("/v1/preferences/" + $pref.preference_id) $null ($hdr + @{ 'Idempotency-Key' = $key })
        Check 'ml4' '删除对象成功' ($del.Status -eq 200) ("status=" + $del.Status)
        $after = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        Check 'ml4' '删除后不再被召回' (@($after.Json.items).Count -eq 0) ("items=" + @($after.Json.items).Count)
        Check 'ml4' '召回版本推进（companion 据此丢弃旧生成）' ($after.Json.recall_version -ne $before.Json.recall_version) ($before.Json.recall_version + ' -> ' + $after.Json.recall_version)
    }

    # ---------- ml7 删除完成后的迟到写入被拒 ----------
    if (Want 'ml7') {
        # 已删除对象不会出现在列表接口里（列表只返回未删除项），这里直接按主体查。
        $deletedId = Invoke-Sql ("select preference_id from app.preferences where subject_id = '" + $s.SubjectID + "' and state = 'deleted' limit 1")
        if ([string]::IsNullOrWhiteSpace($deletedId)) {
            Check 'ml7' '缺少已删除对象（需先跑 ml4）' $false
        } else {
            $r = Invoke-Api 'PATCH' ("/v1/preferences/" + $deletedId) @{ state = 'active' } $hdr
            Check 'ml7' '已删除对象的迟到写入被拒' ($r.Status -eq 410 -and $r.Json.code -eq 'object_deleted') ("status=" + $r.Status + " code=" + $r.Json.code)
        }
    }

    # ---------- ml10 到期自动不可召回 ----------
    if (Want 'ml10') {
        [void](Grant $hdr 'expression_preference' 'sound_mode')
        $p = SavePreference $hdr 'sound_mode' @{ mode = 'text_only' }
        Check 'ml10' '保存第二项对象' ($p.Status -eq 201)
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        $hasSound = @($r.Json.items | Where-Object { $_.kind -eq 'sound_mode' }).Count -eq 1
        Check 'ml10' '到期前可召回' ($hasSound)
        [void](Invoke-Sql ("update app.preferences set expires_at = now() - interval '1 hour' where preference_id = '" + $p.Json.preference_id + "'"))
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        $hasSound = @($r.Json.items | Where-Object { $_.kind -eq 'sound_mode' }).Count -eq 1
        Check 'ml10' '到期后不再召回' (-not $hasSound)
        $st = Invoke-Api 'GET' '/v1/relationship-state' $null $hdr
        Check 'ml10' '状态能力集同步减少' (-not (@($st.Json.active_capabilities) -contains 'sound_mode')) ("caps=" + (@($st.Json.active_capabilities) -join ','))
    }

    # ---------- ml6 删除处理期间整体关闭 ----------
    if (Want 'ml6') {
        $rid = 'ml6-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
        [void](Invoke-Sql ("insert into app.privacy_requests (request_id, session_id, scope, state) values ('" + $rid + "', '" + $s.SessionID + "', 'session', 'barrier_applied')"))
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        Check 'ml6' '删除处理期间返回 DELETE_IN_PROGRESS' ($r.Status -eq 409 -and $r.Json.code -eq 'DELETE_IN_PROGRESS') ("status=" + $r.Status + " code=" + $r.Json.code)
        [void](Invoke-Sql ("delete from app.privacy_requests where request_id = '" + $rid + "'"))
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        Check 'ml6' '删除结束后恢复按资格召回' ($r.Status -eq 200) ("status=" + $r.Status)
    }

    # ---------- ml8 结束后不再召回 ----------
    if (Want 'ml8') {
        $r = Invoke-Api 'POST' ("/v1/watch-sessions/" + $s.SessionID + "/end") $null $hdr
        Check 'ml8' '结束本场成功' ($r.Status -eq 200) ("status=" + $r.Status)
        $r = Invoke-Api 'GET' '/v1/recall-context?task=fact_lookup' $null $hdr
        Check 'ml8' '结束后召回为空' ($r.Status -eq 200 -and @($r.Json.items).Count -eq 0) ("status=" + $r.Status + " items=" + @($r.Json.items).Count)
    }
} finally {
    Stop-Gateway $proc
    if ($null -eq $oldAddr) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldAddr }
    if ($null -eq $oldIdentity) { Remove-Item Env:FEATURE_STABLE_IDENTITY -ErrorAction SilentlyContinue } else { $env:FEATURE_STABLE_IDENTITY = $oldIdentity }
    if ($null -eq $oldRel) { Remove-Item Env:FEATURE_RELATIONSHIP_MEMORY -ErrorAction SilentlyContinue } else { $env:FEATURE_RELATIONSHIP_MEMORY = $oldRel }
    if ($script:subjects.Count -gt 0) {
        $ids = ($script:subjects | ForEach-Object { "'$_'" }) -join ','
        try { Invoke-Sql ("delete from app.subjects where subject_id in ($ids)") | Out-Null } catch { }
    }
    if ($script:created.Count -gt 0) {
        $ids = ($script:created | ForEach-Object { "'$_'" }) -join ','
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
        scenario = 'memory-lifecycle'; stage = 'CP4b'; cases = $caseList
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
