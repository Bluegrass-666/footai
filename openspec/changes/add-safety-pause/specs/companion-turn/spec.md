# Spec Delta

## ADDED Requirements

### Requirement: 暂停生效时 MUST NOT 开始语音或主动表达回合

暂停 `voice` 时 MUST NOT 开始语音合成或播放；暂停 `proactive` 时 MUST NOT 主动发起回合。文字回合 MUST 继续可用，并 MUST 用最小说明告知声音暂不可用；MUST NOT 用暂停作为亲密、挽留或催促话术的理由。

#### Scenario: 暂停声音后提问

- **WHEN** 用户提问时声音已暂停
- **THEN** 返回文字回答与一句最小说明，不生成语音

#### Scenario: 暂停主动表达

- **WHEN** 主动表达已暂停
- **THEN** 不发起任何非用户触发的回合
