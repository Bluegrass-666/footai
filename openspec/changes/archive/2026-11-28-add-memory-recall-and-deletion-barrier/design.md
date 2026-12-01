# Design

## Context

见 `proposal.md` 的 Why。设计受以下现状约束：

- CP4a 已交付许可卡（`authorization_grants` + `state`/`purpose_version`）、派生状态（`internal/relationship`）与 `FEATURE_RELATIONSHIP_MEMORY` 开关；召回路径当时刻意没做。
- 可召回对象只有两类现成资料：`app.preferences`（含 `expires_at`、`state=active/paused/deleted`）与 `app.shared_records`（1–280 字、仅本人可见、删除写墓碑）。
- 删除屏障由 `app.privacy_tombstones` + `app.privacy_requests`（`requested → barrier_applied → completed`）承担；`services/privacy` 目前只支持 `scope=session`。
- 生成侧在 `services/companion`：`plan` 决定输出意图，`gate` 五道门，`llm` 只产出结构化结果。companion 目前只通过 `gatewayclient` 读会话与改控制，**没有任何召回输入**。
- 已有先例：`playback.changed` 由 director 写结构化日志、不走实时推送（CP3 的决定）；`memory.paused` 沿用同一手法。
- 开关语义：`FEATURE_RELATIONSHIP_MEMORY=false` 时 CP4a 的四条路由不注册（404），召回入口沿用同一条规则。

## Goals / Non-Goals

**Goals:**

- 召回路径存在且可被断言：什么能进上下文、什么不能，都有确定性证据。
- 删除与暂停对召回**当场**生效，并在在途生成上再复核一次。
- 用户能看到"为什么提起"，并能当场关掉。

**Non-Goals:**

- 不做表达许可卡与媒介一致性（CP4c）。
- 不做风险动作表、修复协议与红队全量（CP4d）。
- 不做跨会话主动召回、赛后回顾、提醒。
- 不新建表、不新增资料类别、不引入向量检索。

## Decisions

### D1 召回入口在 gateway，companion 通过 HTTP 拉取

新增 `GET /v1/recall-context?task=<hint>`（需要 `X-Watch-Session`），由 companion 在建立回合时调用。

- 备选：companion 直连数据库查询。否——删除屏障、暂停状态与主体归属都在 gateway 一侧，companion 直连等于复制一套判定，且会把资料表的读权限扩散出去。
- 备选：由客户端把"可用的记忆"传给 companion。否——客户端输出不可信，等于让用户端决定服务记住什么。
- 代价：多一次网络往返；gateway 不可达时 companion 必须按无记忆作答（不是报错），这条写进降级规则。

### D2 资格判定拆成"对象侧"与"任务侧"，任务侧用确定性映射

`internal/recall` 接收两类输入：对象侧事实（kind、state、expires_at、tombstone 是否存在）与 companion 传入的 `task` hint（`fact_lookup` / `preference_use` / `general`）。对象侧三项（有效、未到期、无屏障）与任务侧一项（kind → task 的映射表）都是纯函数，可表驱动单测。

- 备选：让模型判断"这次该不该提"。否——资格是硬门，判定必须可复现（CLAUDE.md §9 判定分工）。
- 代价：映射表是静态的，宁缺勿滥；未映射的 kind 一律不召回。

### D3 `recall_version` 是聚合值，复核靠重新拉取而不是推送

`recall_version` 取"该主体所有可召回对象的最大版本 + 删除屏障计数"的十进制字符串。companion 在**生成前**拉一次召回，在**呈现前**再拉一次并比较版本；不一致即丢弃召回内容、按无记忆作答。

- 备选：订阅事件。否——实时通道属 55 号，本轮没有推送能力。
- 备选：比对时间戳。否——时钟不可靠，且用户操作与删除在同一秒内完成时无法区分。
- 代价：每回合两次召回调用；本地单实例可接受，并在 design 明确"召回调用超时 = 无记忆"。

### D4 删除处理中：召回整体关闭

召回前先查 `app.privacy_requests`：同一会话存在 `state <> 'completed'` 的请求时，直接返回 `DELETE_IN_PROGRESS`，不返回任何对象。

- 备选：只过滤被删对象、返回其余对象。否——删除期间"其余对象仍可用"会让用户看到服务在删除过程中还在引用别的东西，且难以解释范围。
- 代价：删除处理中用户会感到"突然什么都记不得了"，这是预期行为，界面须说明"正在删除，期间不引用任何已保存内容"。

### D5 `memory.paused` 由 gateway 写结构化日志

在 `PATCH /v1/preferences/{id}`（state 变化）与 `POST /v1/consents`（state=paused/revoked）成功时写一条 `memory.paused` 结构化日志，字段沿用 `playback.changed` 的写法；`events.md` 注明发射方为 gateway、非实时推送。

- 备选：从 `events.md` 与 `check-contracts.ps1` 同时删除该事件。否——暂停是用户可见动作，保留事件语义便于后续接实时通道。
- 代价：日志事件不会到达客户端；本轮用户端的即时反馈依赖接口响应，而不是事件。

### D6 派生补对象存在性

`RelationshipState` 的查询改为"生效许可 + 对应对象仍 active 且未到期"；对象不存在时该项不计入。派生函数签名不变（仍只吃 `Card`），由 store 层在组装 `Card.Active` 时把对象存在性并入。

- 备选：把对象存在性塞进 `Card` 的第二个布尔。否——`Active` 的定义就是"此刻可用"，再加一个字段会让派生出现两种"不活跃"。

### D7 客户端只做两件事：说明来源、给关闭入口

角色引用保存过的内容时，`ask_panel` 在正文下方显示一行"这条来自你上次保存的〈项目名〉"，带"关掉这项"按钮；`profile_page` 的对象行补"暂停/恢复"。两者都调用既有接口，不新增客户端本地状态。

## Risks / Trade-offs

- **召回把 companion 与 gateway 绑得更紧** → 召回超时或 5xx 一律按无记忆作答，降级路径与 CP2 完全一致；场景 ml1 在 gateway 关闭时跑一遍。
- **任务映射表太小导致"什么都不提"** → 这是预期；未映射即不召回，宁可少说。
- **两次拉取造成版本抖动** → 版本只增不减；同回合内重复拉取结果一致；用 ml3 的在途用例固定断言。
- **删除处理中整体关闭召回被误解为故障** → 界面文案固定为"正在删除，期间不引用任何已保存内容"。
- **`memory.paused` 只进日志** → 在交接卡写明"客户端反馈以接口响应为准"，避免后续误以为已推送。

## Migration Plan

1. 合同先行：`openapi.yaml` 增路径与 schema、升次版本；`events.md` 补发射方说明；`check-contracts.ps1` 同步。
2. 不加表；如确需索引，`0020_memory_recall.sql` 只创建索引。
3. gateway 召回路径先上线，开关仍为 `false`（对外不可见）；companion 接入在开关关闭时不调用。
4. 客户端入口随开关出现。
5. 回滚：开关置回 `false` 即恢复 CP4a 状态；无 DDL 需要回滚。

## Open Questions

- `kind → task` 映射表的具体条数与命名，可在实现时按现有 6 类对象确定；不影响合同字段。
- 是否需要在资料页额外列出"当前可被召回的对象清单"，属于呈现决策，不影响本次接口与断言。
