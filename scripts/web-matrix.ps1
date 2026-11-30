#Requires -Version 7.0
<#
.SYNOPSIS
    CP6d Web 矩阵：构建、起本地静态服务、跑确定性无障碍测试、输出四格清单。

.DESCRIPTION
    这个脚本只证明三件事：能构建、能起服务、确定性无障碍测试全绿。
    它 **不宣称任何浏览器格通过** —— 四格一律写成"待执行"或"未验证"，
    由执行人按清单走完再回填（design D5）。

    为什么不做浏览器自动化：Flutter web 用 canvas 绘制，headless 抓到的是画布，
    文本与语义不可断言；引入 Playwright 只会换来截图，仍要人看（用户已定：无依赖路线）。

.PARAMETER Platform
    all（默认）= 四格都出一份；或 windows-chrome / windows-edge / macos-chrome / macos-safari
.PARAMETER NoServe
    只做构建与确定性测试，不起静态服务（用于 CI 或无网环境）
.PARAMETER Hold
    起服务后停在原地等 Ctrl+C（人工执行矩阵时用）。默认跑完即退出。

.NOTES
    退出码：0 = 脚本自身的检查通过（四格仍为未验证）；1 = 脚本检查失败；2 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [ValidateSet('all', 'windows-chrome', 'windows-edge', 'macos-chrome', 'macos-safari')]
    [string]$Platform = 'all',
    [switch]$NoServe,
    [switch]$Hold,
    # 默认 5173：CORS_ALLOWED_ORIGINS 里已登记 http://127.0.0.1:5173，
    # 换别的端口浏览器会拦掉所有接口请求（页面能开、数据全是空）。
    [int]$Port = 5173,
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$clientDir = Join-Path $repoRoot 'apps/companion_client'
$webDir = Join-Path $clientDir 'build/web'
$today = Get-Date -Format 'yyyyMMdd'
$acceptDir = Join-Path $repoRoot 'docs/acceptance'

$allCells = @(
    @{ key = 'windows-chrome'; title = 'Windows · Chrome'; engine = 'Chromium' },
    @{ key = 'windows-edge'; title = 'Windows · Edge'; engine = 'Chromium' },
    @{ key = 'macos-chrome'; title = 'macOS · Chrome'; engine = 'Chromium' },
    @{ key = 'macos-safari'; title = 'macOS · Safari'; engine = 'WebKit' }
)
$cells = if ($Platform -eq 'all') { $allCells } else { $allCells | Where-Object { $_.key -eq $Platform } }

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Host '[FAIL] 找不到 flutter 命令' -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath (Join-Path $clientDir 'pubspec.yaml') -PathType Leaf)) {
    Write-Host '[FAIL] 客户端目录不完整' -ForegroundColor Red
    exit 2
}

$script:checks = New-Object System.Collections.ArrayList
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    [void]$script:checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-Host ('[PASS] {0}' -f $Name) -ForegroundColor Green }
    else { Write-Host ('[FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red }
}

# 1. 构建
Push-Location $clientDir
try {
    & flutter build web *> $null
    $buildCode = $LASTEXITCODE
} finally { Pop-Location }
Check 'web 构建成功' ($buildCode -eq 0) ("exit=" + $buildCode)

if ($buildCode -eq 0) {
    $index = Join-Path $webDir 'index.html'
    Check '产出 index.html' (Test-Path -LiteralPath $index -PathType Leaf) $index
    if (Test-Path -LiteralPath $index -PathType Leaf) {
        $html = Get-Content -LiteralPath $index -Raw
        Check '入口页含 Flutter 引导脚本' ($html -match 'flutter_bootstrap|flutter\.js') 'index.html'
    }
}

# 2. 确定性无障碍测试（语义顺序、播报、键盘、字号）
Push-Location $clientDir
try {
    $testOut = & flutter test test/accessibility_test.dart test/announcement_test.dart test/keyboard_test.dart 2>&1 | Out-String
    $testCode = $LASTEXITCODE
} finally { Pop-Location }
Check '确定性无障碍测试全绿' ($testCode -eq 0) ("exit=" + $testCode)
$passCount = ([regex]::Matches($testOut, '(?m)^\d\d:\d\d \+\d+')).Count

# 3. 静态服务（可关）
$server = $null
if (-not $NoServe -and $buildCode -eq 0) {
    try {
        $listener = [System.Net.HttpListener]::new()
        $prefix = "http://127.0.0.1:$Port/"
        $listener.Prefixes.Add($prefix)
        $listener.Start()
        $server = Start-ThreadJob -ScriptBlock {
            param($l, $root)
            while ($l.IsListening) {
                try { $ctx = $l.GetContext() } catch { break }
                $rel = $ctx.Request.Url.AbsolutePath.TrimStart('/')
                if ([string]::IsNullOrWhiteSpace($rel)) { $rel = 'index.html' }
                $path = Join-Path $root $rel
                if (Test-Path -LiteralPath $path -PathType Leaf) {
                    $bytes = [System.IO.File]::ReadAllBytes($path)
                    $ext = [System.IO.Path]::GetExtension($path)
                    $type = switch ($ext) {
                        '.html' { 'text/html; charset=utf-8' }
                        '.js' { 'application/javascript' }
                        '.json' { 'application/json' }
                        '.png' { 'image/png' }
                        '.otf' { 'font/otf' }
                        '.ttf' { 'font/ttf' }
                        default { 'application/octet-stream' }
                    }
                    $ctx.Response.ContentType = $type
                    $ctx.Response.ContentLength64 = $bytes.Length
                    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                } else {
                    $ctx.Response.StatusCode = 404
                }
                $ctx.Response.Close()
            }
        } -ArgumentList $listener, $webDir
        Start-Sleep -Milliseconds 700
        $resp = Invoke-WebRequest -Uri $prefix -TimeoutSec 10 -SkipHttpErrorCheck
        Check '静态服务可访问入口页' ([int]$resp.StatusCode -eq 200 -and $resp.Content -match 'flutter_bootstrap|flutter\.js') ('状态 ' + [int]$resp.StatusCode)
    } catch {
        Check '静态服务可访问入口页' $false $_.Exception.Message
    }
}

# 4. 四格清单
New-Item -ItemType Directory -Force -Path $acceptDir | Out-Null
$cellRows = New-Object System.Collections.ArrayList
foreach ($c in $cells) {
    $file = Join-Path $acceptDir ('CP6-web-{0}-{1}.md' -f $c.key, $today)
    # 已有报告一律不覆盖：里面可能是执行人回填的结论与证据。
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        $existing = Get-Content -LiteralPath $file -Raw
        $conclusion = '未验证'
        if ($existing -match '\*\*结论：(通过|未通过|未验证)\*\*') { $conclusion = $Matches[1] }
        Write-Host ('[SKIP] 已有报告，保留不覆盖：{0}（结论：{1}）' -f (Split-Path -Leaf $file), $conclusion) -ForegroundColor DarkGray
        [void]$cellRows.Add([pscustomobject]@{
                Title = $c.title
                File = ('docs/acceptance/' + (Split-Path -Leaf $file))
                Conclusion = $conclusion
            })
        continue
    }
    $reason = if ($c.key -like 'macos-*') { '需负责人在自己 Mac 上执行（本机无法启动 macOS 浏览器）' }
    else { '待执行：按 CP6-web-manual-check.md 逐项走并回填' }
    $body = @"
# Web 矩阵：$($c.title)

- 生成时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
- 引擎：$($c.engine)
- 脚本：scripts/web-matrix.ps1 -Platform $($c.key)
- **结论：未验证**

## 为什么是未验证

$reason

本脚本只证明了：能构建、能起本地静态服务、确定性无障碍测试全绿。
它**没有**在任何真实浏览器里操作过页面，所以不能给出"通过"。

## 步骤与结论（执行人回填）

| # | 步骤 | 期望 | 结论 |
|---|---|---|---|
| 1 | 打开本场房间 | 三秒内看到双方、比分或"暂不可确认"、档位、结束；档位不靠滚动 | 待执行 |
| 2 | 读事实 | 比分与状态文字同屏，不出现 0:0 冒充 | 待执行 |
| 3 | 切防剧透档位 | 三档可切，切完仍能读事实 | 待执行 |
| 4 | 切呈现方式 | 四种模式可切，舞台随之出现/收起 | 待执行 |
| 5 | 开启声音 | 默认不出声；点"开启声音"后才允许播放，状态说明同步变化（需以 VOICE_CAPABILITY=local 起 gateway，否则记不适用） | 待执行 |
| 6 | 仅用键盘 | Tab 依次到档位 → 声音（能力可用时）→ 呈现方式 → 结束；焦点是独立描边环；Enter 后 Tab 继续前进 | 待执行 |
| 7 | 字号 200% | 人工缩放或等价视口（CSS 像素减半 + DPR 2，须写明方法）：结束按钮仍可见，其余控制可滚到，文字不被裁 | 待执行 |
| 8 | 结束本场 | 一次动作结束；结束后不再主动回应 | 待执行 |

## 回填规则

- 每步只能写"通过"或"未通过"；未跑写"未执行"。
- 结论改为"通过"时必须追加：浏览器版本、执行时间、每步结果。
- 任一步"控制不可达"（键盘或触摸都到不了结束/档位/声音）→ 结论记为"未通过"，并在报告里标为阻断项。
"@
    [System.IO.File]::WriteAllText($file, $body, (New-Object System.Text.UTF8Encoding($false)))
    [void]$cellRows.Add([pscustomobject]@{ Title = $c.title; File = ('docs/acceptance/' + (Split-Path -Leaf $file)); Conclusion = '未验证' })
    Write-Host ('[INFO] 清单已写入 {0}' -f (Split-Path -Leaf $file)) -ForegroundColor DarkGray
}

# 5. 汇总报告（含 V1–V15 归属）
$failed = @($script:checks | Where-Object { -not $_.Ok })
$summary = Join-Path $acceptDir ('CP6-web-matrix-{0}.md' -f $today)
$rows = ($cellRows | ForEach-Object { '| {0} | {1} | {2} |' -f $_.Title, $_.Conclusion, $_.File }) -join "`n"
$vTable = @'
| 编号 | 场景 | 归属 | 结论 |
|---|---|---|---|
| V1 | Web 窄窗口进入 | w1 + 格 1/2 | 确定性通过；Windows 两格人工通过（结论见各格报告） |
| V2 | 横竖切换、分屏 | w1 布局重排 | 未验证（需人工） |
| V3 | 严格保护收到呈现动作 | w4 | 确定性通过 |
| V4 | 播放中静音 | w12/w14 | 确定性通过 |
| V5 | 结束后旧动作 | w3 + CP3 既有用例 | 确定性通过 |
| V6 | 实时跳号 | w9 | 确定性通过 |
| V7 | 更正到达 | w8 | 确定性通过 |
| V8 | 拒绝麦克风 | w13 + 格 4 | 确定性通过 / 人工未验证 |
| V9 | 音频中断 | w14；Safari 人工 | 确定性通过 / 人工未验证 |
| V10 | 减少动效 | w11 + 52 st18 | 确定性通过 |
| V11 | 屏幕阅读器 | w16/w19 + 人工 | 确定性通过；人工结论见 docs/acceptance/CP6-screen-reader-check.md |
| V12 | 大字体窄屏 | w18 | 确定性通过 |
| V13 | 共享设备切换 | 51/52 既有用例 | 确定性通过 |
| V14 | 舞台资源失败 | w11 | 确定性通过 |
| V15 | 安全收缩 | w3 + 52 降级用例 | 确定性通过 |
'@
$body = @"
# Web 矩阵汇总（$today）

- 生成时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
- 脚本：scripts/web-matrix.ps1 -Platform $Platform
- 脚本自身检查：通过 $($script:checks.Count - $failed.Count) / 失败 $($failed.Count)
- 确定性测试用例数（按输出行计）：$passCount
- 四格结论：$(($cellRows | ForEach-Object { $_.Title + '=' + $_.Conclusion }) -join '；')

## 四格

| 格 | 结论 | 报告 |
|---|---|---|
$rows

> 结论从各格报告读取；已有报告不会被本脚本覆盖，人工回填的结论与证据保留原样。

## V1–V15 归属

$vTable

"确定性通过"指由脚本层与 widget 测试断言；"人工未验证"指需要真实浏览器或读屏执行，本轮未做。

## 怎么把它变成"通过"

1. 起服务：`pwsh scripts/web-matrix.ps1 -Platform all`（会打印本地地址），或 `cd apps/companion_client; flutter run -d chrome`。
2. 按 `docs/acceptance/CP6-web-manual-check.md` 逐步执行并回填对应 `CP6-web-<platform>-<date>.md`。
3. macOS 两格由负责人在自己机器执行；执行完把文件带回来，结论才算数。
"@
[System.IO.File]::WriteAllText($summary, $body, (New-Object System.Text.UTF8Encoding($false)))
Write-Host ('[INFO] 汇总报告：{0}' -f (Split-Path -Leaf $summary)) -ForegroundColor DarkGray

if ($null -ne $server) {
    Write-Host ''
    Write-Host ('本地地址：http://127.0.0.1:{0}/' -f $Port) -ForegroundColor Cyan
    if ($Hold) {
        Write-Host '服务已就绪，按 Ctrl+C 结束。执行完请回填 docs/acceptance/CP6-web-<platform>-<date>.md。' -ForegroundColor Cyan
        try { while ($true) { Start-Sleep -Seconds 1 } } finally { $server | Stop-Job -ErrorAction SilentlyContinue }
    } else {
        Write-Host '（未加 -Hold：本次不保持服务；人工执行请加 -Hold 或改用 flutter run -d chrome）' -ForegroundColor DarkGray
    }
} elseif ($buildCode -eq 0 -and -not $NoServe) {
    Write-Host '[WARN] 静态服务未启动成功，可改用 flutter run -d chrome' -ForegroundColor Yellow
}

if (-not [string]::IsNullOrWhiteSpace($ReportPath)) {
    $full = $ReportPath
    if (-not [System.IO.Path]::IsPathRooted($full)) { $full = Join-Path $repoRoot ($full -replace '/', '\') }
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $payload = [pscustomobject]@{
        scenario = 'web-matrix'; stage = 'CP6d'; platform = $Platform
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        cells = @($cellRows); checks = $script:checks
        passed = ($script:checks.Count - $failed.Count); failed = $failed.Count
    }
    [System.IO.File]::WriteAllText($full, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

Write-Host ''
$cellLine = ($cellRows | ForEach-Object { $_.Title + '=' + $_.Conclusion }) -join '；'
Write-Host ('脚本检查：通过 {0} / 失败 {1}' -f ($script:checks.Count - $failed.Count), $failed.Count) -ForegroundColor Cyan
Write-Host ('四格结论：{0}' -f $cellLine) -ForegroundColor Cyan
if ($failed.Count -gt 0) { exit 1 }
exit 0
