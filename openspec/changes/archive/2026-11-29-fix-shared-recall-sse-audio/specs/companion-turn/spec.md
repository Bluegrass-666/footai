# Spec Delta

## ADDED Requirements

### Requirement: 迟到订阅 MUST 收到本回合已发生的事件

SSE 订阅建立后，服务端 MUST 按发布顺序补发本回合此前全部未过期事件；MUST NOT 只补最后一条而丢掉正文。补发与实时事件 MUST 以序号去重，同一事件 MUST NOT 重复出现。

#### Scenario: 合成先于订阅

- **WHEN** 回合在订阅建立前已完成 `reply.ready` 并发出 `audio.ready`
- **THEN** 迟到订阅先收到 `reply.ready` 的正文，再收到 `audio.ready`，不出现「没有及时整理好」

#### Scenario: 多段音频

- **WHEN** 一轮声音分成多段，订阅在中间段之后建立
- **THEN** 补发此前各段与正文，之后继续推后续段
