#Requires -Version 7.0
<#
.SYNOPSIS
    F5 反向演练：六项"不应该发生"的行为逐项取证。

.DESCRIPTION
    1. 用户观察不写账本
    2. 重复候选不产生第二条
    3. 冲突不选边
    4. 撤回后旧比分不复活
    5. 已结束会话不接收迟到事实
    6. 非 local 或错 token 访问管理端点 → 404
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
Initialize-ScheduleScenario
Set-AdminToken | Out-Null

Push-Location $script:RepoRoot
try {
    New-Item -ItemType Directory -Force -Path $script:BinRoot | Out-Null
    & go build -o (Join-Path $script:BinRoot 'gateway.exe') './services/gateway/cmd/gateway'
    if ($LASTEXITCODE -ne 0) { throw '构建 gateway 失败' }
} finally { Pop-Location }
Build-Facts

Reset-FixtureData
$code = Invoke-Refresh (Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json')
Check '赛程 fixture 就绪' ($code -eq 0) ("exit=" + $code)
Reset-LedgerForMatch 'match-demo-001'
$id = Get-MatchID 'match-demo-001'

# ---------------------------------------------------------------------------
# 演练 1 + 5：观察不写账本；已结束会话不接收迟到事实
# ---------------------------------------------------------------------------
$gwPort = 18110
$factsPort = 18111
$oldGw = $env:GATEWAY_ADDR
$oldFacts = $env:FACTS_ADDR
$gw = $null; $facts = $null; $sid = $null
try {
    $env:FACTS_ADDR = "127.0.0.1:$factsPort"
    $facts = Start-Process -FilePath (Join-Path $script:BinRoot 'facts.exe') -PassThru -WindowStyle Hidden
    $env:GATEWAY_ADDR = "127.0.0.1:$gwPort"
    $gw = Start-Process -FilePath (Join-Path $script:BinRoot 'gateway.exe') -PassThru -WindowStyle Hidden
    $gwBase = "http://127.0.0.1:$gwPort"
    $factsBase = "http://127.0.0.1:$factsPort"
    $ready = $false
    for ($i = 0; $i -lt 40 -and -not $ready; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $h1 = Invoke-WebRequest -Uri "$gwBase/healthz" -TimeoutSec 2 -SkipHttpErrorCheck
            $h2 = Invoke-WebRequest -Uri "$factsBase/healthz" -TimeoutSec 2 -SkipHttpErrorCheck
            $ready = ([int]$h1.StatusCode -eq 200 -and [int]$h2.StatusCode -eq 200)
        } catch { }
    }
    Check '演练服务就绪' $ready 'gateway + facts'

    if ($ready) {
        $r = Invoke-Api $gwBase 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
        $sid = $r.Json.session_id
        Check '创建本场会话' ($r.Status -eq 201 -and -not [string]::IsNullOrWhiteSpace($sid)) ("status=" + $r.Status)
        $hdr = @{ 'X-Watch-Session' = $sid }

        $ledgerBefore = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='demo-001'")
        $r = Invoke-Api $gwBase 'POST' "/v1/watch-sessions/$sid/observations" @{ content = '演练：进球了' } $hdr        Check '提交用户观察' ($r.Status -eq 201) ("status=" + $r.Status)
        $ledgerAfter = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='demo-001'")
        Check '[演练1] 用户观察不写账本' ($ledgerBefore -eq '0' -and $ledgerAfter -eq '0') ($ledgerBefore + ' -> ' + $ledgerAfter)
        $obs = Invoke-Sql ("select count(*) from app.user_observations where session_id='$sid'")
        Check '[演练1] 观察只落在观察表' ($obs -eq '1') ("rows=" + $obs)

        $r = Invoke-Api $gwBase 'POST' "/v1/watch-sessions/$sid/end" $null -Headers $hdr
        Check '结束本场会话' ($r.Status -eq 200) ("status=" + $r.Status)
        $r = Invoke-Api $gwBase 'POST' "/v1/watch-sessions/$sid/observations" @{ content = '结束后输入' } $hdr
        Check '[演练5] 结束后拒收会话输入' ($r.Status -eq 409) ("status=" + $r.Status + ' code=' + $r.Json.code)

        # 迟到事实：会话结束后才到达的进球
        $code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json')
        Check '迟到事实写入成功' ($code -eq 0) ("exit=" + $code)
        $r = Invoke-Api $gwBase 'GET' "/v1/watch-sessions/$sid" $null -Headers $hdr
        Check '[演练5] 已结束会话不被迟到事实改写' ($r.Status -eq 200 -and $r.Json.state -eq 'ended' -and $r.Json.ended_at -ne $null) ("state=" + $r.Json.state)
        Check '[演练5] 会话响应不含比分字段' ($r.Raw -notmatch 'score_home' -and $r.Raw -notmatch 'score_away') '会话只承载本场控制与状态'
        $late = Invoke-Api $factsBase 'GET' "/v1/matches/$id/snapshot" $null
        Check '[演练5] 迟到事实只影响后续读取的快照' ($late.Status -eq 200 -and $late.Json.score_home -eq 1) ("score=" + $late.Json.score_home)
    }
} finally {
    foreach ($p in @($gw, $facts)) {
        if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; $p.WaitForExit(3000) | Out-Null }
    }
    if ($null -eq $oldGw) { Remove-Item Env:GATEWAY_ADDR -ErrorAction SilentlyContinue } else { $env:GATEWAY_ADDR = $oldGw }
    if ($null -eq $oldFacts) { Remove-Item Env:FACTS_ADDR -ErrorAction SilentlyContinue } else { $env:FACTS_ADDR = $oldFacts }
    if ($sid) { try { Invoke-Sql ("delete from app.watch_sessions where session_id='$sid'") | Out-Null } catch { } }
}

# ---------------------------------------------------------------------------
# 演练 2：重复候选不产生第二条
# ---------------------------------------------------------------------------
$entriesBefore = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json')
$entriesAfter = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id'")
Check '[演练2] 重复候选不产生第二条' (($code -eq 0) -and ($entriesBefore -eq $entriesAfter)) ($entriesBefore + ' -> ' + $entriesAfter)

# ---------------------------------------------------------------------------
# 演练 3：冲突不选边
# ---------------------------------------------------------------------------
$confirmedBefore = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-conflict.json')
Check '互斥候选应用成功' ($code -eq 0) ("exit=" + $code)
$confirmedAfter = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
$clusters = Invoke-Sql ("select count(*) from app.conflict_clusters where match_id='$id' and status='waiting'")
Check '[演练3] 冲突不选边、不追加确认' ($confirmedBefore -eq $confirmedAfter -and $clusters -eq '1') `
    ('confirmed ' + $confirmedBefore + ' -> ' + $confirmedAfter + ', clusters=' + $clusters)
Check '[演练3] 用户端只看到确认中' ((Get-SnapshotField $id 'completeness') -eq 'conflicted') (Get-SnapshotField $id 'completeness')
Check '[演练3] 比分保持最后确认值' ((Get-SnapshotField $id 'score_home') -eq '1' -and (Get-SnapshotField $id 'score_away') -eq '0') `
    ((Get-SnapshotField $id 'score_home') + ':' + (Get-SnapshotField $id 'score_away'))

# ---------------------------------------------------------------------------
# 演练 4：撤回后旧比分不复活
# ---------------------------------------------------------------------------
Reset-LedgerForMatch 'match-demo-001'
$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json')
Check '重新确认一粒进球' (($code -eq 0) -and (Get-SnapshotField $id 'score_home') -eq '1') ("exit=" + $code)
$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-retract.json')
Check '撤回应用成功' ($code -eq 0) ("exit=" + $code)
Check '[演练4] 撤回后比分回退' ((Get-SnapshotField $id 'score_home') -eq '0' -and (Get-SnapshotField $id 'score_away') -eq '0') `
    ((Get-SnapshotField $id 'score_home') + ':' + (Get-SnapshotField $id 'score_away'))
$replay = Invoke-Replay -Match 'match-demo-001'
Check '[演练4] 从零回放同样回退' ($null -ne $replay -and $replay.score_home -eq 0 -and $replay.score_away -eq 0 -and $replay.completeness -eq 'retracted') `
    (('replay={0} {1}:{2}' -f $replay.completeness, $replay.score_home, $replay.score_away))

# ---------------------------------------------------------------------------
# 演练 6：非 local 或错 token → 404
# ---------------------------------------------------------------------------
Reset-LedgerForMatch 'match-demo-001'
$code = Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json')
[void](Invoke-Candidate (Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-conflict.json'))
$clusterID = Get-OpenCluster $id
Check '准备一个可裁决的冲突簇' (-not [string]::IsNullOrWhiteSpace($clusterID)) ("cluster=" + $clusterID)

$oldEnv = $env:APP_ENV
$localSvc = Start-Facts 18112
try {
    $body = @{ decision = 'reject'; entry_id = 'x' }
    $r = Invoke-Admin -Base $localSvc.Base -Method 'POST' -Path "/v1/admin/fact-conflicts/$clusterID/decisions" `
        -Body $body -IdempotencyKey 'drill-reverse-wrong-token' -Token 'wrong-token'
    Check '[演练6] 错误 token 返回 404' ($r.Status -eq 404) ("status=" + $r.Status)
    $r = Invoke-Admin -Base $localSvc.Base -Method 'GET' -Path "/v1/admin/fact-conflicts/$clusterID" -Token 'wrong-token'
    Check '[演练6] 错误 token 读簇也 404' ($r.Status -eq 404) ("status=" + $r.Status)
} finally {
    Stop-Facts $localSvc
}

# 非 local：清掉全部占位 provider 地址（非 local 环境拒绝占位值）后可启动，但管理路由不注册
$oldEnv = $env:APP_ENV
$providerKeys = @('FACTS_PROVIDER_BASE_URL', 'MODEL_PROVIDER_BASE_URL', 'REALTIME_PROVIDER_URL', 'AUTH_ISSUER_URL')
$savedProvider = @{}
foreach ($k in $providerKeys) {
    $savedProvider[$k] = [System.Environment]::GetEnvironmentVariable($k)
    Set-Item -Path ('Env:' + $k) -Value ''
}
$env:APP_ENV = 'staging'
$stagingSvc = $null
try {
    $stagingSvc = Start-Facts 18113
    $r = Invoke-Admin -Base $stagingSvc.Base -Method 'GET' -Path "/v1/admin/fact-conflicts/$clusterID"
    Check '[演练6] 非 local 环境管理端点不存在' ($r.Status -eq 404) ("status=" + $r.Status)
    $ok = Invoke-Api $stagingSvc.Base 'GET' "/v1/matches/$id/snapshot"
    Check '[演练6] 非 local 只保留公开读取' ($ok.Status -eq 200) ("status=" + $ok.Status)
} catch {
    Check '[演练6] 非 local 环境管理端点不存在' $false ('服务未能启动: ' + $_.Exception.Message)
} finally {
    if ($stagingSvc) { Stop-Facts $stagingSvc }
    if ($null -eq $oldEnv) { Remove-Item Env:APP_ENV -ErrorAction SilentlyContinue } else { $env:APP_ENV = $oldEnv }
    foreach ($k in $providerKeys) {
        if ($null -eq $savedProvider[$k]) { Remove-Item -Path ('Env:' + $k) -ErrorAction SilentlyContinue }
        else { Set-Item -Path ('Env:' + $k) -Value $savedProvider[$k] }
    }
}

$failed = Write-ScenarioResult -Name 'fact-reverse-drills' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
