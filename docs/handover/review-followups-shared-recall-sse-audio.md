# 复查余项交接卡：共享响应、召回版本、SSE 补发与音频失败

> 阶段：CP4b / CP4c / D6 / CP3 的缺口修复（`/code-review` 后另开）
> 变更：`openspec/changes/fix-shared-recall-sse-audio/`
> 日期：2026-11-29

## 1. 用户结果

- 投屏设备无论在读取、改控制、切显示方式、暂停还是结束时，都只拿到公开字段；`subject_kind`、`last_seen_at`、开始/结束时间不再随写入响应泄露。
- 暂停一个低版本的偏好、或撤回某项召回许可后，正在生成的那句话会被察觉版本已变并丢弃，不会把刚被关掉的内容送到用户面前。
- 语音回合即使合成先于订阅完成，迟到订阅也能先收到 `reply.ready` 的正文，再收到音频事件；不再出现「有声音、没文字」或「这次没有及时整理好」。
- 音频段失效或浏览器拦截自动播放时，面板立即结束本轮声音、清除「正在说话」、恢复文字与输入；不会卡在播放中，也不重试。

## 2. 改动文件

| 层 | 文件 | 说明 |
|---|---|---|
| gateway | `cmd/gateway/main.go` | 新增 `writeSession` / `sharedViewOf`，六个会话响应统一出口；共享时走白名单 |
| gateway | `cmd/gateway/recall_handlers.go` | `RecallVersion` 调用改为带许可签名；空结果的版本用同一函数生成 |
| gateway | `internal/store/recall.go` / `recall_test.go` | 版本改为「最大.总和.屏障.许可签名」，覆盖任意对象变化与资格变化 |
| companion | `internal/httpapi/api.go` | broker 保留有序事件（上限 8、60 秒过期、带 `seq`），补发全部并按最后一条收尾；通道事件按序号去重 |
| companion | `internal/httpapi/api_test.go` | 新增补发顺序、保留上限、序号递增用例 |
| 用户端 | `lib/ask/audio_sink.dart` / `audio_sink_web.dart` / `audio_player.dart` | `play` 增加 `onError`；Web 实现播放失败时静默并回调 |
| 用户端 | `lib/ask/ask_panel.dart` | 收到 `onError` 后作废本轮剩余音频、恢复状态与输入 |
| 测试 | `test/audio_player_test.dart`、`test/ask_panel_test.dart` | 假对象补参数；新增「播放失败恢复可用」用例 |
| 门禁 | `scripts/scenario-shared-display.ps1` | 新增共享下 PATCH 控制响应的白名单断言（19 条） |
| 门禁 | `scripts/memory-lifecycle-scenario.ps1` | ml1 改为断言版本非空且形如 `数字.数字.`，不再绑定 `0.0` |

无迁移、无新增接口或字段；`recall_version` 仍是字符串。

## 3. 命令与结果

```powershell
gofmt -w <上述 Go 文件>
go build ./services/gateway/... ./services/companion/...     # 通过
go vet   ./services/gateway/... ./services/companion/...     # 通过
go test  ./services/gateway/... ./services/companion/...     # 全通过

cd apps/companion_client; flutter analyze                    # No issues found
cd apps/companion_client; flutter test                       # 101 个全通过

pwsh scripts/scenario-shared-display.ps1                     # 通过 19 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP4b -ProductDocsRoot product/docs   # 通过 5 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP4c -ProductDocsRoot product/docs   # 通过 5 / 失败 0
pwsh scripts/acceptance.ps1 -Stage CP4d -ProductDocsRoot product/docs   # 通过 5 / 失败 0
```

新增确定性用例：
- `TestRecallVersionChangesOnLowVersionPause`：暂停低版本对象、撤回许可都必须改变版本。
- `TestEventsReplaysReplyBeforeAudio`：正文与音频都补发且顺序正确。
- `TestBrokerRetainsEventsInOrder` / `TestBrokerTrimsRetainedEvents`：顺序、序号、上限。
- `播放失败时结束本轮声音，文字与输入恢复`：队列清空、状态复位、不再请求下一段。

## 4. 未解决风险

1. **共享白名单是手写的。** 新增会话字段时要同时判断是否给共享设备；漏判仍是泄露。建议后续用一份字段清单做测试，而不是逐项字符串断言。
2. **`recall_version` 格式变化。** 由 `max.barriers` 变为 `max.sum.barriers.signature`；契约只承诺字符串，内部脚本 ml1 已改为不绑定具体值。若有外部消费者按格式解析会失效。
3. **保留事件上限 8 条。** 超长多段音频的迟到订阅仍可能缺最早几段；正文是第二条，不受影响。
4. **播放失败不重试。** 一段失败即整轮静音，符合「失败关闭」；若产品希望跳到下一段，需要新的决策。
5. **companion 端的 `EmptyRecall()` 仍用 `"0.0"`。** 它只在 gateway 不可达时作为本地占位，不参与跨服务比较；与服务端格式不一致但不影响判断。

## 5. 回退方法

- gateway：删除 `writeSession`/`sharedViewOf`，恢复各处理器直接 `WriteJSON(sess)`；`RecallVersion` 恢复两参数版本并还原 ml1 断言。
- companion：broker 恢复单条 `last` 保留，`handleEvents` 恢复只补最后一条。
- 用户端：移除 `onError` 参数与面板分支即可；四处互相独立，可分别回退。
- 无数据迁移，回退不影响其他服务。
