#Requires -Version 7.0
<#
.SYNOPSIS
    W5 日志字段检查：键白名单 + 值禁区。

.DESCRIPTION
    扫描 services/ 与 packages/ 下的 .go 源码，检查所有 logger.* / slog.* 调用：
      · 键必须是双引号字面量，且在下方白名单内；
      · 值参数不得出现会话 ID、正文、转写、音频、令牌等标识符。

    只读源码：不启动服务、不联网、不读 .env.local。

.PARAMETER Path
    可选。要扫描的目录；默认仓库的 services 与 packages。

.NOTES
    退出码：0 = 合规；1 = 存在违规；2 = 路径不存在。
#>
[CmdletBinding()]
param(
    [string]$Path
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

# 白名单：新增键必须在同一提交里登记在这里。
$AllowedKeys = @(
    'actions', 'addr', 'base', 'duration_ms', 'err', 'event', 'fails', 'hint',
    'kind', 'method', 'mode', 'operators', 'path', 'request_id', 'route',
    'scope', 'segments', 'signal', 'state', 'status', 'turns', 'url'
)

# 值禁区：命中即失败。
$ForbiddenValue = '(?:\bsessionID\b|\bsessionId\b|\bsession_id\b|\bbody\b|\bcontent\b|\btranscript\b|\baudio\b|\btoken\b|\bauthorization\b|\bcookie\b|\bcode\b|\bpayload\b|X-Watch-Session|Authorization)'

$roots = @()
if (-not [string]::IsNullOrWhiteSpace($Path)) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        Write-Host ('[FAIL] 路径不存在：{0}' -f $Path) -ForegroundColor Red
        exit 2
    }
    $roots = @((Resolve-Path -LiteralPath $Path).Path)
} else {
    foreach ($r in @('services', 'packages')) {
        $p = Join-Path $repoRoot $r
        if (Test-Path -LiteralPath $p -PathType Container) { $roots += $p }
    }
}

$files = @()
foreach ($root in $roots) {
    $files += Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.go' |
        Where-Object { $_.Name -notlike '*_test.go' }
}

$failures = New-Object System.Collections.ArrayList
$callPattern = [regex]'(?:logger|slog)\.(?:Debug|Info|Warn|Error)\s*\('

function Get-CallBody {
    param([string]$Text, [int]$Start)
    $depth = 1
    $i = $Start
    $quote = [char]0
    $escaped = $false
    while ($i -lt $Text.Length -and $depth -gt 0) {
        $c = $Text[$i]
        if ($quote -ne [char]0) {
            if ($quote -eq [char]'`') {
                if ($c -eq [char]'`') { $quote = [char]0 }
            } else {
                if ($escaped) { $escaped = $false }
                elseif ($c -eq [char]'\') { $escaped = $true }
                elseif ($c -eq $quote) { $quote = [char]0 }
            }
        } else {
            if ($c -eq [char]'"' -or $c -eq [char]"'" -or $c -eq [char]'`') { $quote = $c }
            elseif ($c -eq [char]'(') { $depth++ }
            elseif ($c -eq [char]')') { $depth-- }
        }
        $i++
    }
    if ($depth -ne 0) { return $null }
    return $Text.Substring($Start, $i - $Start - 1)
}

function Split-TopLevelArgs {
    param([string]$Body)
    $args = New-Object System.Collections.ArrayList
    $cur = New-Object System.Text.StringBuilder
    $depth = 0
    $quote = [char]0
    $escaped = $false
    foreach ($c in $Body.ToCharArray()) {
        if ($quote -ne [char]0) {
            [void]$cur.Append($c)
            if ($quote -eq [char]'`') {
                if ($c -eq [char]'`') { $quote = [char]0 }
            } else {
                if ($escaped) { $escaped = $false }
                elseif ($c -eq [char]'\') { $escaped = $true }
                elseif ($c -eq $quote) { $quote = [char]0 }
            }
        } else {
            if ($c -eq [char]'"' -or $c -eq [char]"'" -or $c -eq [char]'`') { $quote = $c; [void]$cur.Append($c) }
            elseif ($c -eq [char]'(' -or $c -eq [char]'[' -or $c -eq [char]'{') { $depth++; [void]$cur.Append($c) }
            elseif ($c -eq [char]')' -or $c -eq [char]']' -or $c -eq [char]'}') { $depth--; [void]$cur.Append($c) }
            elseif ($c -eq [char]',' -and $depth -eq 0) { [void]$args.Add($cur.ToString().Trim()); [void]$cur.Clear() }
            else { [void]$cur.Append($c) }
        }
    }
    if ($cur.Length -gt 0) { [void]$args.Add($cur.ToString().Trim()) }
    return ,$args
}

foreach ($file in $files) {
    $text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    foreach ($m in $callPattern.Matches($text)) {
        $body = Get-CallBody -Text $text -Start ($m.Index + $m.Length)
        if ($null -eq $body) { continue }
        $line = ($text.Substring(0, $m.Index) -split "`n").Count
        $args = Split-TopLevelArgs -Body $body
        if ($args.Count -lt 3) { continue }
        for ($i = 1; $i + 1 -lt $args.Count; $i += 2) {
            $keyArg = $args[$i].Trim()
            $valueArg = $args[$i + 1]
            if ($keyArg -notmatch '^"([^"]*)"$') {
                [void]$failures.Add(('{0}:{1} 键不是双引号字面量：{2}' -f $file.FullName, $line, $keyArg))
                continue
            }
            $key = $Matches[1]
            if ($AllowedKeys -notcontains $key) {
                [void]$failures.Add(('{0}:{1} 未登记的日志键：{2}' -f $file.FullName, $line, $key))
            }
            if ($valueArg -match $ForbiddenValue) {
                [void]$failures.Add(('{0}:{1} 值可能包含用户内容或凭据（键 {2}）：{3}' -f $file.FullName, $line, $key, $valueArg.Trim()))
            }
        }
    }
}

if ($failures.Count -gt 0) {
    foreach ($f in $failures) { Write-Host ('[FAIL] {0}' -f $f) -ForegroundColor Red }
    Write-Host ('结果：{0} 项违规' -f $failures.Count) -ForegroundColor Red
    exit 1
}
Write-Host ('[PASS] 日志字段检查通过（{0} 个文件）' -f $files.Count) -ForegroundColor Green
exit 0
