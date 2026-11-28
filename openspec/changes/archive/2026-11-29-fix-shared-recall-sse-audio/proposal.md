# Proposal

## Why

`/code-review` 余下四条确认的缺陷，各自违反一条既有承诺：

1. **共享显示仍拿到完整会话。** `PATCH /controls`、`PATCH /environment` 等写入型响应直接返回 `sess`，投屏设备能看到 `subject_kind`、`started_at`、`last_seen_at`；`GET` 已走白名单，写入没有（红线 6）。
2. **召回版本漏掉变化。** `RecallVersion` 取「最大对象版本 + 屏障数」。暂停一个非最大版本的偏好、或撤回某项许可时，版本不变，已生成的回复仍会把该内容送给用户（`memory-recall` 的在途复核失效）。
3. **迟到订阅丢正文。** broker 每个回合只保留最后一条事件；语音回合若在订阅前已完成 `reply.ready` 并发布 `audio.ready`，迟到订阅只拿到 `audio.ready`，文字永远收不到。
4. **音频失败卡住面板。** Web 端 `play()` 被拒（段返回 410、浏览器拦截自动播放）时只 `stop()`，不回调，`AskPanel` 停在「正在说话」，输入入口不恢复。

## What Changes

- gateway：新增统一的会话响应出口，共享显示 / 共享可见时一律返回白名单投影，覆盖读取、控制、环境、暂停、结束。
- gateway：`RecallVersion` 纳入全部对象版本之和与许可签名，任一对象或资格变化都会改变版本；不再只取最大值。
- companion：broker 按回合保留有序事件列表（带序号、有上限、60 秒过期），迟到订阅按顺序补发并去重。
- 用户端：`AudioSink` 增加 `onError`；Web 实现捕获播放失败并通知面板，面板作废本轮剩余音频、清除「正在说话」、保留文字与输入。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

- `shared-display`：新增「共享设备的写入响应 MUST 走白名单投影」。
- `memory-recall`：新增「召回版本 MUST 覆盖全部可召回对象与许可状态」。
- `companion-turn`：新增「迟到订阅 MUST 收到本回合已发生的事件」。
- `audio-playback`：新增「播放失败 MUST 结束本轮声音并恢复可用」。

## Impact

- **服务**：`gateway/cmd/gateway`、`gateway/internal/store/recall.go`、`companion/internal/httpapi`。
- **用户端**：`lib/ask/{audio_sink,audio_sink_web,ask_panel}.dart` 与测试。
- **合同 / 存储**：无新增路径或字段；`recall_version` 仍是字符串（取值格式变化，契约未固定格式）。
- **门禁与证据**：`go test` 两个服务；`flutter analyze` / `flutter test`；`scenario-shared-display.ps1` 增加写入响应断言；回归 `CP4b`、`CP4c`、`CP4d`。
