# staging 演示部署运行手册（香港 VM 入口 + GPU 算力）

> 适用：知乎黑客松 S3 提交窗口（2026-12-05 10:00 – 12-07 10:00）的公网 Demo。
> 依据：`60-灰度发布、回滚与生产运行-施工设计.md` §4；`docs/release/2026.12.2`；`operations/runbooks/voice-demo.md`；`DEC-0013`。
> 状态：v0.1（2026-12-02）。带 `{{ }}` 的字段在采购完成后回填。

## 0. 边界与前提

- 公网入口只有香港 VM 的 Caddy；GPU 实例不开放任何公网端口。
- 口令只在 VM 的 Caddyfile；模型 key 只在 GPU 的 `.env.staging`。两者都不进 git、不进镜像、不进日志。
- 演示窗口结束：撤口令、停 GPU、断隧道。DNS 保留。

## 1. 采购清单

| 项 | 规格 | 备注 |
|---|---|---|
| 香港轻量 VM | 2 vCPU / 2G / 40G，Ubuntu 24.04 | 阿里云/腾讯云香港，支付宝；防火墙开 22/80/443 |
| GPU 实例 | RTX 3090 24G（恒源云），数据盘 ≥100G | 驱动 535 / CUDA 12.2；提交期间保持开机，不用竞价实例 |
| 域名 | `{{DOMAIN}}` | 已在 Porkbun 注册（2026-12-02）；DNS 在 Porkbun 管理 |
| SSH 钥匙 | `fc_demo` ed25519 | 一把钥匙同时加到 VM 与 GPU 实例 |

## 2. DNS（Porkbun）

在 Porkbun → DNS Records 添加：

| Type | Host | Answer | TTL |
|---|---|---|---|
| A | `demo` | `{{VM_IP}}` | 600 |

验证（公网 DNS，避开本机代理的 fake-ip）：

```powershell
Resolve-DnsName {{DEMO_HOST}} -Server 1.1.1.1
```

必须返回 `{{VM_IP}}` 后再启动 Caddy，否则 ACME 签发失败。

## 3. 香港 VM

```bash
# 以 root 执行
adduser --disabled-password --gecos "" fc
usermod -aG sudo fc
install -d -m 700 -o fc -g fc /home/fc/.ssh
echo '{{FC_PUBKEY}}' >> /home/fc/.ssh/authorized_keys
chown fc:fc /home/fc/.ssh/authorized_keys
chmod 600 /home/fc/.ssh/authorized_keys

# Caddy（官方 apt 源）
apt-get update && apt-get install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
apt-get update && apt-get install -y caddy

# 防火墙
ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw --force enable
```

### 3.1 隧道用户（只允许反向监听 9000）

```bash
adduser --disabled-password --gecos "" tunnel
install -d -m 700 -o tunnel -g tunnel /home/tunnel/.ssh
cat > /home/tunnel/.ssh/authorized_keys <<'EOF'
command="/bin/false",no-pty,no-agent-forwarding,no-X11-forwarding,permitlisten="9000" {{FC_PUBKEY}}
EOF
chown -R tunnel:tunnel /home/tunnel/.ssh
chmod 600 /home/tunnel/.ssh/authorized_keys
```

`/etc/ssh/sshd_config` 保持 `GatewayPorts no`（默认），确认 `AllowTcpForwarding yes`，然后 `systemctl restart ssh`。

### 3.2 Caddyfile

```caddyfile
{{DEMO_HOST}} {
	basic_auth {
		demo {{BCRYPT_HASH}}
	}
	reverse_proxy 127.0.0.1:9000
}
```

生成口令哈希：

```bash
caddy hash-password --plaintext '{{DEMO_PASS}}'
```

写入 `/etc/caddy/Caddyfile` 后 `systemctl reload caddy`，再 `curl -I https://{{DEMO_HOST}}` 确认证书签发。

## 4. GPU 实例（恒源云）

### 4.1 环境探查（先做，决定后续路径）

```bash
nvidia-smi
df -h
which docker && docker info >/dev/null 2>&1 && echo docker-ok || echo no-docker
```

- `docker-ok`：PG/Redis 用仓库 `infrastructure/compose/compose.yaml`。
- `no-docker`：用 apt 安装 `postgresql-16 redis-server`，把 Redis 版本写进部署记录的"未验证项"（基线 7.4，apt 可能是 7.0/7.2）。
- 数据盘挂载点以 `df -h` 为准（恒源云通常是 `/root/data`；AutoDL 是 `/root/autodl-tmp`）。模型、venv、PostgreSQL 数据目录都放数据盘。
- **系统盘只有 20G**：apt 包与代码放系统盘，别把 PG 数据或模型放进去。数据盘建议从 50G 扩到 100G。

### 4.2 依赖与迁移

```bash
# Docker 路线
docker compose --env-file /opt/fc/.env.staging \
  -f infrastructure/compose/compose.yaml up -d postgres redis
docker compose --env-file /opt/fc/.env.staging \
  -f infrastructure/compose/compose.yaml --profile migrate run --rm migrate

# 无 Docker 路线（数据目录放数据盘，系统盘只有 20G）
# DATA 以 `df -h` 为准，恒源云常见 /root/data
DATA=/root/data
apt-get update && apt-get install -y postgresql-16 postgresql-client-16 redis-server
pg_dropcluster 16 main --stop 2>/dev/null || true
install -d -o postgres -g postgres -m 700 "$DATA/pgdata"
chmod 711 /root          # 关键：postgres 用户要能穿过 /root
pg_createcluster 16 fc --datadir="$DATA/pgdata" --start
pg_lsclusters            # 期望：16 fc 5432 online
redis-server --daemonize yes
su postgres -c "psql -c \"CREATE USER app WITH PASSWORD '{{DB_PASS}}';\""
su postgres -c "psql -c 'CREATE DATABASE football_companion OWNER app;'"
POSTGRES_USER=app POSTGRES_PASSWORD='{{DB_PASS}}' POSTGRES_DB=football_companion \
  sh infrastructure/database/run-migrations.sh
```

### 4.3 Python 引擎

```bash
python3 -m venv /opt/fc/venv
/opt/fc/venv/bin/pip install -r asr/requirements.txt
/opt/fc/venv/bin/pip install -r services/tts/engine/requirements.txt

# TTS：CosyVoice 仓库 + 模型（约 9G，放数据盘）
git clone https://github.com/FunAudioLLM/CosyVoice.git /opt/fc/CosyVoice
/opt/fc/venv/bin/pip install -r /opt/fc/CosyVoice/requirements.txt
# 恒源云 3090/A6000：驱动 535 / CUDA 12.2，必须用 cu121；cu128 需要更新的驱动，装上也跑不起来
/opt/fc/venv/bin/pip install torch --index-url https://download.pytorch.org/whl/cu121

# ASR：首次启动自动下载约 2.7G
MODELSCOPE_CACHE={{DATA_DIR}}/modelscope ASR_ENGINE_PORT=8090 \
  nohup /opt/fc/venv/bin/python asr/engine.py > /var/log/fc-asr.log 2>&1 &

cd services/tts/engine && \
TTS_COSYVOICE_REPO=/opt/fc/CosyVoice \
TTS_ENGINE_MODEL_DIR={{DATA_DIR}}/cosyvoice-model \
TTS_ENGINE_PROMPT_WAV={{DATA_DIR}}/prompt.wav \
TTS_ENGINE_PROMPT_TEXT='{{PROMPT_TEXT}}' \
nohup /opt/fc/venv/bin/python -m uvicorn app:app --host 127.0.0.1 --port 8088 \
  > /var/log/fc-tts-engine.log 2>&1 &
```

模型与参考音的来源、许可状态写进 `docs/handover/staging-deploy-20261202.md`。参考音按 `operations/content-governance/voice-authorization-20261130.md`：仅内部演示，未获第三方书面授权。

## 5. SSH 反向隧道（GPU → VM）

在 GPU 上生成/放置 `fc_demo` 私钥，`ssh-keyscan` 写入 known_hosts 后：

```bash
cat > /opt/fc/tunnel.sh <<'EOF'
#!/usr/bin/env bash
while true; do
  ssh -N -R 9000:127.0.0.1:9000 \
    -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
    -i /opt/fc/.ssh/fc_demo tunnel@{{VM_IP}}
  sleep 5
done
EOF
chmod +x /opt/fc/tunnel.sh
nohup /opt/fc/tunnel.sh > /var/log/fc-tunnel.log 2>&1 &
```

VM 上确认：`ss -lntp | grep 9000`。

## 6. 构建与上传（Windows）

```powershell
# Go：八个服务，Linux amd64
$env:GOOS='linux'; $env:GOARCH='amd64'
$svcs = 'gateway','facts','companion','realtime','privacy','director','voice','tts'
foreach ($s in $svcs) {
  go build -trimpath -o "deploy/bin/$s" "./services/$s/cmd/$s"
}

# Flutter Web：必须是绝对 URL，不能只写 /gw
cd apps/companion_client
flutter build web --release `
  --dart-define=GATEWAY_BASE_URL=https://{{DEMO_HOST}}/gw `
  --dart-define=FACTS_BASE_URL=https://{{DEMO_HOST}}/facts `
  --dart-define=PRIVACY_BASE_URL=https://{{DEMO_HOST}}/privacy `
  --dart-define=VOICE_BASE_URL=https://{{DEMO_HOST}}/voice `
  --dart-define=COMPANION_BASE_URL=https://{{DEMO_HOST}}/companion `
  --dart-define=DIRECTOR_BASE_URL=https://{{DEMO_HOST}}/director `
  --dart-define=TTS_BASE_URL=https://{{DEMO_HOST}}/tts
```

上传 `deploy/bin`、`apps/companion_client/build/web`、`infrastructure/database`、`services/tts/engine`、`asr` 到 GPU 的 `/opt/fc/`。

## 7. GPU 内层 Caddy（127.0.0.1:9000）

```caddyfile
127.0.0.1:9000 {
	handle_path /gw/*        { reverse_proxy 127.0.0.1:8080 }
	handle_path /facts/*     { reverse_proxy 127.0.0.1:8081 }
	handle_path /companion/* { reverse_proxy 127.0.0.1:8082 }
	handle_path /realtime/*  { reverse_proxy 127.0.0.1:8083 }
	handle_path /privacy/*   { reverse_proxy 127.0.0.1:8084 }
	handle_path /director/*  { reverse_proxy 127.0.0.1:8085 }
	handle_path /voice/*     { reverse_proxy 127.0.0.1:8086 }
	handle_path /tts/*       { reverse_proxy 127.0.0.1:8087 }
	handle {
		root * /opt/fc/web
		try_files {path} /index.html
		file_server
	}
}
```

## 8. `.env.staging`（GPU 本地，600）

```dotenv
APP_ENV=staging
POSTGRES_DSN=postgres://app:{{DB_PASS}}@127.0.0.1:5432/football_companion
REDIS_URL=redis://127.0.0.1:6379/0
CORS_ALLOWED_ORIGINS=https://{{DEMO_HOST}}
REALTIME_BASE_URL=wss://{{DEMO_HOST}}/realtime

# 产品已放行；仓库默认仍为 false
FEATURE_REALTIME=true

# 真模型（非 local 环境不接受占位地址）
COMPANION_LLM_MODE=live
MODEL_PROVIDER_BASE_URL={{MODEL_BASE_URL}}
MODEL_PROVIDER_KEY={{MODEL_KEY}}
COMPANION_MODEL={{MODEL_NAME}}

# 语音
VOICE_CAPABILITY=local
VOICE_ASR_MODE=engine
ASR_ENGINE_URL=http://127.0.0.1:8090
TTS_MODE=local
TTS_ENGINE_URL=http://127.0.0.1:8088

# 其余 FEATURE_* 不设置（等于 false）
# DATA_RETENTION_PROFILE / DELETE_REQUEST_MODE 沿用仓库现状，不在此处临时改
```

## 9. 启动顺序与冒烟

顺序：PG → Redis → 迁移 → 八服务 → TTS/ASR 引擎 → 内层 Caddy → 隧道 → VM Caddy。

```bash
set -a; . /opt/fc/.env.staging; set +a
for s in gateway facts companion realtime privacy director voice tts; do
  nohup /opt/fc/bin/$s > /var/log/fc-$s.log 2>&1 &
done
```

冒烟（在任意能访问公网的机器）：

```bash
curl -fsS -u demo:{{DEMO_PASS}} https://{{DEMO_HOST}}/gw/healthz
curl -fsS -u demo:{{DEMO_PASS}} https://{{DEMO_HOST}}/gw/readyz
curl -fsS -u demo:{{DEMO_PASS}} https://{{DEMO_HOST}}/gw/version
for p in facts companion realtime privacy director voice tts; do
  curl -fsS -u demo:{{DEMO_PASS}} https://{{DEMO_HOST}}/$p/healthz || echo "$p FAIL"
done
```

浏览器检查单：

1. 口令通过后加载页面；选一场预置比赛，创建本场；
2. 提问得到文字回答；本场"安静""结束"立即生效；
3. 删除本场后刷新，旧会话不可恢复；
4. 语音：开始说话 → 停止并整理 → 候选文字出现 → 采纳后角色出声；
5. 出声中按"安静/结束"，迟到音频不播放；
6. DevTools 确认 WebSocket 连的是 `wss://{{DEMO_HOST}}/realtime/v1/connect`；
7. 第三台浏览器开语音，确认 `409 voice_in_use` 且文字不受影响（前两台可同时出声）。

## 10. 回滚卡

| 卡 | 触发 | 动作 | 用户看到 |
|---|---|---|---|
| R1 配置收缩 | 声音慢、口型不同步、TTS 超时 | GPU 上设 `VOICE_CAPABILITY=off`、`TTS_MODE=off`，重启 tts/companion | "声音暂不可用，文字和本场控制不受影响。" |
| R2 能力暂停 | 实时连接异常、控制回执异常 | 设 `FEATURE_REALTIME=false`，重启 gateway | 回到快照轮询；文字与控制保留 |
| R3 版本回退 | 新构建导致系统性失败 | 重新上传上一通过 RG1 的 commit 二进制，**不回退数据库**；若 schema 不兼容，进入"仅文字 + 最后确认快照"保守模式 | 保守模式说明 |

窗口收束：把 Caddy 口令改成随机值（等于撤口令）→ 停隧道 → 停 GPU → 记录决定。DNS 保留。

## 11. 未验证项（写进提交材料，不隐藏）

- SC10 真机噪声误触发：仅以"用户显式开始/停止"限定，不开自动收音；
- Live2D 模型与 Cubism SDK 的许可状态：以实际文件与授权为准；
- 参考音未获第三方书面授权，仅内部演示；
- 同时最多两个语音会话出声（两路租约，`TTS_VOICE_SLOTS=2`）；
- 恒源云实例的持久化与重启行为未验证（数据盘关机保留 72 小时），提交期间不重建实例。

## 9. 受控回放（房间内一键开始）

演示时不再 SSH 敲 `replay-stream`：房间顶部的「点击回放」经 gateway 调 facts 的受控入口。
管理令牌只在服务端，客户端产物里不出现。

### 9.1 配置（GPU 的 `.env.staging`，600）

| 变量 | 说明 |
|---|---|
| `REPLAY_ADMIN_ENABLED` | 默认 `false`；`true` 时才注册两个回放路由，`false` 时一律 404 |
| `REPLAY_ADMIN_TOKEN` | 开关为真时必填；随机值，泄露即轮换 |
| `REPLAY_FIXTURES_ROOT` | 回放脚本根目录，staging 指向 `/opt/fc-src/scripts/fixtures` |
| `REPLAY_RESET_BEFORE_START` | **演示专用**。`true` 时启动回放前先把本场恢复为开赛前（见 9.4）；默认 `false`，**不得带入生产** |

脚本白名单按 `match_id` → `<root>/<dir>/events.json` 解析；请求体不接受路径或命令。
新增场次只要把 fixture 放进该目录并重启 facts 即可（索引在建进程时加载）。

### 9.2 端点

| 端点 | 用途 |
|---|---|
| `POST /v1/watch-sessions/{id}/replay` | 客户端入口；要求 `X-Watch-Session` 与路径一致 |
| `POST /v1/admin/replays` | facts 管理端点；要求 `X-Admin-Token` |

期望结果：无令牌 `401`；未知场次 `404`；脚本非法 `422`；运行中重复启动 `409 replay_in_progress`
（带同一 `replay_id`）；并发超限（默认 2）`409 replay_limit_reached`；成功 `200`。

### 9.3 打开与回退

```bash
# 打开（写在 .env.staging 后重启 facts 与 gateway）
REPLAY_ADMIN_ENABLED=true
REPLAY_ADMIN_TOKEN=<随机>
REPLAY_FIXTURES_ROOT=/opt/fc-src/scripts/fixtures
pkill -f "fc/bin/fact[s]"; pkill -f "fc/bin/gatewa[y]"; bash /hy-tmp/fc/start-stack.sh

# 回退：把开关改为 false 再重启；端点回到 404，房间按钮提示「回放暂时无法启动」
```

回放注册表只在内存里：服务重启后「进行中」状态清空，再次点击会作为新回放启动。

### 9.4 回放前重置本场（`REPLAY_RESET_BEFORE_START`）

回放按「来源 + 事件键」幂等：同一场第二次播放不会产生新事件。要让演示能反复从 0:0 播到终场，
把 `REPLAY_RESET_BEFORE_START` 设为 `true`。

开启后，每次成功启动回放之前会在**单个事务**里：

1. 删除该场的 `app.conflict_clusters`、`app.fact_ledger_entries`、`app.match_snapshots` 行；
2. 插入一条 `waiting` 快照（version 1、比分为空）。

只作用于请求里的 `match_id`；未被点播的场次不受影响。重置失败返回 `503 reset_failed`，
事务回滚且不启动回放。同一场已有回放在跑时，请求先得到 `409 replay_in_progress`，
**不会**触发第二次重置。

边界：这是演示库的破坏性操作，没有墓碑、不可恢复。生产环境 MUST NOT 开启。

## 10. 回放事件解说（`REPLAY_COMMENTARY`）

点「点击回放」后，回放期间每出现一个已确认事件，director 产出一条解说投递：
黑框显示「分钟 + 解说」，角色把同一句念出来；主队进球偏喜悦，客队进球偏安慰。

- 生成在 companion（`POST /v1/commentary`，800ms 超时），失败自动降级为确定性文案。
- 与 `FEATURE_PROACTIVE_COMPANION` 无关：以「用户点了回放」为授权；会话 `allow_proactive`
  为 false 也照常解说。安静/仅文字/结束/删除仍然优先。
- 关闭：把 `REPLAY_COMMENTARY` 置回 `false` 并重启 companion 与 director。
- 已知限制：用「有新事件到达」判定回放中；将来接真实赛事流时必须改成显式回放模式。
