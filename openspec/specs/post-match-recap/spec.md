# post-match-recap Specification

## Purpose

定义赛后收束的触发、事实边界、长度与失败降级，使一次陪看有可带走或可放下的结尾，同时不把候选说成结论、不保存未获同意的正文。

## Requirements

### Requirement: 收束 MUST 由用户显式结束触发且每会话至多一次

收束 MUST 只在用户对本场发出结束意图、且会话仍处于 `active` 时生成。同一会话重复请求 MUST 返回同一份收束，MUST NOT 生成第二份；会话已到期、超时结算或无用户在场时 MUST NOT 生成收束。

#### Scenario: 重复请求

- **WHEN** 同一会话在短时间内连续请求两次收束
- **THEN** 返回同一份正文，不重复调用模型

#### Scenario: 超时结束

- **WHEN** 会话因空闲超时结算为 `ended/expired`
- **THEN** 不生成收束，用户下次进入看不到旧总结

### Requirement: 收束 MUST 只引用已确认事实且受长度约束

收束 MUST 只使用快照比分与有界 `recent_events` 中的已确认事件。待确认、冲突或撤回事件 MUST NOT 进入结论；无已确认事件时 MUST 说明「本场没有可确认的事件」。正文 MUST 不超过两句且总字数不超过 80；MUST NOT 重新计算比分或补充列表外细节。

#### Scenario: 有事件

- **WHEN** 本场有已确认比分与换人
- **THEN** 收束用不超过两句概括比分与换人，事实声明都落在快照内

#### Scenario: 有待确认

- **WHEN** 本场存在未决冲突
- **THEN** 收束不得把该事件说成结论，必要时说明还有信息在核对

#### Scenario: 无事件

- **WHEN** 本场没有任何已确认事件
- **THEN** 收束只说明本场没有可确认的事件，不编造

### Requirement: 收束正文 MUST NOT 持久化

收束正文 MUST NOT 写入账本、回合表、快照或任何长期存储；未保存时 MUST 随会话结束消失，MUST NOT 跨场引用。实现 MAY 在内存中短暂缓存以支持同会话幂等，缓存 MUST 在会话结束或超时后失效。

#### Scenario: 不保存

- **WHEN** 用户看完收束后不保存并离开
- **THEN** 再次进入本场或新会话时看不到该正文

#### Scenario: 进程重启

- **WHEN** companion 重启后同一会话再次请求收束
- **THEN** 允许重新生成，旧正文不作为既有记录返回

### Requirement: 保存 MUST 由用户明示且要求已验证身份

保存共同记录 MUST 由用户主动点击并在保存前说明「会出现在共同记录里、可删除」。游客会话 MUST 得到「游客本场不保存共同记录」的说明，MUST NOT 产生假成功或自动升级身份。保存 MUST 走既有共同记录接口，删除 MUST 立即停止引用。

#### Scenario: 游客保存

- **WHEN** 游客点击保存
- **THEN** 得到明确说明且不写入任何记录

#### Scenario: 已验证用户保存

- **WHEN** 已验证用户确认保存
- **THEN** 共同记录出现该句，可删除

### Requirement: 失败 MUST 降级为固定收束

模型不可用、超时或输出未通过门禁时，收束 MUST 降级为固定文案，至少包含当前比分与已确认事件数量；MUST NOT 输出越界事实、关系表达或假装生成成功。

#### Scenario: 模型超时

- **WHEN** 生成超过预定时间
- **THEN** 返回固定收束，状态可识别为降级

### Requirement: 共享显示与会话结束后 MUST NOT 出现收束

共享显示模式 MUST NOT 请求或展示收束；用户结束会话后 MUST NOT 再展示收束；删除本场后 MUST NOT 显示旧收束或共同记录引用。

#### Scenario: 共享显示

- **WHEN** 会话处于共享显示
- **THEN** 不出现收束与保存入口
