# Spec Delta

## MODIFIED Requirements

### Requirement: 候选确认 MUST 无冲突才自动

字段完整、场次存在、来源为已登记 S3 的候选，在目标槽位没有有效确认且未配置运营名册时 MAY 自动确认；若已配置运营名册，候选 MUST 经草稿与独立复核才能确认，MUST NOT 自动确认。若与有效确认互斥 MUST NOT 确认，改为建立冲突簇。

#### Scenario: 第一粒进球

- **WHEN** 主队进球候选无冲突
- **THEN** 追加确认条目，快照出现 1:0 与 confirmed

#### Scenario: 重复进球

- **WHEN** 同一 `event_key` 的候选再次出现
- **THEN** 不重复计分，不产生第二条确认

#### Scenario: 运营模式下不自动确认

- **WHEN** 已配置运营名册，一条无冲突候选进入
- **THEN** 系统只记录候选，不追加确认，等待草稿与复核
