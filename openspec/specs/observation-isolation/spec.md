# observation-isolation Specification

## Purpose

定义用户观察与公共比赛事实之间的不可跨越边界，使"我说进球了"只能影响本场交流，永远不能改变公开比分或其他用户看到的状态。

## Requirements

### Requirement: 用户观察 MUST 只属于本场

观察 MUST 关联会话与场次，MUST NOT 关联主体、MUST NOT 跨场保存；读取 MUST 仅限同一会话；共享显示下 MUST 拒绝提交与读取。

#### Scenario: 同一会话回看

- **WHEN** 用户在本场提交一条观察
- **THEN** 只有同一会话能读到它，内容原样返回

#### Scenario: 其它会话读取

- **WHEN** 会话 B 的凭据读取会话 A 的观察
- **THEN** 返回 404，不暴露会话 A 是否存在

### Requirement: 观察 MUST NOT 改变公共事实

提交观察前后，公共快照的状态、版本与比分 MUST 完全不变；观察原文 MUST NOT 出现在比赛列表、快照或任何公开接口中。

#### Scenario: 提交"进球了"

- **WHEN** 用户提交"进球了，主队进了"
- **THEN** 快照仍为原状态与原版本，比分不变；公开响应不含该文本

#### Scenario: 结束后提交

- **WHEN** 会话已结束
- **THEN** 提交观察返回 `409 session_ended`

### Requirement: 快照 MUST 只由已确认事实投影

快照 MUST 只从 `confirmed`/`corrected` 事件推导；任一 `pending`、`source_conflict`、`unavailable` 或 `retracted` MUST 使状态收缩为 `unknown` 且不返回比分。内部状态对外 MUST 投影为四值。

#### Scenario: 未确认事件

- **WHEN** 事件处于待确认、来源冲突或不可用
- **THEN** 快照状态为 `unknown`，`score_home/away` 为空

#### Scenario: 撤回进球

- **WHEN** 同一事件的最新版本为撤回
- **THEN** 该进球不计分，快照不给结论

#### Scenario: 更正

- **WHEN** 同一事件出现更高版本的更正
- **THEN** 只采用最新版本，旧版本不参与比分

### Requirement: 快照接口 MUST 只读

比赛与快照接口 MUST 只提供读取；任何写方法 MUST NOT 改变状态，服务 MUST NOT 暴露用户可写的比分入口。

#### Scenario: 写快照

- **WHEN** 客户端对快照路径发送 POST/PUT/DELETE
- **THEN** 请求被拒绝（404 或 405），随后读取的状态与版本不变
