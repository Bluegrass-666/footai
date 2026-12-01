# Tasks

## 1. 共享写入响应走白名单

- [x] 1.1 gateway 新增统一会话响应出口，五个写入处理器改用；创建仍 201；验证：单测（白名单字段）与 `scenario-shared-display.ps1` 断言
- [x] 1.2 共享投影保留 `spoiler_mode`；验证：既有 `TestSharedSessionViewCarriesSpoilerMode`

## 2. 召回版本覆盖全部变化

- [x] 2.1 `RecallVersion` 纳入对象版本总和、屏障数与许可签名；调用点更新；验证：`recall_test.go` 覆盖暂停低版本对象、许可变化
- [x] 2.2 保持只依赖确定性输入；验证：单测

## 3. 迟到订阅补发全部事件

- [x] 3.1 broker 按回合保留有序事件（上限 8、60 秒过期、带序号）；验证：单测（补发顺序、去重、过期）
- [x] 3.2 `handleEvents` 补发全部事件并按最后一条决定收尾；验证：单测（reply.ready + audio.ready 都收到）
- [x] 3.3 保留既有语义：取消 / 最后一段 / 语音等待上限；验证：既有 SSE 用例

## 4. 播放失败恢复可用

- [x] 4.1 `AudioSink.play` 增加 `onError`；Web 实现与所有假对象更新；验证：`flutter analyze`
- [x] 4.2 面板收到错误后作废本轮音频、清除「正在说话」、保留文字与输入；验证：widget 测试
- [x] 4.3 满足「不重试」：同回合后续段不再尝试；验证：测试断言队列清空

## 5. 门禁与证据

- [x] 5.1 `go build/vet/test` gateway 与 companion 全通过
- [x] 5.2 `flutter analyze` / `flutter test` 全通过
- [x] 5.3 回归 `acceptance -Stage CP4b`、`CP4c`、`CP4d` 与 `scenario-shared-display.ps1`
- [x] 5.4 写 `docs/handover/review-followups-shared-recall-sse-audio.md`

## Workflow follow-up

- 归档前 `openspec validate fix-shared-recall-sse-audio`，再用 `/opsx:archive` 并入主规格。
