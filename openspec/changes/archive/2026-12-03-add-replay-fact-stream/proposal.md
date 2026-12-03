# Proposal

## Why

最终形态要求「接入比赛的事实时间流」，让观众追问场上发生了什么时得到基于已确认事实的回答。当前只有静态赛程 fixture 刷新（不发网络请求）和手工账本条目，比赛事件无法按时间进入账本；读侧虽已能按 `confirmed_slots` 回答，但缺少把事件流水灌入的那一段，也没有用户可主动查看的事件线。先用可复现的合成回放证明整条管线，真实供应商后续只替换适配器实现。

## What Changes

- 新增合成来源 `demo-replay`（`synthetic=true`、`tier=S3`、`state=active`）与回放驱动：按比赛分钟推进，复用 `store.ApplyCandidates` 的候选、自动确认、冲突簇与 `correct`/`retract` 语义，`operation_id` 保证幂等。
- 新增只读端点 `GET /v1/matches/{id}/timeline`：返回公共事件线（已确认/已更正/已撤回）与待确认槽位名；不返回候选载荷、来源细节或账本条目。
- 契约 `info.version` 2.1.0 → 2.2.0（纯增量，向后兼容）。
- 修改 `fact-visibility`：允许时间线读取，同时维持「不暴露候选、不建实时推送、共享显示只见公开事实」。
- 修改 `source-registry`：澄清合成 S3 回放来源可驱动动态候选，真实 S2 及以上来源在供应商准入前仍 MUST NOT 写入动态候选。
- **不包含**：客户端事件时间线 UI、真实赛事供应商接入、卡牌/换人等新增槽位、会话级防剧透过滤。

## Capabilities

### New Capabilities

- `fact-stream-ingestion`: 合成事实流的来源登记、回放脚本格式、按时推进与幂等写入；只产出候选，确认与投影沿用既有账本规则。
- `fact-timeline`: 面向用户的只读事件时间线，按账本位置分页返回已确认、已更正、已撤回事件与待确认槽位，复用既有投影结果。

### Modified Capabilities

- `fact-visibility`: 新增时间线读取边界——只含公共事实与待确认槽位名；MUST NOT 返回候选载荷、来源细节或账本条目；MUST NOT 因时间线引入实时推送。
- `source-registry`: 解决现有「来源登记为 S2 或以上时不得写入动态候选」与合成 S3 回放来源的现实冲突：本轮允许 `synthetic=true` 的回放来源驱动动态候选，真实来源的准入限制保持不变。

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml` 新增 timeline 路径与 schema，`info.version` 升至 2.2.0；`packages/contracts/README.md` 版本表同步。
- **facts 服务**：新增 `services/facts/cmd/replay-stream`、`services/facts/internal/replay`、只读 `services/facts/internal/store/timeline.go`，并在 `cmd/facts/main.go` 注册路由；写入路径与槽位集合不变。
- **数据**：新增迁移 `0027_replay_source.sql`，仅插入来源登记行；不改表结构、不新增数据表、不新增用户数据类别。
- **脚本与评测**：新增 `scripts/replay-stream.ps1` 与合成回放用例；只使用合成数据。
- **不受影响**：`services/companion`、`director`、`voice`、`tts`、`gateway`、`realtime`、`privacy`、`apps/companion_client`；`FEATURE_*` 默认值；既有端点语义。
- **风险**：`source-registry` 现有场景与 `fact-ledger` 的 S3 自动确认规则存在文字冲突，本变更以 delta 明确边界；若产品要求「先候选、人工复核」，需另改确认口径并停止本方案。
