# tts/engine — 本地合成引擎

## 目的

把定稿文字变成 WAV，由 `services/tts` 在 `TTS_MODE=local` 时调用。

**不解决**：资格判定、播放状态、音色授权。引擎不保存文本与音频。

## 合同

- `POST /synthesize` `{text, max_duration_ms}` → `audio/wav`，响应头 `X-Duration-Ms`；空文本 400，超过 12 秒 504。
- `GET /healthz` → 模型名、参考音、缓存条目数与并发上限。
- 音色嵌入按「路径 + 大小 + mtime」缓存；文件替换自动重建；重启即重建。
- 并发上限默认 2（两路语音），超时默认 12000ms，两者都可用环境变量覆盖。

## 场景验收

| 情境 | 期望 |
|---|---|
| 正常合成 | 返回可播放 WAV，时长与文字匹配 |
| 连续两次同一参考音 | 第二次不重新构建嵌入（`cache_builds` 不增） |
| 替换参考音文件 | 指纹变化，自动重建嵌入 |
| 引擎内超时 | 返回 504，合成服务映射为 `speech_timeout` |

## 运行入口

```powershell
# 依赖：CosyVoice 仓库的 venv（torch cu128 + 仓库 requirements）
pwsh services/tts/engine/run.ps1 `
  -Venv <CosyVoice 仓库>/.venv `
  -Repo <CosyVoice 仓库> `
  -ModelDir <模型目录> `
  -PromptWav <参考音 wav>

# 自测（不需要模型）
python -m unittest -q services/tts/engine/test_cache.py
```
