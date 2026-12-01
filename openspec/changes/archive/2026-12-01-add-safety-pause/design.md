# Design

## Context

运营面（54 号 OC1–OC5）已在 facts：名册、场次状态、草稿复核、幂等、审计。事实发布与快照投影可用。director 负责舞台与投递，companion 通过 `factsclient` 读取会话快照后生成回合；客户端轮询 `/v1/matches/{id}/snapshot`，没有实时事件总线。See proposal.md — Why。

## Goals / Non-Goals

**Goals:**

- 暂停在服务端决策点立即生效，且状态可读、可解释、可恢复。
- 三项开关独立；场次与全局范围取并集；恢复需要第二个人。
- 暂停不阻断事实治理，也不覆盖用户控制。

**Non-Goals:**

- 亚秒级推送。首轮以「决策时校正 + 客户端下一次轮询」为界。
- 跨服务的暂停命令调用（facts 不直接命令 director）。
- 新增用户资料、跨场记忆或人员绩效统计。

## Decisions

### 1. 暂停状态由 facts 持有

新增 `operator_safety_pause` 表，每行对应一次「某个作用域 + 某个开关」的暂停生命周期。理由是运营面、审计、幂等都在 facts，暂停属于运营责任域；director 与 companion 只读，不写。

替代方案：director 持有（运营命令跨服务写、审计分散）、双写（一致性成本高）。

### 2. 每个开关一行，作用域 + 目标唯一

行字段：`pause_id`、`scope`（match/global）、`match_id`（global 为空）、`target`（voice/action/proactive）、`status`（active/release_pending/released）、`reason_category`、`reason_text`（可空）、`reason_due_at`、`reason_ok`、`started_by`、`started_at`、`release_requested_by`、`release_confirmed_by`、`version`、`operation_key`。

部分唯一索引保证同一 `(scope, match_id, target)` 最多一条未解除记录；重复暂停返回既有记录（幂等），不新建。

### 3. 有效暂停 = 场次 ∪ 全局，版本用计数器

`effective(match, target) = exists active in (match, target) or (global, target)`。`safety_version` 用两张计数器（场次级与全局级）之和，任何暂停/解除都递增，保证单调且能让旧计划失效。读取接口返回 `safety_version`、三个布尔与作用域来源，不返回理由与人员。

### 4. 紧急暂停：先写 active，再补理由

创建时 `reason_text` 可空、`reason_ok=false`、`reason_due_at=now+30min`。补理由接口在 30 分钟内或之后都可写入，写入后 `reason_ok=true`。过期未补不自动解除；恢复确认时若 `reason_ok=false`，先要求补理由（409 `reason_required`）。

### 5. 恢复两步：申请 + 另一人确认

`release-requests` 由 `safety_observer` 发起，记录申请人并把状态改为 `release_pending`；`release-confirmations` 要求 `publish_reviewer` 且 `operator_id` 与申请人不同，确认后 `released` 并递增版本。同一人自确认返回 403。全局暂停的确认人必须具有全局授权。

### 6. 消费方同步读取，不建新总线

- companion：生成回合前读取 facts 安全状态；`voice` 暂停时只走文字，`proactive` 暂停时不主动发起。
- director：签发计划前读取；对应开关暂停时拒绝签发；已有未执行计划标记取消。
- 客户端：快照 `safety` 变化时停止对应播放并显示一句最小说明；暂停不推进事实版本，同步器必须在版本相同、`safety` 变化时也采用，否则要等下一次进球才停声音。
- 事件 `safety.paused` / `safety.resumed` 用于观测与后续总线，不作为首轮唯一传播手段。

#### 6.1 失效令的执行时机（2026-12-01 定）

没有推送通道，director 只能在被请求时看到暂停，因此明确三件事：

- **按对应开关判定**：动作入队、送达与舞台签发只看 `action`；`voice` 暂停不再连带停止舞台动作（三项独立）。此前 `safety.Action || safety.Voice` 的写法是过度收缩，本轮修正。
- **惰性取消**：已排队未送达的动作在「读取动作列表前」与「送达核对前」被取消，写 `reason_code='safety_paused'`。取消永久生效，解除后不补发、不复活。
- **读时写入的边界**：动作列表是唯一带副作用的读接口；每行只从 `queued` 转 `cancelled` 一次，重复读取不重复写，响应按取消后的状态返回。

#### 6.2 proactive 的可测性（2026-12-01 定）

companion 目前没有主动回合入口，`proactive` 暂停没有可测行为：它「不主动发起」是因为能力不存在，不是因为被护栏拦住。SP3 场景只验声音路径（策略降为 `text_only`、不产生语音），`proactive` 一律记入 `docs/acceptance/SP3` 的未证明项，等主动表达切片实现后再补场景。不得用「没有任何主动回合」充当护栏证据。

### 7. 快照字段是加法

facts 的场次快照与 gateway 的会话快照都增加 `safety` 块；旧客户端忽略未知字段，行为不变。字段不含候选、人员或理由。

### 8. 角色与全局范围

名册新增 `safety_observer`；`match_scope` 允许 `*` 表示全局。`*` 同时允许对任意场次执行场次暂停。全局暂停与全局恢复确认都要求 `*`。

## Risks / Trade-offs

- [暂停变成「事实也停了」的误解] → 规格明确暂停不阻断事实治理；场景验证暂停期间仍可发布。
- [客户端停止播放有时延] → 以轮询间隔为界，写入未通过项；实时推送另立项。
- [全局暂停被单场令牌滥用] → `*` 单独授权；全局操作单独审计。
- [恢复变成形式] → 申请人 ≠ 确认人；逾期未补理由不得确认。
- [暂停被用来施压用户] → 暂停只减少自动表达，不改变关系、话术与提醒；解除不恢复用户已关闭的能力。
- [快照体积增加] → 三个布尔与一个整数，可忽略。

## Migration Plan

1. `0024_safety_pause.sql`：新表 + 唯一索引 + 两张版本计数器；纯增量。
2. 部署后未配置名册：行为不变，运营入口 404。
3. 名册加入 `safety_observer` 与 `*` 后才可暂停。
4. 回退：解除所有暂停并移除角色即可；新字段对旧客户端无害，不执行反向 DDL。

## Open Questions

无。传播时延的边界已写入 Non-Goals 与规格；实时推送作为后续切片。
