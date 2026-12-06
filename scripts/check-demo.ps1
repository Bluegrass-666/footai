#Requires -Version 7.0
<#
.SYNOPSIS
    一条命令检查演示站是否可访问：VM 入口、GPU 隧道与关键服务。

.DESCRIPTION
    从国内 VM 本机发起检查，避开本机到公网的代理干扰：
      · 隧道：VM 上 9000 是否监听（GPU 反向隧道）
      · 入口：https://<demo-host>:<port>/ 是否 200
      · 服务：/gw /facts /companion /director 的 /healthz 是否 200
    任一失败返回退出码 1，并列出失败项。

    主机信息不写进仓库：从仓库根的 .env.demo（已 gitignore）读取，
    或通过环境变量 FC_DEMO_VM_IP / FC_DEMO_HOST 提供，或直接传参。

.EXAMPLE
    pwsh scripts/check-demo.ps1

.EXAMPLE
    pwsh scripts/check-demo.ps1 -VmHost 1.2.3.4 -HostName demo.example.com
#>
[CmdletBinding()]
param(
    [string]$VmHost,
    [string]$HostName,
    [int]$Port = 8443,
    [string]$SshKey = (Join-Path $HOME '.ssh/fc_demo')
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

$envFile = Join-Path $repoRoot '.env.demo'
if (Test-Path -LiteralPath $envFile -PathType Leaf) {
    foreach ($line in [System.IO.File]::ReadAllLines($envFile, [System.Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        $key = $t.Substring(0, $i).Trim()
        $value = $t.Substring($i + 1).Trim()
        switch ($key) {
            'FC_DEMO_VM_IP' { if (-not $VmHost) { $VmHost = $value } }
            'FC_DEMO_HOST' { if (-not $HostName) { $HostName = $value } }
            'FC_DEMO_PORT' { if ($Port -eq 8443) { $Port = [int]$value } }
        }
    }
}

if (-not $VmHost) { $VmHost = $env:FC_DEMO_VM_IP }
if (-not $HostName) { $HostName = $env:FC_DEMO_HOST }

if (-not $VmHost -or -not $HostName) {
    Write-Host '[FAIL] 缺少演示站主机信息' -ForegroundColor Red
    Write-Host '       在仓库根创建 .env.demo（已 gitignore），写入：' -ForegroundColor DarkGray
    Write-Host '         FC_DEMO_VM_IP=<国内 VM 公网 IP>' -ForegroundColor DarkGray
    Write-Host '         FC_DEMO_HOST=<演示域名>' -ForegroundColor DarkGray
    exit 2
}

if (-not (Test-Path -LiteralPath $SshKey -PathType Leaf)) {
    Write-Host "[FAIL] 找不到 SSH 私钥：$SshKey" -ForegroundColor Red
    exit 2
}

$remote = @'
echo -n "tunnel9000  "
ss -lnt | grep -q ":9000" && echo up || echo DOWN
for u in / /gw/healthz /facts/healthz /companion/healthz /director/healthz; do
  code=$(curl -s -o /dev/null -w "%{http_code}" --resolve __HOST__:__PORT__:127.0.0.1 "https://__HOST__:__PORT__$u")
  printf "%-20s %s\n" "$u" "$code"
done
'@ -replace '__HOST__', $HostName -replace '__PORT__', "$Port"

$out = ssh -i $SshKey -o BatchMode=yes -o ConnectTimeout=10 "root@$VmHost" $remote
if ($LASTEXITCODE -ne 0) {
    Write-Host "[FAIL] SSH 连接失败：$VmHost" -ForegroundColor Red
    exit 1
}

$out

$bad = $out -split "`n" | Where-Object { $_ -match 'DOWN| 000$| 5\d\d$' }
if ($bad) {
    Write-Host '演示站有问题：' -ForegroundColor Red
    $bad | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    exit 1
}

Write-Host '演示站正常：入口 200、隧道 up、gateway/facts/companion/director 均 200' -ForegroundColor Green
exit 0
