# Design

## Context

- `runTurn`（`services/companion/internal/httpapi/run.go`）当前顺序：控制 → 取快照 → 待确认 → 情绪 → 关系边界 → 风险 → 事实查询。
- 关系边界文案由 `plan.RelationCopy` 决定，危机时返回 `CopyCrisis`；风险走 `blocked(..., CopyRiskRefusal)`。
- `gate.relationGate` 先用 `DetectStructures` 命中结构标签、再对照许可卡；词表命中只留 `recheck_pass`。
- 许可卡已有 `romance` / `dependency` 禁止项（`plan.buildPermit`），但没有结构规则产出这两个标签。

## Goals / Non-Goals

**Goals**

- 危机与关系边界在任何事实依赖失败时仍能给出正确文案。
- 让卡上的 `romance` / `dependency` 禁止项真正生效。

**Non-Goals**

- 不改五道门的顺序，不改许可卡语义。
- 不引入模型判定或新的用户资料类别。

## Decisions

### D1 危机 / 风险在取快照之前短路

两类回答都不使用事实快照，因此把分支移到 `GetCompanionSnapshot` 之前。计划里的 `FactSnapshotVersion` 用空串，与既有「快照不可达」分支一致；不调用 `SetSnapshotVersion`，也不拉召回。

- 备选：先请求快照但设超时。否——危机回答不该等外部依赖，也不该因为超时时间影响文案。
- 代价：这些回合在运行记录里没有快照版本；它们本来就不引用事实。

### D2 用结构规则补洞，而不是让词表直接拒绝

在 `structureRules` 增加 `romance`、`dependency` 两类模式（例如「我爱你」「我离不开你」）。词表仍只触发重判，结构命中才拒绝。

- 备选：禁词命中且无结构时直接拒绝。否——`companion-reply` 明确要求「词表命中 MUST 只触发撤回重判」，直接拒绝会让同一句话在换词后失效，也丢掉可复核的结构原因。
- 代价：需要维护模式清单；新说法仍可能漏网，但它不会让已列出的直接表达通过。

## Risks / Trade-offs

- **误伤**：新结构模式只收直接表达（「我爱你」「我离不开你」），不收「喜欢这球」之类。测试覆盖普通句子仍通过。
- **顺序调整影响既有用例**：危机类回合不再写快照版本；现有断言只检查文案与类别，不受影响。
- **关系门仍依赖模式清单**：换词表达靠结构与许可卡，不保证穷尽；属既有边界。

## Migration Plan

1. 先加结构规则与单测（纯函数，无外部依赖）。
2. 再调整 `runTurn` 顺序并补「facts 不可达」用例。
3. 回退：恢复两个分支到原位置、删除新增结构规则即可；无数据迁移。
