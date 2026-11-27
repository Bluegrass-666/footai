# Spec Delta

## Purpose

定义从账本回放快照的规则、版本与更正/撤回语义，使同一账本位置得到同一结果，旧影响不会在重连或缓存中复活。

## ADDED Requirements

### Requirement: 快照 MUST 可从账本回放重建

投影 MUST 只读取场次上下文、截至某位置的条目与 open 冲突簇；MUST NOT 读取用户偏好、角色文本、缓存随机值。同一输入 MUST 得到同一快照。

#### Scenario: 同位置重放

- **WHEN** 对同一 `ledger_position` 重放两次
- **THEN** 比分、阶段与完整性状态完全一致

### Requirement: 更正 MUST 替换、撤回 MUST 移除

更正 MUST 追加 `corrected` 条目并指向原确认，投影使用新载荷；撤回 MUST 追加 `retracted` 条目，原确认不再参与投影；原条目 MUST 保留。

#### Scenario: 更正分钟数

- **WHEN** 进球分钟从 63 更正为 64
- **THEN** 比分不变，事件时间更新，快照标 `corrected`

#### Scenario: 撤回进球

- **WHEN** 一粒已确认进球被撤回
- **THEN** 回放后比分回退，旧事件不再出现，快照标 `retracted`

### Requirement: 快照 MUST 带版本与完整性

每次投影 MUST 写新 `version` 与 `ledger_position`，`completeness` MUST 为 `confirmed/waiting/conflicted/corrected/retracted` 之一；旧版本 MUST NOT 覆盖新版本。

#### Scenario: 旧快照

- **WHEN** 客户端提交较旧版本读取
- **THEN** 返回最新版本，不按旧值覆盖

### Requirement: 冲突槽位 MUST 冻结

槽位存在 open 冲突簇时，回放 MUST 保持最后确认值，不产生新的确定性比分；冲突关闭后从当前账本位置重新投影。

#### Scenario: 冲突中撤回

- **WHEN** 冲突中的候选被撤回
- **THEN** 不产生比分变化，簇状态更新
