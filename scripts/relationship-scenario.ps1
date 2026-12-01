#Requires -Version 7.0
<#
.SYNOPSIS
    CP4a 场景验收：关系许可、派生状态、隔离与幂等。

.DESCRIPTION
    验证 51 号施工设计 CP4a 任务卡的 rs1–rs12：
      1. 没有许可就不落库；本场文字与结束控制不受影响
      2. 保存一项许可后能力恰好多一项
      3. 撤回后能力立即减少，且下一次写入被拒
      4. 同键重放返回同一张卡；旧版本写入被拒
      5. 连看多场、高频改设置都不会自动升级
      6. 共用设备新会话从初始开始
      7. 界面文案不出现状态名
      8. 共享显示下拒绝私人许可
      9. 观赛偏好进入"共同观赛"，撤回后退回"已校准"

    只使用 demo-001 与测试字符串，不写入真实用户内容。

.PARAMETER Case
    rs1..rs12 或 all（默认 all）。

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
$port = 18085
$base = "http://127.0.0.1:$port"

$validCases = @('rs1', 'rs2', 'rs3', 'rs4', 'rs5', 'rs6', 'rs7', 'rs8', 'rs9', 'rs10', 'rs11', 'rs12')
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

if ((Invoke-Sql "select count(*) from app.schema_migrations where version = '0019'") -ne '1') {
    Write-Host '[FAIL] 缺少迁移 0019；先运行 docker compose run --rm migrate' -ForegroundColor Red
    exit 2
}

New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
Push-Location $repoRoot
try {
    & go build -o (Join-Path $binRoot 'gateway-relationship.exe') './services/gateway/cmd/gateway'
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
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Json = $json }
}

function Start-Gateway {
    param([string]$Identity, [string]$Relationship)
    $env:GATEWAY_ADDR = "127.0.0.1:$port"
    $env:FEATURE_STABLE_IDENTITY = $Identity
    $env:FEATURE_RELATIONSHIP_MEMORY = $Relationship
    $p = Start-Process -FilePath (Join-Path $binRoot 'gateway-relationship.exe') -PassThru -WindowStyle Hidden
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

# New-VerifiedSession 建立会话并升到 verified，返回会话、主体与请求头。
function New-VerifiedSession {
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $sid = $r.Json.session_id
    [void]$script:created.Add($sid)
    $hdr = @{ 'X-Watch-Session' = $sid }
    $r = Invoke-Api 'POST' "/v1/watch-sessions/$sid/identity-requests" @{ display_name = '许可测试' } $hdr
    $code = $r.Json.demo_code
    [void](Invoke-Api 'POST' "/v1/identity-confirmations/$($r.Json.challenge_id)" @{ code = $code })
    $me = Invoke-Api 'GET' '/v1/subjects/me' $null $hdr
    [void]$script:subjects.Add($me.Json.subject_id)
    return [pscustomobject]@{ SessionID = $sid; SubjectID = $me.Json.subject_id; Headers = $hdr }
}

function Get-State {
    param([hashtable]$Headers)
    $r = Invoke-Api 'GET' '/v1/relationship-state' $null $Headers
    return $r
}

$script:created = New-Object System.Collections.ArrayList
$script:subjects = New-Object System.Collections.ArrayList
$oldAddr = $env:GATEWAY_ADDR
$oldIdentity = $env:FEATURE_STABLE_IDENTITY
$oldRel = $env:FEATURE_RELATIONSHIP_MEMORY
$proc = $null

try {
    # ---------- A. 开关关闭：整组不可达，本场不受影响 ----------
    $proc = Start-Gateway 'true' 'false'
    $r = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $offSid = $r.Json.session_id
    if ($offSid) { [void]$script:created.Add($offSid) }
    $offHdr = @{ 'X-Watch-Session' = $offSid }
    $r = Invoke-Api 'GET' '/v1/consents' $null $offHdr
    Check 'rs1' '关系开关关闭时 /v1/consents 不可达' ($r.Status -eq 404) ("status=" + $r.Status)
    $r = Invoke-Api 'GET' '/v1/relationship-state' $null $offHdr
    Check 'rs1' '关系开关关闭时 /v1/relationship-state 不可达' ($r.Status -eq 404) ("status=" + $r.Status)
    $r = Invoke-Api 'GET' "/v1/watch-sessions/$offSid" $null $offHdr
    Check 'rs1' '开关关闭时本场仍可用' ($r.Status -eq 200) ("status=" + $r.Status)
    Stop-Gateway $proc; $proc = $null

    # ---------- B. 开关打开 ----------
    $proc = Start-Gateway 'true' 'true'
    $guest = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
    $guestSid = $guest.Json.session_id
    [void]$script:created.Add($guestSid)
    $guestHdr = @{ 'X-Watch-Session' = $guestSid }

    # rs6 / rs8 需要多个没有保存过任何东西的会话
    if (Want 'rs6' -or Want 'rs8') {
        $states = @()
        for ($i = 0; $i -lt 5; $i++) {
            $s = Invoke-Api 'POST' '/v1/watch-sessions' @{ match_id = 'demo-001'; mode = 'quiet' }
            $gid = $s.Json.session_id
            [void]$script:created.Add($gid)
            $st = Invoke-Api 'GET' '/v1/relationship-state' $null @{ 'X-Watch-Session' = $gid }
            $states += [pscustomobject]@{ Status = $st.Status; State = $st.Json.state; Caps = @($st.Json.active_capabilities).Count }
        }
        Check 'rs6' '连看 5 场、0 次保存后仍为 initial' (@($states | Where-Object { $_.State -eq 'initial' -and $_.Caps -eq 0 }).Count -eq 5) `
            (($states | ForEach-Object { $_.State }) -join ',')
        Check 'rs8' '共用设备新会话从初始开始且不读旧资料' (@($states | Where-Object { $_.Caps -eq 0 }).Count -eq 5) 'caps 全为 0'
    }

    $s = New-VerifiedSession
    $hdr = $s.Headers
    $idem = { param($k) @{ 'Idempotency-Key' = $k } }

    # rs1：没有许可时写入被拒，本场不受影响
    if (Want 'rs1') {
        $r = Invoke-Api 'GET' '/v1/relationship-state' $null $guestHdr
        Check 'rs1' '访客没有许可时状态为 initial' ($r.Status -eq 200 -and $r.Json.state -eq 'initial') ("state=" + $r.Json.state)
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = '访客不应写入' } ($guestHdr + (& $idem 'rs1-guest'))
        Check 'rs1' '访客保存偏好仍被拒为 identity_required' ($r.Status -eq 403 -and $r.Json.code -eq 'identity_required') ("status=" + $r.Status + " code=" + $r.Json.code)
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = '下一场沿用' } ($hdr + (& $idem 'rs1-pref'))
        Check 'rs1' '无许可保存受保护对象返回 CONSENT_REQUIRED' ($r.Status -eq 403 -and $r.Json.code -eq 'CONSENT_REQUIRED') ("status=" + $r.Status + " code=" + $r.Json.code)
        $r = Invoke-Api 'GET' "/v1/watch-sessions/$($s.SessionID)" $null $hdr
        Check 'rs1' '被拒后本场功能不受影响' ($r.Status -eq 200)
        $r = Invoke-Api 'GET' '/v1/relationship-state' $null $hdr
        Check 'rs1' '无许可时状态为 initial 且能力集为空' ($r.Status -eq 200 -and $r.Json.state -eq 'initial' -and @($r.Json.active_capabilities).Count -eq 0)
    }

    # rs2：保存一项表达许可，能力恰好多一项
    if (Want 'rs2') {
        $body = @{ consent_type = 'expression_preference'; scope = 'info_density' }
        $r = Invoke-Api 'POST' '/v1/consents' $body ($hdr + (& $idem 'rs2-c1'))
        Check 'rs2' '保存许可返回 201 与说明版本' ($r.Status -eq 201 -and $r.Json.notice_version -eq 'consent-v1') ("status=" + $r.Status)
        $st = Get-State $hdr
        Check 'rs2' '状态变为 calibrated 且能力集恰为一项' ($st.Json.state -eq 'calibrated' -and (@($st.Json.active_capabilities) -join ',') -eq 'info_density') ("state=" + $st.Json.state + " caps=" + (@($st.Json.active_capabilities) -join ','))
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'info_density'; value = @{ level = 'low' }; purpose = '下一场沿用' } ($hdr + (& $idem 'rs2-pref'))
        Check 'rs2' '有许可后可以保存对应对象' ($r.Status -eq 201) ("status=" + $r.Status)

        # rs4：同键重放
        $r = Invoke-Api 'POST' '/v1/consents' $body ($hdr + (& $idem 'rs2-c1'))
        $list = Invoke-Api 'GET' '/v1/consents' $null $hdr
        Check 'rs4' '同键重放不产生第二张卡' ($r.Status -eq 201 -and @($list.Json.consents).Count -eq 1) ("count=" + @($list.Json.consents).Count)

        # 无 scope 的批量写入
        $r = Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference' } ($hdr + (& $idem 'rs2-noscope'))
        Check 'rs2' '缺少范围的批量写入被拒' ($r.Status -eq 400 -and $r.Json.code -eq 'bad_request') ("status=" + $r.Status)
    }

    # rs5：旧版本写入被拒
    if (Want 'rs5') {
        $r = Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference'; scope = 'info_density'; expected_version = 99 } ($hdr + (& $idem 'rs5-old'))
        Check 'rs5' '旧版本写入返回 version_conflict' ($r.Status -eq 409 -and $r.Json.code -eq 'version_conflict') ("status=" + $r.Status + " code=" + $r.Json.code)
    }

    # rs7：高频修改只认最新
    if (Want 'rs7') {
        [void](Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference'; scope = 'sound_mode' } ($hdr + (& $idem 'rs7-a')))
        [void](Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference'; scope = 'sound_mode'; state = 'paused' } ($hdr + (& $idem 'rs7-b')))
        $r = Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference'; scope = 'sound_mode'; state = 'granted' } ($hdr + (& $idem 'rs7-c'))
        $st = Get-State $hdr
        $caps = @($st.Json.active_capabilities)
        Check 'rs7' '高频修改以最新一次为准' ($r.Status -eq 201 -and $caps -contains 'sound_mode' -and $r.Json.purpose_version -ge 3) ("version=" + $r.Json.purpose_version)
        [void](Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference'; scope = 'sound_mode'; state = 'revoked' } ($hdr + (& $idem 'rs7-d')))
    }

    # rs11 / rs12：观赛偏好
    if (Want 'rs11' -or Want 'rs12') {
        $r = Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'match_preference'; scope = 'team_preference' } ($hdr + (& $idem 'rs11-c1'))
        Check 'rs11' '观赛许可创建成功' ($r.Status -eq 201) ("status=" + $r.Status)
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'team_preference'; value = @{ team_id = 'demo-team-a' }; purpose = '过滤解释与术语' } ($hdr + (& $idem 'rs11-pref'))
        Check 'rs11' '观赛偏好可保存' ($r.Status -eq 201) ("status=" + $r.Status)

        # 固定形状的内容必须当场拒绝，不能落到库里变成 503
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'explains_terms'; value = 'yes'; purpose = '形状不对' } ($hdr + (& $idem 'rs11-bad1'))
        Check 'rs11' '内容形状不对被拒为 422' ($r.Status -eq 422 -and $r.Json.code -eq 'unsupported_preference_value') ("status=" + $r.Status + " code=" + $r.Json.code)
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'team_preference'; value = @{ team_name = '缺 team_id' }; purpose = '形状不对' } ($hdr + (& $idem 'rs11-bad2'))
        Check 'rs11' '缺少 team_id 的主队偏好被拒为 422' ($r.Status -eq 422) ("status=" + $r.Status)
        $st = Get-State $hdr
        Check 'rs11' '状态进入 shared_watching' ($st.Json.state -eq 'shared_watching' -and (@($st.Json.active_capabilities) -contains 'team_preference')) ("state=" + $st.Json.state)

        $r = Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'match_preference'; scope = 'team_preference'; state = 'revoked' } ($hdr + (& $idem 'rs12-rev'))
        $st = Get-State $hdr
        Check 'rs12' '撤回观赛许可后退回 calibrated' ($r.Status -eq 201 -and $st.Json.state -eq 'calibrated' -and -not (@($st.Json.active_capabilities) -contains 'team_preference')) ("state=" + $st.Json.state)
    }

    # rs3：撤回表达许可后能力减少，且写入再次被拒
    if (Want 'rs3') {
        $r = Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference'; scope = 'info_density'; state = 'revoked' } ($hdr + (& $idem 'rs3-rev'))
        $st = Get-State $hdr
        Check 'rs3' '撤回后能力集不再包含该项' ($r.Status -eq 201 -and -not (@($st.Json.active_capabilities) -contains 'info_density')) ("caps=" + (@($st.Json.active_capabilities) -join ','))
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'info_density'; value = @{ level = 'high' }; purpose = '撤回后不应写入' } ($hdr + (& $idem 'rs3-pref'))
        Check 'rs3' '撤回后再次写入被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'CONSENT_REQUIRED') ("status=" + $r.Status)
    }

    # rs3 附：到期后的写入是 CONSENT_EXPIRED，不是静默放行
    if (Want 'rs3') {
        $soon = (Get-Date).ToUniversalTime().AddSeconds(2).ToString('yyyy-MM-ddTHH:mm:ssZ')
        [void](Invoke-Api 'POST' '/v1/consents' @{ consent_type = 'expression_preference'; scope = 'quiet_default'; expires_at = $soon } ($hdr + (& $idem 'rs3-exp')))
        Start-Sleep -Seconds 3
        $r = Invoke-Api 'POST' '/v1/preferences' @{ kind = 'quiet_default'; value = @{ on = $true }; purpose = '到期后不应写入' } ($hdr + (& $idem 'rs3-exp-pref'))
        Check 'rs3' '许可到期后写入返回 CONSENT_EXPIRED' ($r.Status -eq 409 -and $r.Json.code -eq 'CONSENT_EXPIRED') ("status=" + $r.Status + " code=" + $r.Json.code)

        # rs3 附：全部撤回回到初始，但已保存的对象不被顺手删除
        $r = Invoke-Api 'POST' '/v1/consents/reset' @{} ($hdr + (& $idem 'rs3-reset'))
        $st = Get-State $hdr
        Check 'rs3' '全部撤回后状态回到 initial 且能力集为空' ($r.Status -eq 200 -and $st.Json.state -eq 'initial' -and @($st.Json.active_capabilities).Count -eq 0) ("state=" + $st.Json.state)
        $prefs = Invoke-Api 'GET' '/v1/preferences' $null $hdr
        Check 'rs3' '撤回许可不删除已保存的对象' ($prefs.Status -eq 200 -and @($prefs.Json.preferences).Count -ge 1) ("count=" + @($prefs.Json.preferences).Count)
    }

    # rs10：共享显示下拒绝私人许可
    if (Want 'rs10') {
        $r = Invoke-Api 'PATCH' "/v1/watch-sessions/$($s.SessionID)/environment" @{ display_mode = 'shared' } $s.Headers
        Check 'rs10' '切到共享显示' ($r.Status -eq 200 -and $r.Json.display_mode -eq 'shared')
        $r = Invoke-Api 'GET' '/v1/consents' $null $hdr
        Check 'rs10' '共享显示下读取许可被拒' ($r.Status -eq 403 -and $r.Json.code -eq 'unauthorized_scope') ("status=" + $r.Status)
        $r = Invoke-Api 'GET' '/v1/relationship-state' $null $hdr
        Check 'rs10' '共享显示下读取状态被拒' ($r.Status -eq 403) ("status=" + $r.Status)
        [void](Invoke-Api 'PATCH' "/v1/watch-sessions/$($s.SessionID)/environment" @{ display_mode = 'personal' } $s.Headers)
    }

    # rs9：界面文案不含状态名与等级词（源码级快照断言）
    if (Want 'rs9') {
        $clientRoot = Join-Path $repoRoot 'apps/companion_client/lib'
        # 只看会被渲染的内容：跳过整行注释，避免注释里的举例词造成假失败。
        $lines = Get-ChildItem -Path $clientRoot -Recurse -Filter *.dart |
            ForEach-Object { [System.IO.File]::ReadAllLines($_.FullName, [System.Text.Encoding]::UTF8) }
        $text = (@($lines | Where-Object { $_.TrimStart() -notmatch '^//' }) -join "`n")
        $banned = @('已校准', '共同观赛', '长期默契', '亲密度', '解锁', '升级')
        $hits = @($banned | Where-Object { $text.Contains($_) })
        # 「初始」是普通词，不在此断言；四个状态名里其余三个必须一处不出现。
        Check 'rs9' '客户端文案不含状态名与等级词' ($hits.Count -eq 0) ($hits -join ',')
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
        scenario = 'relationship'; stage = 'CP4a'; cases = $caseList
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
        checks = $script:checks
    }
    [System.IO.File]::WriteAllText($reportFull, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

if ($failed.Count -gt 0) { exit 1 }
exit 0
