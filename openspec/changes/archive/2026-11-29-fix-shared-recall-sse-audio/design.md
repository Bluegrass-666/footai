# Design

## Context

- gateway 只有 `GET /v1/watch-sessions/{id}` 用了 `sharedSessionView`；五个写入处理器直接 `WriteJSON(sess)`。
- `store.RecallVersion(objects, barriers)` 返回 `max(version).barriers`；许可状态不参与。
- companion `broker` 每回合只存 `last` 一条保留事件；`handleEvents` 只补发这一条。
- `AudioSink.play` 没有失败回调；`WebAudioSink` 在 `play()` 拒绝时静默 `stop()`。

## Decisions

### D1 会话响应统一走一个出口

新增 `writeSession(w, status, sess)`：判断 `display_mode`/`visibility_profile` 是否为 shared，是则返回 `sharedSessionView`，否则返回完整对象。五个处理器改用它；创建仍用 201。

- 备选：只改 controls 与 environment。否——暂停/结束同样是共享设备会触发的写入，漏一个就还是泄露。
- 代价：共享投影要带 `spoiler_mode`（已在 `add-presentation-mode-and-room-shell` 补上），否则投屏显示错档位。

### D2 召回版本改为「最大 + 总和 + 屏障 + 许可签名」

`RecallVersion(objects, barriers, consentSignature)` 返回 `max.sum.barriers.signature`。暂停低版本对象会改变总和；许可撤回/到期会改变签名；删除有屏障计入 barriers。

- 备选：加一张 subject 级 mutation 计数表并每次写入自增。否——需要迁移，且删除路径分散，容易漏；先把现有数据算全。
- 代价：版本字符串不再只由最大值构成，排障时要看四项；日志已记录前后版本。

### D3 broker 保留有序事件，带序号去重

每回合保留最近 8 条事件（60 秒过期），事件带递增 `seq`。订阅后先补发全部保留事件，再流式接收；`seq <= 已补发` 的事件跳过，避免订阅窗口内重复。

- 备选：把 reply.ready 单独存一份。否——多段音频同样会丢中间段，列表更直接。
- 代价：每回合最多 8 条事件的内存；超出后最早的被丢弃。

### D4 播放失败走显式 `onError`

`AudioSink.play` 增加可选 `onError`；Web 实现在 `play()` 拒绝与元素错误时回调并停止。面板收到后作废本轮剩余音频（`_revokeAudio`），状态恢复为「这段声音没能播放，文字仍在上方」。

- 备选：失败时直接回调 `onEnded` 让队列前进。否——会把没播出的段记成播完，最后还上报 `ended`。
- 代价：`AudioSink` 的实现与测试假对象都要补参数；接口仍是可选参数，调用方可不传。

## Risks / Trade-offs

- **共享投影字段不全**：白名单是手写的；新增会话字段时要同时想清楚是否给共享设备。
- **版本字符串格式变化**：任何外部脚本若按 `max.barriers` 解析会失效；契约只承诺它是字符串，检查脚本只用相等比较。
- **保留事件上限**：8 条之外的历史不再补发，超长多段音频的迟到订阅仍可能缺早期段；正文 `reply.ready` 是第 2 条，实际不受影响。
- **`onError` 不重试**：一段失败即整轮静音，符合「失败关闭」，但用户可能更希望跳到下一段。

## Migration Plan

1. 先改 gateway 投影与召回版本（含单测/脚本断言）。
2. 再改 companion broker 与事件补发。
3. 最后改客户端音频失败路径与测试。
4. 回退：四处互相独立，可分别还原；无数据迁移。
