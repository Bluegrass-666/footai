# 人工验收：语音采用 → 文字提问

> 目的：把 49 号留下的"采用之后没有下文"在真实浏览器里走一遍。
> 自动取证：`docs/acceptance/adopt-to-answer-20261128.md`（脚本 `scripts/adopt-to-answer-check.py`）。

## 起服务

```powershell
# 1. 依赖
pwsh scripts/dev-up.ps1
docker compose --env-file .env.local -f infrastructure/compose/compose.yaml run --rm migrate

# 2. 四个服务（各开一个窗口）
$env:APP_ENV='local'; $env:GATEWAY_ADDR='127.0.0.1:8080'; $env:FACTS_BASE_URL='http://127.0.0.1:8081'
go run ./services/gateway/cmd/gateway

$env:APP_ENV='local'; $env:FACTS_ADDR='127.0.0.1:8081'
go run ./services/facts/cmd/facts

$env:APP_ENV='local'; $env:COMPANION_ADDR='127.0.0.1:8082'
$env:COMPANION_GATEWAY_URL='http://127.0.0.1:8080'; $env:COMPANION_FACTS_URL='http://127.0.0.1:8081'
$env:COMPANION_LLM_MODE='live'; $env:CORS_ALLOWED_ORIGINS='http://localhost:5173'
go run ./services/companion/cmd/companion

$env:APP_ENV='local'; $env:VOICE_ADDR='127.0.0.1:8086'; $env:VOICE_ASR_MODE='final_fixed'
$env:CORS_ALLOWED_ORIGINS='http://localhost:5173'
go run ./services/voice/cmd/voice

# 3. 网页（必须带 --no-web-resources-cdn，否则白屏）
cd apps/companion_client
flutter run -d chrome --no-web-resources-cdn `
  --dart-define=GATEWAY_BASE_URL=http://127.0.0.1:8080 `
  --dart-define=FACTS_BASE_URL=http://127.0.0.1:8081 `
  --dart-define=VOICE_BASE_URL=http://127.0.0.1:8086 `
  --dart-define=COMPANION_BASE_URL=http://127.0.0.1:8082
```

## 人工清单

| # | 步骤 | 通过标准 | 备注 |
|---|---|---|---|
| 1 | 进入房间页，点「开始说话」，说一句，点停止 | 出现可编辑文字；不点开始不会请求麦克风 | 桩模式下文字固定，属正常 |
| 2 | 点「采用这段文字」 | 输入框被预填成那段文字，提示语说的是"点发送后才会回答"，**不再**出现"提问入口还没开放" | 本次修的文案 |
| 3 | 在输入框里改两个字再点发送 | 回答针对改后的内容；服务端记录 `origin=user_voice` 且带来源语音回合 | 自动取证已验证 |
| 4 | 回答出现后点「结束本场」 | 界面显示已结束，之后 10 秒内没有新回答 | |
| 5 | 刷新页面 | 不自动恢复麦克风；问答入口不可用 | |

判定：5 项全部通过才算这条链路验收完成；任一项不过，把现象和截图发我，我按现象定位。
