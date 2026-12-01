# Proposal

## Why

CP3 的完成定义里，「播放中说停 → 服务端 3 秒内收敛为 `stopped`」和「播放中打断」还没有闭合：前端只在本地静音，director 的 `playback` 状态机存在但没有调用方，`playback.changed` 只有一条日志，用户路径上没有真实发射点。现有的 `audio-playback` 规格已经要求这些行为，实现落后于规格。

## What Changes

- 用户端在开始播放前读取 director 的播放状态；director 不可达、返回 `blocked` 或控制版本落后时，本段不播放，只保留文字（失败关闭）。
- 用户端在 `audio.ready` 被接受后上报 `armed`，浏览器真正开始播放时上报 `playing`，最后一段自然播完上报 `ended`；用户停止、关闭声音、切走窗口、结束本场时先本地静音，再上报 `stopped`。
- director 继续作为播放状态的单一持有者，校验控制版本与合法迁移；每次迁移写一条结构化日志（`playback.changed`）。
- CP3 不把 `playback.changed` 送入回合 SSE：回合流在最后一段 `audio.ready` 后即收尾，延长流生命周期与新增上报端点不在本次范围，留给 55 号实时通道。同步修改 `audio-playback` 中“事件流依次出现 `playback.changed`”的要求。
- 补 V3 场景与 Flutter 单测：播放中停止、切后台、结束本场三条路径都要在 3 秒内让 director 读到 `stopped`；director 不可达时不出声。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `audio-playback`: 增加用户端上报与播放前 director 复核的要求；把 `playback.changed` 在 CP3 的发射点定义为 director 结构化日志，不再要求出现在回合事件流。

## Impact

- 代码：`apps/companion_client`（新增 director 客户端与播放上报，`AskPanel` 的播放/停止路径，房间页的可见性与结束路径）；`services/director`（状态机与测试保持，补一个可断言的上报路径）。
- 契约：不新增公开路径；沿用已登记的 `GET/POST /v1/playback/{session_id}` 与 `playback.changed`。用户端新增 `DIRECTOR_BASE_URL` 构建常量。
- 文档：CP3 施工设计 §2.3（事件送达）、§6（四次核对的实际范围）、§10（V3 场景）需要同步。
- 风险：director 故障时按失败关闭处理，已合成好的声音也会被放弃；这是 CP3 L1 降级的代价。`playback.changed` 不进用户可见事件流，等 55 号再补。
