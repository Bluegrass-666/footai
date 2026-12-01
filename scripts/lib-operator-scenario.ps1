#Requires -Version 7.0
# OC 场景共用工具：临时名册、运营令牌请求。依赖 lib-schedule-scenario.ps1 已加载。

$script:OperatorTokenLead = 'demo-operator-token-01'      # match_lead + fact_editor
$script:OperatorTokenReviewer = 'demo-operator-token-02'  # publish_reviewer
$script:OperatorTokenExpired = 'demo-operator-token-03'   # 已过期
$script:OperatorTokenSafety = 'demo-operator-token-04'    # safety_observer
$script:OperatorRosterPath = $null

# New-OperatorRoster 生成只覆盖指定场次的临时名册，并设置 OPERATOR_ROSTER_FILE。
function New-OperatorRoster {
    param([string]$MatchID, [switch]$SelfReview, [switch]$SelfConfirm, [switch]$GlobalSafety)
    $path = Join-Path $env:TEMP ('operator-roster-' + [guid]::NewGuid().ToString('N') + '.json')
    $leadRoles = @('match_lead', 'fact_editor')
    if ($SelfReview) { $leadRoles += 'publish_reviewer' }
    $safetyRoles = @('safety_observer')
    if ($SelfConfirm) { $safetyRoles += 'publish_reviewer' }
    $safetyScope = @($MatchID)
    if ($GlobalSafety) { $safetyScope = @('*') }
    $roster = @{
        operators = @(
            @{
                operator_id   = 'op-demo-01'
                roles         = $leadRoles
                match_scope   = @($MatchID)
                valid_until   = '2030-12-31T23:59:59Z'
                token_sha256  = 'b2073cf93da37697e8e20aa40a75094cdcf7225505a488e6248dc05168adadce'
            },
            @{
                operator_id   = 'op-demo-02'
                roles         = @('publish_reviewer')
                match_scope   = @($MatchID)
                valid_until   = '2030-12-31T23:59:59Z'
                token_sha256  = 'af53255b2a4422978407e276ef6035b0c8e6ac43a39856217ee0ad5dddadcc47'
            },
            @{
                operator_id   = 'op-demo-03'
                roles         = @('match_lead')
                match_scope   = @($MatchID)
                valid_until   = '2020-01-01T00:00:00Z'
                token_sha256  = '851a82a124dbf1fcbdfd85adf5b0b3e7ab44a13ab2b6f721853274803504e514'
            },
            @{
                operator_id   = 'op-safety'
                roles         = $safetyRoles
                match_scope   = $safetyScope
                valid_until   = '2030-12-31T23:59:59Z'
                token_sha256  = '3a3e6adaae43d7892605d7facb2bd728f28b847d05dc3937d39b97fe6ce2712d'
            }
        )
    }
    [System.IO.File]::WriteAllText($path, ($roster | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
    $env:OPERATOR_ROSTER_FILE = $path
    $script:OperatorRosterPath = $path
    return $path
}

# Clear-OperatorMode 回到 fixture 模式（不配置名册）。
function Clear-OperatorMode {
    Remove-Item Env:OPERATOR_ROSTER_FILE -ErrorAction SilentlyContinue
    if ($script:OperatorRosterPath -and (Test-Path -LiteralPath $script:OperatorRosterPath)) {
        Remove-Item -LiteralPath $script:OperatorRosterPath -Force -ErrorAction SilentlyContinue
    }
    $script:OperatorRosterPath = $null
}

function Invoke-Operator {
    param(
        [string]$Base,
        [string]$Path,
        [string]$Token,
        [string]$Method = 'POST',
        [object]$Body = $null,
        [string]$IdempotencyKey
    )
    $headers = @{ 'X-Operator-Token' = $Token }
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

# Clear-FixtureDependents 清理 demo-fixture 场次的派生数据，使重复运行的场景可以重建场次。
# 只作用于 source_id='demo-fixture' 的合成场次，不触碰其他场次。
function Clear-FixtureDependents {
    $m = "match_id in (select match_id from app.matches where source_id='demo-fixture')"
    $s = "session_id in (select session_id from app.watch_sessions where match_id in (select match_id from app.matches where source_id='demo-fixture'))"
    Invoke-Sql ("delete from app.delivery_actions where $s; " +
        "delete from app.companion_turns where $s; " +
        "delete from app.voice_turns where $s; " +
        "delete from app.user_observations where $m or $s; " +
        "delete from app.recovery_challenges where $s; " +
        "delete from app.identity_challenges where $s; " +
        "delete from app.reminders where $m; " +
        "delete from app.shared_records where $m; " +
        "delete from app.schedule_changes where $m; " +
        "delete from app.operator_drafts where $m; " +
        "delete from app.operator_match_state where $m; " +
        "delete from app.operator_safety_pause where $m or scope='global'; " +
        "delete from app.operator_safety_version; " +
        "delete from app.operator_audit where $m; " +
        "delete from app.conflict_members where cluster_id in (select cluster_id from app.conflict_clusters where $m); " +
        "delete from app.conflict_clusters where $m; " +
        "delete from app.fact_ledger_entries where $m; " +
        "delete from app.match_snapshots where $m; " +
        "delete from app.watch_sessions where $m;") | Out-Null
}

# Reset-OperatorData 清理某场次的运营数据（草稿、审计、场次状态、幂等记录）。
function Reset-OperatorData {
    param([string]$MatchID)
    Invoke-Sql ("delete from app.operator_drafts where match_id='$MatchID'") | Out-Null
    Invoke-Sql ("delete from app.operator_audit where match_id='$MatchID'") | Out-Null
    Invoke-Sql ("delete from app.operator_match_state where match_id='$MatchID'") | Out-Null
    Invoke-Sql ("delete from app.operator_safety_pause where match_id='$MatchID' or scope='global'") | Out-Null
    Invoke-Sql ("delete from app.operator_safety_version") | Out-Null
    Invoke-Sql ("delete from app.operator_idempotency") | Out-Null
}
