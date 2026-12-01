# companion-turn Specification

## Purpose

定义陪看回合作为"一次用户输入从接受到呈现的完整处理单元"的边界：怎么建立、什么时候失效、取消如何生效、哪些事实能进、什么不许留下。它不定义说什么，只定义什么时候还能说。

## Requirements

### Requirement: 陪看回合 MUST 绑定活动会话并以幂等键创建

创建回合 MUST 校验 `session_id` 对应会话处于 `active`；会话已结束、已删除或已暂停时 MUST 返回 `409` 且 MUST NOT 新建记录。同一 `session_id` 与同一幂等键的重复请求 MUST 返回首次结果，MUST NOT 产生第二个回合。

#### Scenario: 重复提交同一条输入

- **WHEN** 客户端用同一 `session_id` 与同一幂等键连续提交两次
- **THEN** 第二次返回与第一次相同的 `turn_id`，且 `app.companion_turns` 只有一行

#### Scenario: 会话已结束

- **WHEN** 用户已结束本场后提交新输入
- **THEN** 返回 `409`，错误码 `COMPANION_SESSION_NOT_ACTIVE`，不新建回合

#### Scenario: 跨会话读取

- **WHEN** 另一个匿名会话尝试读取该 `turn_id`
- **THEN** 返回 `404`，不泄露存在性

### Requirement: 回合 MUST 可从任何非终态取消且取消不可逆

用户停止、静音、结束本场或关闭会话后的任意时刻，尚未呈现的回合 MUST 进入 `cancelled`。`cancelled` MUST 是终态，MUST NOT 被任何后续结果、重试或重连恢复。已进入生成、已取到模型结果、已写入 `text_ready` 都不构成继续呈现的理由。

#### Scenario: 生成中取消

- **WHEN** 回合处于 `generating`，用户点击停止
- **THEN** 3 秒内该回合状态读到 `cancelled`，且之后到达的生成结果 MUST NOT 呈现

#### Scenario: 取消后结果迟到

- **WHEN** 回合已 `cancelled`，模型结果在数秒后返回
- **THEN** 结果被丢弃，`presented_at` 保持为空，状态仍为 `cancelled`

#### Scenario: 重复取消

- **WHEN** 同一 `turn_id` 被多次请求取消
- **THEN** 每次都返回 `cancelled`，不产生额外文案、额外记录或二次呈现

### Requirement: 控制版本 MUST 是回合失效的判据

回合 MUST 在创建时记录当时的控制版本，并在每次呈现前重新读取会话的当前控制版本。两者不一致时，回合 MUST 判定为失效并进入 `cancelled`，MUST NOT 呈现。服务端 MUST NOT 用接收时间、到达顺序或客户端声明推测哪个控制更新较新。

#### Scenario: 用户静音

- **WHEN** 回合生成期间用户切换为安静或仅文字
- **THEN** 控制版本推进，该回合在下一次呈现核对时进入 `cancelled`

#### Scenario: 版本一致

- **WHEN** 呈现前读到的控制版本与回合记录一致，且会话仍为 `active`
- **THEN** 允许呈现，并写入 `presented_at`

### Requirement: 回合 MUST 记录事实快照版本并在生成与呈现时使用同一版本

回合 MUST 记录首次取用的事实快照版本。生成使用该版本；呈现前 MUST 重新确认当前快照版本未变。版本变化时，事实型回合并 MUST 取消，MUST NOT 播放基于旧版本的表达。

#### Scenario: 生成期间发生更正

- **WHEN** 回合使用 `fact-v42` 生成，期间快照推进到 `fact-v43`（更正或撤回）
- **THEN** 回合进入 `cancelled`，用户看到的是最小更正说明或"这条信息还在核对"，不是旧结论

#### Scenario: 快照端点不可达

- **WHEN** 读取快照返回错误或超时
- **THEN** 回合进入 `degraded`，用户看到"暂时读不到本场信息，先不猜。"，MUST NOT 用缓存值继续生成

### Requirement: 回合 MUST NOT 保存回复原文

`app.companion_turns` MUST NOT 包含回复正文列或等价的长文本字段。允许保存的最小字段是回复类别、字数、摘要指纹、阻断原因与时间点。任何用于调试的中间文本 MUST NOT 落库。

#### Scenario: 回合完成

- **WHEN** 任一回合进入 `presented`
- **THEN** 该行有 `reply_class`、`reply_chars` 与 `reply_sha256`，且没有正文字段

#### Scenario: 投诉复核

- **WHEN** 需要确认"当时说的是不是这句"
- **THEN** 用客户端持有的文本与 `reply_sha256` 比对，不依赖服务端存储原文

### Requirement: 三个槽位之外的赛事信息 MUST NOT 进入回合

账本只登记 `match_stage`、`goal_event`、`match_end` 三个槽位。换人、伤停、红黄牌等事件在本版本 MUST NOT 进入生成输入，也 MUST NOT 由模型自行补充。用户问到范围外内容时，回答 MUST 收敛为可确认信息或说明暂不可答。

#### Scenario: 用户问换人

- **WHEN** 用户询问"刚才换的是谁"
- **THEN** 回答不给具体人名，改为说明当前可确认的比分与阶段，或提示可以稍后再看

#### Scenario: 模型自行补充事件

- **WHEN** 模型输出包含快照之外的球员或事件
- **THEN** 整条输出被丢弃并进入 `degraded`，记录 `blocked_reason=claim_outside_snapshot`

### Requirement: 迟到订阅 MUST 收到本回合已发生的事件

SSE 订阅建立后，服务端 MUST 按发布顺序补发本回合此前全部未过期事件；MUST NOT 只补最后一条而丢掉正文。补发与实时事件 MUST 以序号去重，同一事件 MUST NOT 重复出现。

#### Scenario: 合成先于订阅

- **WHEN** 回合在订阅建立前已完成 `reply.ready` 并发出 `audio.ready`
- **THEN** 迟到订阅先收到 `reply.ready` 的正文，再收到 `audio.ready`，不出现「没有及时整理好」

#### Scenario: 多段音频

- **WHEN** 一轮声音分成多段，订阅在中间段之后建立
- **THEN** 补发此前各段与正文，之后继续推后续段

### Requirement: 暂停生效时 MUST NOT 开始语音或主动表达回合

暂停 `voice` 时 MUST NOT 开始语音合成或播放；暂停 `proactive` 时 MUST NOT 主动发起回合。文字回合 MUST 继续可用，并 MUST 用最小说明告知声音暂不可用；MUST NOT 用暂停作为亲密、挽留或催促话术的理由。

#### Scenario: 暂停声音后提问

- **WHEN** 用户提问时声音已暂停
- **THEN** 返回文字回答与一句最小说明，不生成语音

#### Scenario: 暂停主动表达

- **WHEN** 主动表达已暂停
- **THEN** 不发起任何非用户触发的回合
