# staging 演示部署交接（2026-12-02）

## 入口与平台

- 公网：`https://{{DEMO_HOST}}`（Caddy basic auth；口令见提交材料，不写入仓库）
- 香港 VM：`23.91.96.203`（Debian 12），Caddy + `tunnel` 用户（仅 permitlisten 9000）
- GPU：恒源云 RTX 3090 24G，`ssh -p 52915 root@{{GPU_SSH_HOST}}`，数据盘 `/hy-tmp`
- 隧道：GPU 主动 `ssh -R 9000:127.0.0.1:9000 tunnel@23.91.96.203`；VM Caddy 反代 `127.0.0.1:9000`
- 域名 DNS：Porkbun，`demo` A 记录 → `23.91.96.203`

## 国内主入口（2026-12-02 晚新增，演示用这个）

- URL：`http://{{VM_IP}}:8443`（basic auth：demo / 口令见提交材料）
- 阿里云杭州轻量 2C2G / Ubuntu 22.04；Caddy 静态根 `/opt/fc/web`，`@api` 路径反代 `127.0.0.1:9000` 并 `header_up Host {upstream_hostport}`
- GPU → 国内 VM 反向隧道：`root@{{VM_IP}}` 的 9000；脚本 `/hy-tmp/fc/tunnel-domestic.sh`（GPU 上 setsid 运行）
- 前端按 `http://{{VM_IP}}:8443` 重建，静态放在国内 VM（JS 2.9MB 实测 0.36s）
- GPU `.env.staging`：`CORS_ALLOWED_ORIGINS` 含两个 origin；`REALTIME_BASE_URL=ws://{{VM_IP}}:8443/realtime`；八服务已重启
- 已验证：首页/`/gw/healthz`/`/facts` 200；Live2D iframe 1；房间显示 1:0 已确认；实时已连接
- 香港 VM + 域名 `{{DEMO_HOST}}` 降为备份；cpolar 免费版不可用（GPU→海外隧道服务器超时）

## 运行中的组件（GPU 内）

| 组件 | 位置 | 端口 |
|---|---|---|
| 八个 Go 服务 | `/hy-tmp/fc/bin`（`/opt/fc` 软链） | 8080–8087 |
| PostgreSQL 16.6（源码编译） | 数据 `/hy-tmp/fc/pgdata`，bin `/opt/pg16/bin` | 5432 |
| Redis 7.4.2（源码编译） | `/usr/local/bin` | 6379 |
| 内层 Caddy | `/hy-tmp/fc/Caddyfile.internal` | 127.0.0.1:9000 |
| 隧道 | `/hy-tmp/fc/tunnel.sh` | 反向 9000 |
| 前端 | `/hy-tmp/fc/web`（含 `/live2d`） | — |
| CosyVoice 模型 | `/hy-tmp/fc/data/Fun-CosyVoice3-0.5B` | — |
| 参考音 | `/hy-tmp/fc/data/prompt.wav` | — |
| TTS 引擎 | `/hy-tmp/fc/tts-engine`，venv `/hy-tmp/fc/venvs/tts` | 8088 |
| ASR 引擎 | `/hy-tmp/fc/asr`，venv `/hy-tmp/fc/venvs/asr` | 8090 |
| 环境文件 | `/hy-tmp/fc/.env.staging`（600） | — |
| DB 口令 | `/hy-tmp/fc/.dbpass`（600） | — |

## 重启顺序

```bash
runuser -u postgres -- /opt/pg16/bin/pg_ctl -D /hy-tmp/fc/pgdata -l /hy-tmp/fc/pgdata/server.log start
redis-server --daemonize yes --save '' --appendonly no
bash /opt/fc/start-stack.sh
cd /opt/fc && nohup caddy run --config /hy-tmp/fc/Caddyfile.internal --adapter caddyfile >/var/log/fc-caddy.log 2>&1 &
FC_VM_HOST=23.91.96.203 nohup /opt/fc/tunnel.sh >/var/log/fc-tunnel.log 2>&1 &
```

语音引擎：

```bash
MODELSCOPE_CACHE=/hy-tmp/fc/data/modelscope ASR_ENGINE_PORT=8090 \
  nohup /hy-tmp/fc/venvs/asr/bin/python /opt/fc/asr/engine.py >/var/log/fc-asr.log 2>&1 &
cd /opt/fc/tts-engine && \
TTS_COSYVOICE_REPO=/opt/fc/CosyVoice \
TTS_ENGINE_MODEL_DIR=/opt/fc/data/Fun-CosyVoice3-0.5B \
TTS_ENGINE_PROMPT_WAV=/opt/fc/data/prompt.wav \
TTS_ENGINE_PROMPT_TEXT='You are a helpful assistant.<|endofprompt|>希望你以后能够做的比我还好呦。' \
  nohup /hy-tmp/fc/venvs/tts/bin/python -m uvicorn app:app --host 127.0.0.1 --port 8088 \
  >/var/log/fc-tts.log 2>&1 &
```

## 已验证

- `/gw/healthz`、`/facts/v1/matches`、`/facts/v1/matches/demo-001/snapshot` 公网 200
- 本场创建、安静/结束路径、Live 模型问答（DeepSeek）正常
- 已确认比分 1:0 写入 `app.match_snapshots` version 2
- Live2D 模型独立页面渲染通过；前端已内嵌（iframe + StagePlaceholder 插槽），资源公网 200
- `flutter analyze` 干净，209 个测试通过

## 未完成 / 已知坑

- TTS 依赖（openai-whisper）与 ASR torch cu128 安装中；CosyVoice 模型上传中
- 语音端到端（出声、口型、停止即停）未测试
- 真实浏览器内的 Live2D 舞台未目视确认（headless Flutter 截图空白，疑为 CanvasKit/headless 限制）
- 产品说明计划书未开始（12/05 10:00 提交）
- 坑：客户端 API 必须绝对 URL；内层 Caddy 需要 `header_up Host {upstream_hostport}`；二进制需 chmod +x；驱动 570 用 torch cu128；`APP_ENV=staging` 拒绝 `.invalid` 占位但允许空值

---

## 2026-12-03 00:10 停服交接（最终状态，覆盖上面的 HTTP 入口）

### 演示入口

- **URL：`https://{{DEMO_HOST}}:8443`**（basic auth：用户名 `demo`；口令见提交材料，不写入仓库）
- DNS：Porkbun，`demo` A 记录 → `{{VM_IP}}`（已改，不再指向香港 VM）
- 证书：复用香港 VM 的 Let's Encrypt（CN=`{{DEMO_HOST}}`，有效期至 2027-03-02），已拷到国内 VM
  `/etc/caddy/certs/demo.crt` `demo.key`（owner caddy，644/640）
- 国内 VM：阿里云杭州 `{{VM_IP}}`，Ubuntu 22.04；Caddy `https://demo...:8443`，
  静态根 `/opt/fc/web`，`@api` 反代 `127.0.0.1:9000` 并 `header_up Host {upstream_hostport}`
- GPU：恒源云 3090，`{{GPU_HOST_IP}}:52915`（`{{GPU_SSH_HOST}}` 会被本机代理解析成 fake-ip，
  用真实 IP + `ProxyCommand=none`）；数据盘 `/hy-tmp`

### 今晚新增/修改（代码未提交）

- Live2D：`lib/stage/live2d_stage.dart`、`live2d_state.dart`、`live2d_view*.dart`；
  `stage_placeholder.dart` 增加 portrait 插槽（D2 也渲染）；`main.dart` 舞台接入；
  `web/live2d/`（stage.html、pixi、cubism4、Live2D Core、rabbit 模型）
- 音频：`audio_sink_web.dart` 复用同一个 Audio 元素、手势内解锁、不清空 `src`、
  `finally` 恢复 `volume`、播放前 `volume=1/muted=false`；`audio_sink.dart`/`audio_player.dart`/
  `ask_panel.dart`/`main.dart` 增加 `unlock`；两个测试 fake 补 `unlock`
- 服务端演示参数：`services/tts/cmd/tts/main.go` 合成超时 8s；
  `services/tts/internal/synth/local.go` 引擎客户端 8s；`services/companion/internal/ttsclient/client.go` 12s
- GPU 已部署：新 tts/companion 二进制；`.env.staging` 增加 `COMPANION_TTS_URL=http://127.0.0.1:8087`、
  `TTS_GATEWAY_URL=http://127.0.0.1:8080`；onnxruntime-gpu 1.20.2；cuDNN 9 在
  `venvs/tts/.../nvidia/cudnn/lib`（`start-tts-engine.sh` 已加 `LD_LIBRARY_PATH`）；
  wetext 离线模型 `/hy-tmp/fc/data/wetext-model`（改动 `wetext/wetext.py` 第 38 行为本地路径）；
  ASR 部署副本 `/opt/fc/asr/engine.py` 已把 `device="cpu"` 改为 `"cuda"`
- 数据：`demo-001` 账本确认条目 `demo-goal-1` + 快照 version2 `confirmed` 1:0

### 已验证

- 国内手机 4G + HTTPS 可打开；兔子显示；比分 1:0；实时已连接
- TTS：`audio.ready` + 音频 200（172KB WAV）；App 显示"正在说话"、兔子嘴动
- 静态 `test.wav` / `test.mp3` 在电脑可播；**vivo 自带浏览器不能播**（换 Chrome/Edge/Safari）
- 最后两处播放器修复（00:04 清空 src、00:07 恢复音量）已上传，**停服前未收到最终出声确认**

### 2026-12-03 09:5x 重启验收

- GPU 实例未关机，只是进程全停；按本文「明天重启顺序」拉起后八服务 healthz 全 200
- 坑：VM 上残留昨夜隧道会话语占 9000（`ss -lntp | grep 9000` 看到 11 小时前的 sshd），
  先 `kill` 该 pid，GPU 上 `tunnel-domestic.sh` 的 5s 重试循环会自动重连
- 引擎自测：`POST 127.0.0.1:8088/synthesize` → 220KB / 24kHz / 4.6s 音频，耗时 5.2s
- 带口令公网实测：`/`、`/gw/healthz`、`/facts/v1/matches/demo-001/snapshot` 均 200
- **用户实测确认：有声，兔子嘴巴有动 —— 音量修复闭环**

### 已知问题 / 未验证

- vivo/夸克类自带浏览器的媒体播放器不支持该音频 → 演示材料要求 Chrome/Edge/Safari
- ASR 约 8–10s（含说话 + 1.2s VAD 静音 + 终稿）；说完点"停止并整理"可快 1–2s
- TTS 首声约 3.5–5s（为演示放宽到 8s；产品目标仍是 3s）
- 单路语音租约 15s；多标签/旧会话会 409，测试前关掉其他页面
- 参考音未获第三方书面授权（仅内部演示）；DeepSeek key、根密码、cpolar token 曾在聊天出现，演示后轮换
- GPU 容器无 systemd；全部用 `setsid nohup`；香港 VM 的 SSH 从本机常被重置，可经 GPU 或国内 VM 跳转

### 明天重启顺序

1. 云控制台启动：恒源云 3090 实例、阿里云国内 VM（IP 不变）；香港 VM 可不启
2. GPU 上：

```bash
runuser -u postgres -- /opt/pg16/bin/pg_ctl -D /hy-tmp/fc/pgdata -l /hy-tmp/fc/pgdata/server.log start
redis-server --daemonize yes --save '' --appendonly no
bash /hy-tmp/fc/start-stack.sh
bash /hy-tmp/fc/start-tts-engine.sh
MODELSCOPE_CACHE=/hy-tmp/fc/data/modelscope ASR_ENGINE_PORT=8090 \
  setsid nohup /hy-tmp/fc/venvs/asr/bin/python /opt/fc/asr/engine.py >/var/log/fc-asr.log 2>&1 &
setsid nohup caddy run --config /hy-tmp/fc/Caddyfile.internal --adapter caddyfile >/var/log/fc-caddy.log 2>&1 &
setsid nohup /hy-tmp/fc/tunnel-domestic.sh >/var/log/fc-tunnel-domestic.log 2>&1 &
```

3. 国内 VM：`systemctl start caddy`；确认 `/opt/fc/web` 与证书
4. 等 TTS 引擎约 40s、ASR 约 20s；`curl -u demo:... https://{{DEMO_HOST}}:8443/gw/healthz`
5. 浏览器无痕打开；开声音问一句；确认声音 + 嘴动；再测"开始说话/停止并整理"

### 停服说明

- GPU 八服务、TTS/ASR 引擎、内层 Caddy、隧道、PG/Redis 已停；国内 VM Caddy 已停
- 云实例需在控制台停止计费：GPU 按小时；国内 VM 按套餐（停实例保留 IP/盘）
- 域名入口保留；服务重启后 URL 不变
