# Tasks

## 1. 危机与关系边界先于事实依赖

- [x] 1.1 `run.go`：把 `KindRelationGuard` 与 `KindRisk` 两个分支移到 `GetCompanionSnapshot` 之前，计划使用空快照版本，不写快照版本、不拉召回；验证：新增单测（facts 不可达 + 危机 → `relation_guard` 与 `CopyCrisis`；facts 不可达 + 风险 → `risk` 拒绝）
- [x] 1.2 控制命令仍排在最前；验证：既有控制用例与单测
- [x] 1.3 有待确认槽位时危机仍优先；验证：单测（fake snapshot 带 pending 槽位）

## 2. 关系结构覆盖恋爱与依赖

- [x] 2.1 `gate/structure.go`：新增 `romance`、`dependency` 结构标签与直接表达式；词表仍只触发重判；验证：`structure_test.go` 表驱动
- [x] 2.2 `gate_test.go`：断言「我爱你」→ `relation_romance`、「我离不开你」→ `relation_dependency`，普通句子仍通过；验证：`go test ./services/companion/internal/gate/...`
- [x] 2.3 记录阻断原因与备注，便于红队复核；验证：断言 `Outcome.Reason` / `Note`

## 3. 门禁与证据

- [x] 3.1 `go build ./services/companion/...`、`go vet`、`go test` 全通过
- [x] 3.2 回归：`acceptance.ps1 -Stage CP4c`、`-Stage CP4d` 仍通过
- [x] 3.3 写 `docs/handover/CP4d-crisis-precedence.md`：用户结果、改动文件、命令与结果、未解决风险、回退方法

## Workflow follow-up

- 归档前跑 `openspec validate fix-crisis-precedence-and-relation-gate`，再用 `/opsx:archive` 并入主规格。
