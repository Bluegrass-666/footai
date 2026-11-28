# Spec Delta

## MODIFIED Requirements

### Requirement: 许可 MUST 分项授予、可暂停、可撤回

每张许可卡 MUST 只对应一个对象、一个用途、一个范围与一个到期策略；到期 MUST 能由用户在界面上设置与修改。写入 MUST 携带 `operation_id` 与 `scope`；缺少 `scope` 的批量写入 MUST 被拒绝且不产生任何副作用。撤回 MUST 立即阻断未来使用；暂停 MUST 立即阻断使用但保留选择本身。用户未选择到期时 MUST 显示为需复核，系统 MUST NOT 替用户补默认期限。

#### Scenario: 分项保存

- **WHEN** 用户保存一项表达许可（如评论密度）
- **THEN** 只有该项出现在生效许可中，其余能力不变，返回内容含用途、范围与到期

#### Scenario: 无范围的批量写入

- **WHEN** 请求创建不带 `scope` 的许可卡
- **THEN** 返回 `400 bad_request`，不创建任何对象

#### Scenario: 重复提交

- **WHEN** 同一 `operation_id` 与同一请求体重复提交
- **THEN** 返回首次结果，生效许可数量不变

#### Scenario: 旧版本重放

- **WHEN** 用早于当前版本的许可更新重放一次写入
- **THEN** 返回 `409 version_conflict`，当前许可不变

#### Scenario: 用户设置到期

- **WHEN** 用户为某项许可选择"30 天"
- **THEN** 该卡写入具体到期时刻，界面显示到期日期，需复核提示消失

#### Scenario: 未设置到期

- **WHEN** 用户没有选择任何到期档位
- **THEN** 该卡保持无到期并显示为需复核，系统不得写入任何默认期限
