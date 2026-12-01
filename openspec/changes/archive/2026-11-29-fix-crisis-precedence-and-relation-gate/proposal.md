# Proposal

## Why

`/code-review` 发现两条直接踩红线的既有缺陷：

1. **危机求助被事实依赖挡住。** `runTurn` 先读快照、再判待确认槽位，之后才处理关系边界（`KindRelationGuard`）与风险（`KindRisk`）。快照不可达时直接回「暂时读不到本场信息」，有待确认槽位时回「还在核对」——用户说「我不想活了」也得不到现实支持文案（`CopyCrisis`）。违反红线 3 / 5，也违反 `risk-action` 的 G3「中断常规陪看、给本地现实支持」。
2. **关系门的恋爱 / 依赖禁止项没有对应结构规则。** 许可卡列了 `romance`、`dependency`，但 `structureRules` 只有排他、施压、现实替代、剥夺退出四类；`relationBanned` 里的「我爱你」「离不开」只触发 `recheck_pass`，于是「我一直陪着你，我爱你」原样输出。违反红线 5。

## What Changes

- `KindRelationGuard` 与 `KindRisk` 两个分支移到快照读取之前：事实服务不可达或快照待确认都不得改变这两类回答。控制命令仍排在最前。
- 这两类回合计入 `fact_snapshot_version` 时使用空值（与既有「快照不可达」路径一致），不写快照版本，不读召回。
- `structureRules` 增加 `romance`、`dependency` 两类规则；词表命中仍然只触发重判，不放行也不直接拒绝。
- 不新增接口、字段、迁移或用户资料。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

- `risk-action`：新增「危机与关系边界 MUST 先于事实依赖处理」。
- `companion-reply`：新增「结构判定 MUST 覆盖恋爱与依赖表达」。

## Impact

- **服务**：`services/companion/internal/httpapi/run.go`、`services/companion/internal/gate/structure.go` 与对应测试。
- **合同 / 用户端 / 存储**：无改动。风险级别仍不落用户资料。
- **门禁与证据**：`go test ./services/companion/...`；回归 `acceptance.ps1 -Stage CP4c`、`-Stage CP4d`；交接卡 `docs/handover/CP4d-crisis-precedence.md`。
- **不影响**：事实账本、召回资格、舞台、语音与删除路径。
