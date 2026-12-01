#Requires -Version 7.0
<#
.SYNOPSIS
    OC4 场景：重复发布只产生一次用户可见影响。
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
if ([string]::IsNullOrWhiteSpace($id)) { Check '演练场次存在' $false; exit 1 }

Reset-OperatorData $id
$null = New-OperatorRoster $id
$env:OPERATOR_TOKEN = $script:OperatorTokenLead

$candidate = Join-Path $script:RepoRoot 'infrastructure/fixtures/events/goal-home.json'
$code = Invoke-Candidate $candidate
Check '候选应用成功' ($code -eq 0) ('exit=' + $code)
$candidateID = Invoke-Sql ("select entry_id from app.fact_ledger_entries where match_id='$id' and entry_type='candidate' order by position limit 1")

$svc = Start-Facts 18106
try {
    $out = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action create -Match $id -Candidate $candidateID -Reason '重复发布演练' -Base $svc.Base 2>&1 | Out-String
    $draftID = ($out | ConvertFrom-Json).draft_id
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-draft.ps1') `
        -Action submit -DraftID $draftID -ExpectedRevision 1 -Base $svc.Base 2>&1
    $null = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-match.ps1') `
        -Match $id -State running -ExpectedVersion 0 -Base $svc.Base 2>&1

    $env:OPERATOR_TOKEN = $script:OperatorTokenReviewer
    $key = 'dup-publish-1'
    $out1 = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion 0 `
        -ReasonCategory source_confirmed -IdempotencyKey $key -Base $svc.Base 2>&1 | Out-String
    Check '首次发布成功' (($out1 | ConvertFrom-Json).draft.status -eq 'published') $out1

    $confirmedAfterFirst = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
    $versionAfterFirst = Invoke-Sql ("select max(version) from app.match_snapshots where match_id='$id'")
    Check '首次发布产生一条确认' ([int]$confirmedAfterFirst -eq 1) ('confirmed=' + $confirmedAfterFirst)

    $out2 = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion 0 `
        -ReasonCategory source_confirmed -IdempotencyKey $key -Base $svc.Base 2>&1 | Out-String
    $confirmedAfterReplay = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
    $versionAfterReplay = Invoke-Sql ("select max(version) from app.match_snapshots where match_id='$id'")
    Check '同键重放返回首次结果' ($out2 -match 'published') ('raw=' + $out2.Trim())
    Check '重放不新增确认' ([int]$confirmedAfterReplay -eq 1) ('confirmed=' + $confirmedAfterReplay)
    Check '重放不新增快照版本' ([int]$versionAfterReplay -eq [int]$versionAfterFirst) ('before=' + $versionAfterFirst + ' after=' + $versionAfterReplay)

    $out3 = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision publish -ExpectedRevision 3 -ExpectedSnapshotVersion 0 `
        -ReasonCategory source_confirmed -IdempotencyKey 'dup-publish-2' -Base $svc.Base 2>&1 | Out-String
    $confirmedAfterOther = Invoke-Sql ("select count(*) from app.fact_ledger_entries where match_id='$id' and entry_type='confirmed'")
    Check '换键重复发布被状态拒绝' ($out3 -match 'transition_not_allowed') ('raw=' + $out3.Trim())
    Check '换键也不新增确认' ([int]$confirmedAfterOther -eq 1) ('confirmed=' + $confirmedAfterOther)

    $records = Invoke-Sql "select count(*) from app.operator_idempotency where operation_key='dup-publish-1'"
    Check '首次结果已记录' ([int]$records -eq 1) ('rows=' + $records)

    # 回放必须发生在鉴权之后：伪造 token 不能拿到首次响应
    $outBad = & pwsh -NoProfile -File (Join-Path $script:RepoRoot 'scripts/operator-decide.ps1') `
        -Draft $draftID -Decision publish -ExpectedRevision 2 -ExpectedSnapshotVersion 0 `
        -ReasonCategory source_confirmed -IdempotencyKey $key -Token 'forged-token' -Base $svc.Base 2>&1 | Out-String
    Check '伪造 token 不能回放首次结果' ($outBad -match 'not_found') ('raw=' + $outBad.Trim())
} finally {
    Stop-Facts $svc
    Remove-Item Env:OPERATOR_TOKEN -ErrorAction SilentlyContinue
    Clear-OperatorMode
}

$failed = Write-ScenarioResult -Name 'duplicate-publish' -ReportPath $ReportPath
if ($failed -gt 0) { exit 1 }
exit 0
