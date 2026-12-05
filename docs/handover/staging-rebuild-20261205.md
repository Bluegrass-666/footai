# 演示环境重建交接（2026-12-05）

## 一句话

恒源云实例换成了新的 3090 Ti（驱动 535），旧 `/hy-tmp/fc` 全部丢失；按运行手册从零重建，八服务、数据库、TTS/ASR 引擎、隧道全部拉起，公网入口恢复。

## 机器

| 项 | 值 |
|---|---|
| GPU | RTX 3090 Ti 24G，驱动 **535.183.06**，宿主机 `{{GPU_HOST_IP}}` |
| SSH | `{{GPU_SSH_HOST}}:56617`（端口每次开机可能变化） |
| 系统 | Ubuntu 22.04.3，Python 3.11.10（`/usr/bin/python3.11`） |
| 系统盘 | 30G（apt 与源码） |
| 数据盘 | `/hy-tmp` **100G**（模型、venv、PG 数据、前端全部在这） |
| 国内 VM | 阿里云杭州 `{{VM_IP}}`，未改动；Caddy + 静态 + 反代 `127.0.0.1:9000` |

网络实测：本机 → GPU 上传只有 **55 KB/s**，GPU 下载约 345 KB/s；本机 → 国内 VM 6.7 MB/s，VM → GPU 1.8 MB/s。
部署物因此走「本机 → VM → GPU」中转，模型直接在这台机器上下载。

## 目录与组件

| 组件 | 位置 |
|---|---|
| 八个 Go 服务 + replay-stream | `/hy-tmp/fc/bin`（Linux/amd64，本机交叉编译） |
| 源码子集（迁移、TTS 引擎、ASR、fixtures） | `/opt/fc-src` |
| PostgreSQL 16.16 | 数据 `/hy-tmp/fc/pgdata`，集群名 `fc`，5432 |
| Redis 7.4.2 | 源码编译，`/usr/local/bin/redis-server` |
| Caddy | apt 安装，内层配置 `/hy-tmp/fc/Caddyfile.internal`，`127.0.0.1:9000` |
| 隧道 | `/hy-tmp/fc/tunnel-domestic.sh`，密钥 `/root/.ssh/tunnel_key` |
| TTS 引擎 | `/opt/fc-src/services/tts/engine` + venv `/hy-tmp/fc/venvs/tts`，8088 |
| ASR 引擎 | `/opt/fc-src/asr/engine.py` + venv `/hy-tmp/fc/venvs/asr`，8090 |
| CosyVoice 仓库 | `/hy-tmp/fc/CosyVoice`（无 `.venv`、无模型） |
| 模型 | `/hy-tmp/fc/data/Fun-CosyVoice3-0.5B`（9.1G，hf-mirror） |
| 参考音 | `/hy-tmp/fc/data/prompt.wav`（官方 `zero_shot_prompt.wav`） |
| 环境文件 | `/hy-tmp/fc/.env.staging`（600，含 DeepSeek key、DB 口令，不写进仓库） |

## 与上一版的差异

1. **torch 用 2.5.1+cu121**：驱动 535 最高 CUDA 12.2，cu128 的 wheel 装上也跑不起来。
2. **transformers 锁 4.46.3**：5.26 要求 torch≥2.6，会直接禁用 GPU。
3. **CosyVoice 只装推理依赖**：跳过 deepspeed、tensorrt-cu12、gradio、matplotlib 等训练侧包。
4. **openai-whisper 用当前版本**：requirements 钉的 20231117 在新 setuptools 下构建失败；需要 `setuptools<81` 才有 `pkg_resources`。
5. **镜像源的取舍**：pip / torch 用阿里云，模型用 hf-mirror（11 MB/s）；`download.pytorch.org` 与 ModelScope 大文件都慢。
6. **SQL 迁移器**用 `/migrations` 路径与 `-h postgres`；为了复用原脚本，写了 `/etc/hosts` 的 `127.0.0.1 postgres` 与 `/migrations` 软链。
7. **角色目录已删黑小松**：`/version` 与舞台接口返回 `lixiaozhi`、`rabbit` 两个。

## 重启顺序（无 systemd，全部手动）

```bash
pg_ctlcluster 16 fc start
redis-server --daemonize yes --save "" --appendonly no
bash /hy-tmp/fc/start-stack.sh
setsid nohup /hy-tmp/fc/start-tts-engine.sh >/var/log/fc-tts-engine.log 2>&1 < /dev/null &
setsid nohup env MODELSCOPE_CACHE=/hy-tmp/fc/data/modelscope ASR_ENGINE_PORT=8090 \
  /hy-tmp/fc/venvs/asr/bin/python /opt/fc-src/asr/engine.py >/var/log/fc-asr.log 2>&1 < /dev/null &
setsid nohup caddy run --config /hy-tmp/fc/Caddyfile.internal --adapter caddyfile >/var/log/fc-caddy.log 2>&1 < /dev/null &
setsid nohup /hy-tmp/fc/tunnel-domestic.sh >/var/log/fc-tunnel-domestic.log 2>&1 < /dev/null &
```

引擎冷启动：TTS 约 60–90 秒（加载 9G 模型），ASR 约 50 秒。

## 验收记录（2026-12-05）

| 项 | 结果 |
|---|---|
| 八个服务 `/healthz` | 8080–8087 全 200 |
| `/version` | `contract_version=2.15.0`，`feature_realtime=true`，其余 `FEATURE_*` 为 false |
| 公网 | `https://{{DEMO_HOST}}:8443` 返回 401（需要口令） |
| 隧道 | VM 上 9000 监听；八服务经隧道全部 200 |
| 舞台 | `characters` 仅 `lixiaozhi`、`rabbit` |
| 问答 | 事实提问返回 `fact_limited`，DeepSeek 端点可达 |
| TTS | 引擎 `/synthesize` 2.5s / 138KB；服务 8087 链路 2.8s 音频 |
| ASR | 模型就绪，自测 RTF 0.537 |
| 回放 | 25 条操作跑通，终态 4:6，随后按会话重置回 `waiting` |

## 回放与重置

回放脚本 `/tmp/live-events.json`（由 `scripts/fixtures/wc2026-third-place/events.json` 改写：`match_external_id` 换成 `wc2026-fra-eng-live20`、`event_key` 加 `live20-` 前缀、`speed=0.15`）。

```bash
set -a; . /hy-tmp/fc/.env.staging; set +a
setsid nohup /hy-tmp/fc/bin/replay-stream -script /tmp/live-events.json \
  > /var/log/fc-replay.log 2>&1 < /dev/null &
```

注意：`/tmp` 可能被清理，重置或重放前先确认脚本还在。

重置 SQL 与会话一致（`docs/handover/session-20261204.md`「重置演示场」）：删 `conflict_clusters`、`fact_ledger_entries`、`match_snapshots` 后插入 `waiting` 快照。

## 未验证 / 风险

- **浏览器完整一轮未做**：Live2D 渲染、麦克风、口型需要带口令实测。
- **语音输入端到端未做**：ASR 引擎自测通过，但没有从网页说一句话走完整个回合。
- **密钥来源**：DeepSeek key 与 DB 口令都在 `/hy-tmp/fc/.env.staging`；旧机丢失后 key 取自本机 `.env.local`，未发放新 key。
- **上传极慢**：以后再换二进制，仍建议走阿里云 VM 中转，不要本机直传。
- **实例重建后 SSH 端口会变**，`/hy-tmp` 会被清空；重建需按本文件重来。
- **镜像与依赖版本**：torch/transformers 是兼容性选择，不是官方推荐组合；任何升级都要先跑一次 TTS/ASR 自测。

## 回退

- 服务：用旧备份二进制替换 `/hy-tmp/fc/bin` 后按重启顺序拉起（本次没有可用的旧备份，回退等于回滚代码后重新交叉编译）。
- 数据库：迁移为纯新增，回退代码即可，无需回滚 schema。
- 前端：国内 VM `/opt/fc/web` 本次未改，回退不涉及。
