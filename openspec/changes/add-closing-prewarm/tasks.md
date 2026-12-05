# Tasks

## 1. 合同与开关

- [x] 1.1 契约：新增 `POST /v1/speech/warm`，版本升到 2.20.0。验证：`pwsh scripts/check-contracts.ps1` 通过。
- [x] 1.2 gokit config 增加 `REPLAY_CLOSING_PREWARM`（默认 false，非布尔拒绝启动）。验证：单测。

## 2. TTS 预热

- [x] 2.1 tts 增加 `POST /v1/speech/warm`：复用现有合成与缓存，只合成不返回音频、不绑定会话；重复预热命中缓存。验证：单测覆盖首次合成与二次命中。

## 3. 触发与文案

- [x] 3.1 director 轮询回放状态（facts 只读接口，REPLAY_ADMIN_TOKEN），当 `elapsed ≥ duration − 5` 时触发一次预热；同一 replay_id 只预热一次。验证：单测覆盖触发、幂等、状态不可达时不触发。
- [x] 3.2 预热时生成终场文案并缓存到会话状态；终场事件 MUST 复用同一字符串，不重复生成。验证：单测断言预热与终场用的是同一句。
- [x] 3.3 预热失败（模型或 TTS 不可用）只记日志，不重试、不阻塞；终场回落现算。验证：单测覆盖两条失败路径。
- [x] 3.4 tts 音频缓存 TTL 可配置（默认 12 分钟）。验证：单测断言配置生效。

## 4. 验收与回归

- [x] 4.1 `go test ./services/facts/... ./services/companion/... ./services/tts/...` 与 `flutter test` 全绿。验证：输出留档。
- [x] 4.2 staging 演练：开启后回放跑到终场前出现预热日志；终场首包 <1 秒；关闭开关回落。验证：日志与耗时记录。
- [x] 4.3 交接记录：触发点、失败回落、开关与回退。验证：文档可执行。

## Workflow follow-up

- 评审通过后归档，并把两个 delta 合并回主规格。
