#Requires -Version 7.0
<#
.SYNOPSIS
    OC2 场景：越权、过期、越范围与模式切换。
#>
[CmdletBinding()]
param([string]$ReportPath)

. (Join-Path $PSScriptRoot 'lib-schedule-scenario.ps1')
. (Join-Path $PSScriptRoot 'lib-operator-scenario.ps1')

Initialize-ScheduleScenario
Clear-FixtureDependents
Reset-FixtureData
Build-Facts

$fixture = Join-Path $script:RepoRoot 'infrastructure/fixtures/sources/fixture-schedule.json'
$code = Invoke-Refresh $fixture
Check '赛程 fixture 就绪' ($code -eq 0) ('exit=' + $code)

$id = Get-MatchID 'match-demo-001'
Check '演练场次存在' (-not [string]::IsNullOrWhiteSpace($id)) ('id=' + $id)
if ([string]::IsNullOrWhiteSpace($id)) { exit 1 }
Reset-OperatorData $id

$body = @{ match_id = $id; state = 'running'; expected_version = 0; reason_category = 'source_confirmed' }

$null = New-OperatorRoster $id
$svc = Start-Facts 18097
try {
    $r = Invoke-Operator -Base $svc.Base -Path '/v1/admin/operator/match-state' `
        -Token 'wrong-token' -IdempotencyKey ([guid]::NewGuid().ToString()) -Body $body
    Check '错误 token 返回 404' ($r.Status -eq 404) ('status=' + $r.Status)

    $r = Invoke-Operator -Base $svc.Base -Path '/v1/admin/operator/match-state' `
        -Token $script:OperatorTokenExpired -IdempotencyKey ([guid]::NewGuid().ToString()) -Body $body
    Check '过期令牌返回 403 expired' ($r.Status -eq 403 -and $r.Json.code -eq 'expired') ('status=' + $r.Status)

    $r = Invoke-Operator -Base $svc.Base -Path '/v1/admin/operator/match-state' `
        -Token $script:OperatorTokenReviewer -IdempotencyKey ([guid]::NewGuid().ToString()) -Body $body
    Check '角色不足返回 403 not_authorized' ($r.Status -eq 403 -and $r.Json.code -eq 'not_authorized') ('status=' + $r.Status)

    $over = @{ match_id = 'not-in-scope'; state = 'running'; expected_version = 0; reason_category = 'source_confirmed' }
    $r = Invoke-Operator -Base $svc.Base -Path '/v1/admin/operator/match-state' `
        -Token $script:OperatorTokenLead -IdempotencyKey ([guid]::NewGuid().ToString()) -Body $over
    Check '场次越范围返回 403 out_of_scope' ($r.Status -eq 403 -and $r.Json.code -eq 'out_of_scope') ('status=' + $r.Status)

    $r = Invoke-Api -Base $svc.Base -Method 'GET' -Path '/v1/admin/fact-conflicts/whatever' `
        -Headers @{ 'X-Admin-Token' = 'local-ledger-token' }
    Check '名册模式下旧管理令牌失效' ($r.Status -eq 404) ('status=' + $r.Status)

    # 冲突端点必须按簇所属场次校验范围
    $other = Invoke-Sql "select match_id from app.matches where match_id <> '$id' order by match_id limit 1"
    if (-not [string]::IsNullOrWhiteSpace($other)) {
        Invoke-Sql "insert into app.conflict_clusters (cluster_id, match_id, slot, status, strategy) values ('oc-scope-test','$other','goal_event','waiting','manual') on conflict do nothing" | Out-Null
        $r = Invoke-Api -Base $svc.Base -Method 'GET' -Path '/v1/admin/fact-conflicts/oc-scope-test' `
            -Headers @{ 'X-Operator-Token' = $script:OperatorTokenReviewer }
        Check '冲突端点校验场次范围' ($r.Status -eq 403 -and $r.Json.code -eq 'out_of_scope') ('status=' + $r.Status)
        Invoke-Sql "delete from app.conflict_clusters where cluster_id='oc-scope-test'" | Out-Null
    }

    # 非法理由类别在入口被拒，不落到数据库
    $bad = @{ match_id = $id; state = 'running'; expected_version = 0; reason_category = 'foo' }
    $r = Invoke-Operator -Base $svc.Base -Path '/v1/admin/operator/match-state' `
        -Token $script:OperatorTokenLead -IdempotencyKey ([guid]::NewGuid().ToString()) -Body $bad
    Check '非法理由类别返回 400' ($r.Status -eq 400 -and $r.Json.code -eq 'invalid_request') ('status=' + $r.Status)

    $rejected = Invoke-Sql ("select count(*) from app.operator_audit where match_id='$id' and result='rejected'")
    Check '拒绝已留下审计' ([int]$rejected -ge 2) ('rows=' + $rejected)

    $state = Invoke-Sql ("select coalesce(state,'preparing') from app.operator_match_state where match_id='$id'")
    Check '拒绝未改变场次状态' ([string]::IsNullOrWhiteSpace($state)) ('state=' + $state)
} finally {
    Stop-Facts $svc
}

Clear-OperatorMode
$fixtureSvc = Start-Facts 18098
try {
    $r = Invoke-Operator -Base $fixtureSvc.Base -Path '/v1/admin/operator/match-state' `
        -Token $script:OperatorTokenLead -IdempotencyKey ([guid]::NewGuid().ToString()) -Body $body
    Check '未配置名册时运营入口 404' ($r.Status -eq 404) ('status=' + $r.Status)
} finally {
    Stop-Facts $fixtureSvc
}

$failed = Write-ScenarioResult -Name 'ops-unauthorized' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
