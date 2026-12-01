# 问题卡：CP3 语音链路的代码审查发现

- 日期：2026-11-28
- 状态：待决定（不在 CP4a 范围内，未被修复）
- 阶段：CP3（语音回合、合成、播放）
- 触发原因：2026-11-28 执行 `/code-review`（覆盖 `ac43000 → 43ebb8d` 的整段差异），在与 CP4a 无关的 CP3 语音链路里发现 4 条 important 与 4 条 nit。

## 1. 正在做什么

同一天完成 CP4a（关系许可与派生状态）并归档。CP4a 自身引入的两条 nit 已单独修复并重跑门禁；本卡只记录审查在 CP3 语音链路上发现、但**不属于本次变更**的问题，未做任何修改。

## 2. 不确定什么

1. 这 8 条是否要合并成一次修复变更，还是按 SSE / 前端 / 引擎三块分别处理。
2. 「晚到订阅者拿不到正文」与「事件重复投递」都出在 `subscribe` 与 `lastEvent` 的时序上，修法互相牵连，是否需要一起改。
3. `run.ps1` 的启动路径问题是否说明本地引擎从未按 README 的方式启动过（若是一直用别的命令，README 就是错的）。
4. 前端「卡在正在说话」是否与播放器自动播放策略有关，需要在真实浏览器里复现才能定性。

## 3. 发现（按影响排序）

### 3.1 important

| # | 位置 | 问题 | 用户看到什么 |
|---|---|---|---|
| 1 | `services/companion/internal/httpapi/api.go:271` | 每个回合只保留一条事件；降级回合最后留下的是 `session.degraded`，重放后补一条不带 `text` 的 `reply.ready`，重放分支也没有 `session.degraded` 的处理 | 事实服务不可达时，晚连上 SSE 的客户端停在「正在整理」，12 秒后显示「这次没有及时整理好」，而不是降级文案 |
| 2 | `services/companion/internal/httpapi/api.go:267` | `subscribe` 先于 `lastEvent` 执行，两者之间发布的事件既进留存又在通道里，被投递两次 | 多段语音时同一段 `audio.ready` 来两次，听感上重复播放第一段 |
| 3 | `services/companion/internal/httpapi/run.go:215` | 冷却期内（或共享显示、会话已结束导致合成被拒）`speak` 静默返回，不发任何事件 | 客户端以为还有音频，SSE 白等到 10 秒上限；`speech_cooldown` / `speech_failed` / `voice_in_use` 三个降级分支对这类回合永远不触发 |
| 4 | `apps/companion_client/lib/ask/ask_panel.dart:417` | `_playNext` 依赖 `onEnded` 推进，但 `WebAudioSink` 吞掉 `play()` 的拒绝且不监听 `error` 事件 | 音频 403/410/404 或自动播放被拦时，界面永久停在「正在说话」，停止按钮成为唯一出路 |

### 3.2 nit

| # | 位置 | 问题 |
|---|---|---|
| 5 | `services/tts/engine/run.ps1:44` | 从仓库根按 README 启动时 `uvicorn` 找不到 `app` 模块（没有切到脚本目录、也没传 `--app-dir`），本地引擎起不来 |
| 6 | `services/tts/engine/app.py:82` | `TTS_ENGINE_CONCURRENCY` 解析了但未使用，执行器写死 `max_workers=1`，`/healthz` 却照报该值 |
| 7 | `services/companion/internal/httpapi/api.go:352` | `segmentOf` 是死代码，文档注释挂在了它身上，真正在用的 `isLastSegment` 没有注释 |
| 8 | `services/companion/internal/httpapi/run.go:279` | 失败进入冷却后，同一回复的后续分段仍继续合成，冷却要到下一回合才生效 |

## 4. 已知风险

1. 第 1、2 条都在同一段 SSE 时序代码里，只修一条会让另一条的复现条件变模糊。
2. 第 3 条修法是"静默返回前补发 `session.degraded`"，但 `session.degraded` 的语义目前只在降级文案里用，扩大使用范围前要确认前端不会把它显示成错误。
3. 第 4 条需要浏览器侧复现（自动播放策略、音频过期），无法只靠接口断言证明。
4. 这些都不影响 CP4a 的承诺（无许可不保存、关掉即失效），因此没有阻塞归档。

## 5. 最少需要哪个决定

选择处理方式：一次性修复变更 / 分 SSE、前端、引擎三次 / 只修第 1 条 / 全部暂缓。决定前保持现状，不做局部修补。

## 6. 决定前的保守默认

- 不修改任何 CP3 代码；
- 语音能力继续按 `open-voice-gate` 的结论停在当前状态（`VOICE_CAPABILITY` 默认 `off`）；
- 本卡与 51 号 CP4a 无依赖，CP4b 可以在它决定之前开工。

## 7. 复现与验证入口

```powershell
# 契约与默认值（与这些发现无关，用于确认环境可用）
pwsh scripts/check-contracts.ps1
pwsh scripts/check-defaults.ps1

# CP3 现有场景（当前全绿，说明上面 4 条都没有被现有断言覆盖）
pwsh scripts/acceptance.ps1 -Stage CP3 -ProductDocsRoot product/docs
```

补充说明：审查报告称"仓库其余 Go 代码 gofmt 干净"并不准确——`snapshot.go`、`identity.go`、`store/profile.go`、`services/tts/internal/httpapi/api.go` 在本卡记录的时点之前就未格式化；CP4a 新增文件已单独 `gofmt -w`。
