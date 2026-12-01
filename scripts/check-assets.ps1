#Requires -Version 7.0
<#
.SYNOPSIS
    资产台账校验：字段完整、引用完整、未过期、有回退。

.DESCRIPTION
    按 52 号 §2.2 与 CP5b 施工设计：
      1. ledger.json 可解析，每条资产含八个必填字段
      2. 动作目录（packages/contracts/stage/actions.md）引用的资产都在台账里
      3. 每条资产的 expiry_or_review_date 未过期
      4. 每条资产除自身声明 none 外都必须有 fallback_asset，且落在台账内
      5. 台账里出现非自制资产时必须有 rights_basis（授权门未开时只允许 self-made）

    只读检查，不修改任何文件。

.PARAMETER LedgerPath
    可选。默认 packages/assets/ledger.json。

.NOTES
    退出码：0 = 全部通过；1 = 存在缺口；2 = 文件缺失或无法解析。
#>
[CmdletBinding()]
param(
    [string]$LedgerPath,
    [string]$ActionsPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($LedgerPath)) { $LedgerPath = Join-Path $repoRoot 'packages/assets/ledger.json' }
if ([string]::IsNullOrWhiteSpace($ActionsPath)) { $ActionsPath = Join-Path $repoRoot 'packages/contracts/stage/actions.md' }

$findings = New-Object System.Collections.ArrayList
function Add-Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$findings.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
}

if (-not (Test-Path -LiteralPath $LedgerPath -PathType Leaf)) {
    Write-Host '[FAIL] 缺少资产台账：packages/assets/ledger.json' -ForegroundColor Red
    exit 2
}
try {
    $ledger = Get-Content -LiteralPath $LedgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
    Write-Host '[FAIL] 资产台账无法解析' -ForegroundColor Red
    exit 2
}

$required = @('asset_id', 'asset_kind', 'human_description', 'rights_basis', 'permitted_uses',
              'expiry_or_review_date', 'modification_rule', 'fallback_asset', 'withdrawal_action')
$assets = @($ledger.assets)
Add-Check '台账至少一条资产' ($assets.Count -gt 0) ('{0} 条' -f $assets.Count)

$ids = @{}
foreach ($a in $assets) {
    $missing = @($required | Where-Object { -not $a.PSObject.Properties.Name.Contains($_) -or [string]::IsNullOrWhiteSpace([string]$a.$_) })
    Add-Check ('字段完整：' + $a.asset_id) ($missing.Count -eq 0) ($missing -join ',')
    if ($a.asset_id) { $ids[$a.asset_id] = $a }
}

# 到期
$today = Get-Date
$expired = @()
foreach ($a in $assets) {
    $raw = [string]$a.expiry_or_review_date
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParse($raw, [ref]$parsed)) {
        if ($parsed -lt $today) { $expired += $a.asset_id }
    } else {
        $expired += ($a.asset_id + '(日期不可解析)')
    }
}
Add-Check '资产未过期' ($expired.Count -eq 0) ($expired -join ',')

# 回退落在台账内
$badFallback = @()
foreach ($a in $assets) {
    $fb = [string]$a.fallback_asset
    if ([string]::IsNullOrWhiteSpace($fb) -or $fb -eq 'none') { continue }
    if (-not $ids.ContainsKey($fb)) { $badFallback += ($a.asset_id + '->' + $fb) }
}
Add-Check '回退资产在台账内' ($badFallback.Count -eq 0) ($badFallback -join ',')

# 授权门：未过门时只允许自制资产
$thirdParty = @($assets | Where-Object { ([string]$_.rights_basis) -ne 'self-made' })
Add-Check '只含自制资产（授权门未开）' ($thirdParty.Count -eq 0) (($thirdParty | ForEach-Object { $_.asset_id }) -join ',')

# 下架资产不得被目录引用
$withdrawn = @{}
foreach ($a in $assets) {
    if ($null -ne $a.PSObject.Properties['withdrawn_at'] -and -not [string]::IsNullOrWhiteSpace([string]$a.withdrawn_at)) {
        $withdrawn[$a.asset_id] = $true
    }
}

# 目录引用完整
if (Test-Path -LiteralPath $ActionsPath -PathType Leaf) {
    $referenced = @()
    foreach ($line in [System.IO.File]::ReadAllLines($ActionsPath, [System.Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if (-not $t.StartsWith('|')) { continue }
        $cells = @($t.Trim('|') -split '\|' | ForEach-Object { $_.Trim().Trim('`') })
        if ($cells.Count -lt 8) { continue }
        if ($cells[0] -eq '动作标识' -or $cells[0] -match '^-+$') { continue }
        $referenced += $cells[6]
    }
    $missing = @($referenced | Where-Object { -not $ids.ContainsKey($_) })
    Add-Check '目录引用的资产都在台账里' ($missing.Count -eq 0) (($missing | Select-Object -Unique) -join ',')

    $refWithdrawn = @($referenced | Where-Object { $withdrawn.ContainsKey($_) } | Select-Object -Unique)
    Add-Check '目录未引用已下架资产' ($refWithdrawn.Count -eq 0) ($refWithdrawn -join ',')
} else {
    Add-Check '动作目录存在' $false $ActionsPath
}

$failed = @($findings | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host '资产台账校验' -ForegroundColor Cyan
foreach ($f in $findings) {
    if ($f.Ok) { Write-Host ('[PASS] {0}  {1}' -f $f.Name, $f.Detail) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $f.Name, $f.Detail) -ForegroundColor Red }
}
Write-Host ''
Write-Host ('结果：通过 {0} / 失败 {1}' -f ($findings.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan
if ($failed.Count -gt 0) { exit 1 }
exit 0
