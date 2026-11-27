#Requires -Version 5.1
<#
.SYNOPSIS
    启动本地识别引擎。

.DESCRIPTION
    引擎是常驻进程：模型在启动时加载并预热，之后识别请求不再触发加载。
    音频只在进程内存里，不落盘、不出网。

    - Python 解释器默认用 D:\workspace\asr-venv；也可用 -Python 指定
    - 模型缓存默认 D:\modelscope-cache（不占系统盘）
    - 端口默认 8090，可用 -Port 或 ASR_ENGINE_PORT 覆盖

.PARAMETER Python
    venv 里的 python.exe 路径。

.PARAMETER Port
    监听端口，默认 8090。

.PARAMETER ModelCache
    模型缓存目录，默认 D:\modelscope-cache。

.NOTES
    退出码：0 = 正常退出；1 = 前置条件不满足。
#>
[CmdletBinding()]
param(
    [string]$Python = 'D:\workspace\asr-venv\Scripts\python.exe',
    [int]$Port = 8090,
    [string]$ModelCache = 'D:\modelscope-cache',
    [double]$MinFreeGb = 4
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not (Test-Path -LiteralPath $Python -PathType Leaf)) {
    Write-Host "[FAIL] 找不到 Python：$Python" -ForegroundColor Red
    Write-Host '       先按 asr/requirements.txt 里的两行建环境。' -ForegroundColor DarkGray
    exit 1
}
if (-not (Test-Path -LiteralPath $ModelCache -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $ModelCache | Out-Null
}

# 模型约 2.7G；空间不足时提前报错，避免下到一半失败
$drive = (Get-Item -LiteralPath $ModelCache).PSDrive.Name
$freeGb = [math]::Round((Get-PSDrive -Name $drive).Free / 1GB, 1)
if ($freeGb -lt $MinFreeGb) {
    Write-Host "[FAIL] $($drive): 只剩 $freeGb GB，模型需要约 2.7 GB，请至少留 $MinFreeGb GB" -ForegroundColor Red
    exit 1
}

$env:MODELSCOPE_CACHE = $ModelCache
$env:ASR_ENGINE_PORT = "$Port"
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'

Write-Host "引擎启动中（首次会下载模型，约 2.7 GB）…" -ForegroundColor Cyan
Write-Host "  解释器：$Python" -ForegroundColor DarkGray
Write-Host "  缓存：  $ModelCache（剩余 $freeGb GB）" -ForegroundColor DarkGray
Write-Host "  端口：  http://127.0.0.1:$Port" -ForegroundColor DarkGray

& $Python (Join-Path $here 'engine.py')
