#Requires -Version 5.1
<#
.SYNOPSIS
    S0 红线静态扫描：默认关闭、真实密钥、外部地址、本机配置入库、个人路径。

.DESCRIPTION
    阻断项（发现即失败）：
      1. 配置文件中 FEATURE_* 不是 false
      2. 八个高风险开关未在 .env.example 显式登记
      3. 任何文本文件出现常见真实密钥前缀
      4. 配置文件中出现指向非本机、非保留域名的服务地址（文档与决策记录不在此列）
      5. .env.local 被 git 跟踪

    警告项（不阻断，但需在交接记录中说明）：
      6. .env.local 存在但未被 .gitignore 覆盖
      7. 文件中出现个人绝对路径

    本脚本只读：不修改任何文件、不打印密钥值（只报告位置）、不联网。

.PARAMETER ReportPath
    可选。把结果写成 Markdown 报告。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-defaults.ps1

.NOTES
    退出码：0 = 未发现阻断项；1 = 存在阻断项；2 = 运行条件不满足（如无文件可扫描）。
#>
[CmdletBinding()]
param(
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$findings = New-Object System.Collections.ArrayList

function Add-Finding {
    param(
        [string]$Level,
        [string]$Rule,
        [string]$File,
        [int]$Line,
        [string]$Detail
    )
    [void]$findings.Add([pscustomobject]@{
        Level  = $Level
        Rule   = $Rule
        File   = $File
        Line   = $Line
        Detail = $Detail
    })
}

function Test-TextFile {
    param([string]$Path)
    try {
        $info = New-Object System.IO.FileInfo($Path)
        if ($info.Length -gt 2MB) { return $false }
        $fs = [System.IO.File]::OpenRead($Path)
        try {
            $buf = New-Object byte[] 512
            $n = $fs.Read($buf, 0, 512)
            for ($i = 0; $i -lt $n; $i++) {
                if ($buf[$i] -eq 0) { return $false }
            }
        } finally {
            $fs.Close()
        }
        return $true
    } catch {
        return $false
    }
}

# ---------------------------------------------------------------------------
# 1. 文件清单（优先用 git 跟踪列表，避免扫描构建产物）
# ---------------------------------------------------------------------------
$isRepo = Test-Path -LiteralPath (Join-Path $repoRoot '.git')
$relFiles = @()

if ($isRepo) {
    # --cached 覆盖已跟踪文件，--others --exclude-standard 覆盖尚未提交但未被忽略的文件，
    # 否则新增脚本/文档会在首次提交前逃过扫描。
    $gitOut = & git -C $repoRoot ls-files --cached --others --exclude-standard 2>$null
    if ($LASTEXITCODE -eq 0 -and $null -ne $gitOut) {
        $relFiles = @($gitOut | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)
    }
}

if ($relFiles.Count -eq 0) {
    $relFiles = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File -Force |
        Where-Object { $_.FullName -notmatch '\\\.git\\' } |
        ForEach-Object { $_.FullName.Substring($repoRoot.Length + 1).Replace('\', '/') })
}

if ($relFiles.Count -eq 0) {
    Write-Host '[FAIL] 没有可扫描的文件，检查工作区路径。' -ForegroundColor Red
    exit 2
}

$textFiles = @()
foreach ($rel in $relFiles) {
    $full = Join-Path $repoRoot ($rel -replace '/', '\')
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    if (Test-TextFile -Path $full) {
        $textFiles += [pscustomobject]@{ Rel = $rel; Full = $full }
    }
}

# ---------------------------------------------------------------------------
# 2. 检查一：FEATURE_* 默认关闭且显式登记
# ---------------------------------------------------------------------------
$requiredFeatures = @(
    'FEATURE_CROSS_MATCH_MEMORY',
    'FEATURE_POST_MATCH_NOTIFICATIONS',
    'FEATURE_VOICE_TRANSCRIPT_RETENTION',
    'FEATURE_PROACTIVE_COMPANION',
    'FEATURE_LIVE2D_HIGH_INTENSITY',
    'FEATURE_RESEARCH_RECRUITMENT',
    'FEATURE_STABLE_IDENTITY',
    'FEATURE_IDENTITY_RECOVERY',
    'FEATURE_RELATIONSHIP_MEMORY',
    'FEATURE_REALTIME'
)

$configFiles = @($textFiles | Where-Object {
    $_.Rel -match '(^|/)\.env' -or $_.Rel -match '(^|/)infrastructure/.*\.(ya?ml)$'
})

$envExampleRel = '.env.example'
$hasEnvExample = $false
$seenFeatures = @{}

foreach ($f in $configFiles) {
    if ($f.Rel -eq $envExampleRel) { $hasEnvExample = $true }
    $lines = [System.IO.File]::ReadAllLines($f.Full, [System.Text.Encoding]::UTF8)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $m = [regex]::Match($lines[$i], '^\s*(FEATURE_[A-Z0-9_]+)\s*=\s*(.+?)\s*$')
        if (-not $m.Success) { continue }
        $name = $m.Groups[1].Value
        $value = $m.Groups[2].Value.Trim('"').Trim("'")
        $seenFeatures[$name] = $true
        if ($value -notmatch '^(false|0|no)$') {
            Add-Finding -Level 'BLOCK' -Rule 'FEATURE_DEFAULT' -File $f.Rel -Line ($i + 1) `
                -Detail ("{0} = {1}；首轮必须为 false" -f $name, $value)
        }
    }
}

if (-not $hasEnvExample) {
    Add-Finding -Level 'BLOCK' -Rule 'ENV_EXAMPLE' -File '.env.example' -Line 0 `
        -Detail '缺少变量分类模板，无法核验高风险默认与占位值'
} else {
    foreach ($need in $requiredFeatures) {
        if (-not $seenFeatures.ContainsKey($need)) {
            Add-Finding -Level 'BLOCK' -Rule 'FEATURE_MISSING' -File $envExampleRel -Line 0 `
                -Detail ("缺少高风险开关 {0}（未设置视为 false，但必须显式登记）" -f $need)
        }
    }
}

# ---------------------------------------------------------------------------
# 3. 检查二：真实密钥前缀
# ---------------------------------------------------------------------------
$secretRules = @(
    [pscustomobject]@{ Name = 'AWS Access Key'; Pattern = 'AKIA[0-9A-Z]{16}' },
    [pscustomobject]@{ Name = 'API Key (sk-)'; Pattern = '\bsk-[A-Za-z0-9_\-]{20,}' },
    [pscustomobject]@{ Name = 'GitHub PAT (classic)'; Pattern = 'ghp_[A-Za-z0-9]{36}' },
    [pscustomobject]@{ Name = 'GitHub PAT (fine-grained)'; Pattern = 'github_pat_[A-Za-z0-9_]{22,}' },
    [pscustomobject]@{ Name = 'Slack Token'; Pattern = 'xox[baprs]-[A-Za-z0-9\-]{10,}' },
    [pscustomobject]@{ Name = 'Private Key Block'; Pattern = '-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----' }
)

foreach ($f in $textFiles) {
    $lines = [System.IO.File]::ReadAllLines($f.Full, [System.Text.Encoding]::UTF8)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        foreach ($rule in $secretRules) {
            if ([regex]::IsMatch($lines[$i], $rule.Pattern)) {
                Add-Finding -Level 'BLOCK' -Rule 'SECRET_PATTERN' -File $f.Rel -Line ($i + 1) `
                    -Detail ("疑似{0}：值不在此处打印，立即移除并轮换" -f $rule.Name)
            }
        }
    }
}

# ---------------------------------------------------------------------------
# 4. 检查三：外部服务地址
# ---------------------------------------------------------------------------
$urlPattern = '(?i)\b(?:https?|wss?)://([^\s"''\)\]\},;]+)'
$allowedHosts = @('localhost', '127.0.0.1', '::1', '[::1]', '0.0.0.0')

function Test-AllowedHost {
    param([string]$HostName)
    if ([string]::IsNullOrWhiteSpace($HostName)) { return $false }
    $h = $HostName.ToLowerInvariant()
    if ($allowedHosts -contains $h) { return $true }
    if ($h.EndsWith('.invalid')) { return $true }                                   # 保留域名，故意不可解析
    if ($h -eq 'example.com' -or $h.EndsWith('.example.com')) { return $true }      # 文档保留域名
    if ($h -eq 'example.org' -or $h.EndsWith('.example.org')) { return $true }
    return $false
}

# 作用域说明：外部地址只对**配置文件**设限（.env*、yaml/yml/json/toml/ini/conf）。
# 文档与决策记录中引用公开资料、依赖镜像等 URL 是正常写作，不应阻断；
# 真正危险的是把外部端点写进运行配置，让进程在 local 环境连向未知服务。
$endpointFiles = @($textFiles | Where-Object {
    $_.Rel -match '(^|/)\.env' -or $_.Rel -match '\.(ya?ml|json|toml|ini|conf|config)$'
})

foreach ($f in $endpointFiles) {
    $lines = [System.IO.File]::ReadAllLines($f.Full, [System.Text.Encoding]::UTF8)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        # 整行注释不参与运行配置，其中的文档链接不算服务地址
        if ($lines[$i].TrimStart().StartsWith('#')) { continue }
        foreach ($m in [regex]::Matches($lines[$i], $urlPattern)) {
            $authority = $m.Groups[1].Value
            $hostName = ($authority -split '[/?#]')[0]
            $hostOnly = ($hostName -split ':')[0]
            if ([string]::IsNullOrWhiteSpace($hostOnly)) { continue }
            if (-not (Test-AllowedHost -HostName $hostOnly)) {
                Add-Finding -Level 'BLOCK' -Rule 'EXTERNAL_ADDRESS' -File $f.Rel -Line ($i + 1) `
                    -Detail ("地址指向 {0}；local 环境只允许本机或 .invalid / example 占位" -f $hostOnly)
            }
        }
    }
}

# ---------------------------------------------------------------------------
# 5. 检查四：.env.local 不得入库
# ---------------------------------------------------------------------------
if ($isRepo) {
    $tracked = & git -C $repoRoot ls-files -- '.env.local' 2>$null
    if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace(($tracked | Out-String))) {
        Add-Finding -Level 'BLOCK' -Rule 'ENV_TRACKED' -File '.env.local' -Line 0 `
            -Detail '本机变量文件被 git 跟踪：执行 git rm --cached .env.local，并轮换其中出现过的真实值'
    }
}

$envLocalPath = Join-Path $repoRoot '.env.local'
if (Test-Path -LiteralPath $envLocalPath -PathType Leaf) {
    if ($isRepo) {
        & git -C $repoRoot check-ignore -q '.env.local' 2>$null
        if ($LASTEXITCODE -ne 0) {
            Add-Finding -Level 'WARN' -Rule 'ENV_NOT_IGNORED' -File '.env.local' -Line 0 `
                -Detail '文件存在但未被 .gitignore 覆盖，先补忽略规则再继续'
        }
    } else {
        Add-Finding -Level 'WARN' -Rule 'ENV_NOT_IGNORED' -File '.env.local' -Line 0 `
            -Detail '工作区不是 git 仓库，无法证明该文件不会被提交'
    }
}

# ---------------------------------------------------------------------------
# 6. 检查五：个人绝对路径（警告）
# ---------------------------------------------------------------------------
foreach ($f in $textFiles) {
    $lines = [System.IO.File]::ReadAllLines($f.Full, [System.Text.Encoding]::UTF8)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        if ([regex]::IsMatch($lines[$i], '(?i)\b[A-Z]:\\+Users\\+[A-Za-z0-9._\-]+')) {
            Add-Finding -Level 'WARN' -Rule 'PERSONAL_PATH' -File $f.Rel -Line ($i + 1) `
                -Detail '出现个人绝对路径；交接与验收材料应改用相对路径'
        }
    }
}

# ---------------------------------------------------------------------------
# 7. 检查六：防剧透档位的数据库默认值必须是 strict（48 §2.4）
# ---------------------------------------------------------------------------
$spoilerMigrations = @($textFiles | Where-Object { $_.Rel -match 'migrations/\d+_eligibility\.sql$' })
if ($spoilerMigrations.Count -eq 0) {
    Add-Finding -Level 'BLOCK' -Rule 'SPOILER_DEFAULT_MISSING' `
        -File 'infrastructure/database/migrations/0012_eligibility.sql' -Line 0 `
        -Detail '未找到防剧透档位的迁移文件'
} else {
    foreach ($f in $spoilerMigrations) {
        $text = [System.IO.File]::ReadAllText($f.Full, [System.Text.Encoding]::UTF8)
        if ($text -notmatch "spoiler_mode\s+text\s+NOT NULL\s+DEFAULT\s+'strict'") {
            Add-Finding -Level 'BLOCK' -Rule 'SPOILER_DEFAULT' -File $f.Rel -Line 0 `
                -Detail '防剧透档位必须以 strict 为默认值；放宽默认等于默认剧透'
        }
    }
}

# ---------------------------------------------------------------------------
# 8. 输出
# ---------------------------------------------------------------------------
$blocks = @($findings | Where-Object { $_.Level -eq 'BLOCK' })
$warns = @($findings | Where-Object { $_.Level -eq 'WARN' })

Write-Host ''
Write-Host 'S0 红线静态扫描' -ForegroundColor Cyan
Write-Host ('工作区: {0}' -f $repoRoot) -ForegroundColor DarkGray
Write-Host ('扫描文件: {0} 个（其中配置文件 {1} 个）' -f $textFiles.Count, $configFiles.Count) -ForegroundColor DarkGray
Write-Host ''

$checks = @(
    'FEATURE_* 默认关闭且十项齐全',
    '无真实密钥前缀',
    '无外部服务地址',
    '.env.local 未入库',
    '无个人绝对路径',
    '防剧透档位默认 strict'
)

if ($findings.Count -eq 0) {
    foreach ($c in $checks) {
        Write-Host ('[PASS] {0}' -f $c) -ForegroundColor Green
    }
} else {
    foreach ($f in $findings) {
        $color = 'Yellow'
        if ($f.Level -eq 'BLOCK') { $color = 'Red' }
        Write-Host ('[{0}] {1}:{2}  {3}  {4}' -f $f.Level, $f.File, $f.Line, $f.Rule, $f.Detail) -ForegroundColor $color
    }
}

Write-Host ''
Write-Host ('结果: 阻断 {0} / 警告 {1}' -f $blocks.Count, $warns.Count) -ForegroundColor Cyan

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $reportFull = $ReportPath
    if (-not [System.IO.Path]::IsPathRooted($reportFull)) {
        $reportFull = Join-Path $repoRoot $reportFull
    }
    $dir = Split-Path -Parent $reportFull
    if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# S0 红线静态扫描报告')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('- 生成时间：{0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    [void]$sb.AppendLine(('- 扫描文件：{0} 个' -f $textFiles.Count))
    [void]$sb.AppendLine(('- 结果：阻断 {0} / 警告 {1}' -f $blocks.Count, $warns.Count))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| 级别 | 规则 | 文件 | 行 | 说明 |')
    [void]$sb.AppendLine('| --- | --- | --- | --- | --- |')
    foreach ($f in $findings) {
        [void]$sb.AppendLine(('| {0} | {1} | {2} | {3} | {4} |' -f $f.Level, $f.Rule, $f.File, $f.Line, $f.Detail))
    }
    [System.IO.File]::WriteAllText($reportFull, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ('报告已写入: {0}' -f $reportFull) -ForegroundColor DarkGray
}

if ($blocks.Count -gt 0) { exit 1 }
exit 0
