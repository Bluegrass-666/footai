#Requires -Version 7.0
<#
.SYNOPSIS
    启动本地合成引擎。

.DESCRIPTION
    使用 CosyVoice 仓库自己的虚拟环境（其中已装 torch cu128 与仓库依赖），
    不在这里安装任何东西。缺环境变量时直接失败，不静默降级。

.PARAMETER Venv
    CosyVoice 虚拟环境目录（含 Scripts/python.exe）。

.PARAMETER Repo
    CosyVoice 仓库根目录。

.PARAMETER ModelDir
    模型目录（含 cosyvoice3.yaml）。

.PARAMETER PromptWav
    参考音 wav。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Venv,
    [Parameter(Mandatory)][string]$Repo,
    [Parameter(Mandatory)][string]$ModelDir,
    [Parameter(Mandatory)][string]$PromptWav,
    [string]$PromptText = 'You are a helpful assistant.<|endofprompt|>希望你以后能够做的比我还好呦。',
    [int]$Port = 8088
)

$ErrorActionPreference = 'Stop'
$python = Join-Path $Venv 'Scripts/python.exe'
if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
    Write-Host "[FAIL] 找不到 $python" -ForegroundColor Red
    exit 2
}

$env:TTS_COSYVOICE_REPO = $Repo
$env:TTS_ENGINE_MODEL_DIR = $ModelDir
$env:TTS_ENGINE_PROMPT_WAV = $PromptWav
$env:TTS_ENGINE_PROMPT_TEXT = $PromptText

& $python -m uvicorn app:app --host 127.0.0.1 --port $Port
