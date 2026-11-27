# Proposal

## Why

46 章只交付了静态赛程，系统仍没有任何公开比分与事件的来源。47 章要建立一条可解释的最小闭环：候选能记录、互斥能等待、确认能生成版本化快照、更正与撤回能让旧影响消失。没有它，角色只能读演示快照或猜测，用户看到的比分无法解释。

## What Changes

- 新增迁移 `0011`：只追加的 `fact_ledger_entries`、`conflict_clusters`、`conflict_members`；`match_snapshots` 增 `ledger_position`、`completeness`、`note`。
- 新增事实槽位：`match_stage`、`goal_event`、`match_end`；比分不设写入槽位，由确认进球回放得出。
- 新增合成候选 fixture（`demo-events` / `demo-events-alt`）、候选校验、幂等追加、无冲突自动确认。
- 新增冲突簇与等待：互斥候选不选边；本地 `ledger-resolve.ps1` 走管理端点做 accept/reject/wait，写审计。
- 新增更正/撤回与从零回放：快照可重建，旧版本不能覆盖新版本。
- OpenAPI 升 1.2.0：补 46 的赛程字段与账本快照字段；事件补 `fact.candidate/confirmed/corrected/retracted/conflict`。
- 用户端：进入页与房间页显示比分与完整性状态；不做实时推送。
- 不实现：真实来源、导演台、检查点、通知、角色编排、用户资料。

## Capabilities

### New Capabilities

- `fact-ledger`: 只追加条目、事实槽位、候选校验、确认与幂等。
- `fact-conflict`: 冲突簇、默认等待、本地裁决与审计。
- `fact-projection`: 从零回放、快照版本、更正与撤回。
- `fact-visibility`: 用户端比分与完整性状态；不暴露候选或账本。

### Modified Capabilities

- 无。

## Impact

- 工作区：`services/facts/internal/ledger`、store、迁移 `0011`、fixture、脚本、客户端、`packages/contracts`。
- 数据：三张新表与快照增列；候选全部合成，不含真实用户内容。
- 运行时：管理端点仅 local；`LEDGER_ADMIN_TOKEN` 本机占位；无外部网络。
- 用户可见：确认比分、等待/冲突、已更正、已撤回四种状态。
