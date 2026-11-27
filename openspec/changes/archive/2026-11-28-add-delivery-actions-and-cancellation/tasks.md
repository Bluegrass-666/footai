# Tasks

## 1. 契约与数据

- [x] 1.1 新增 `infrastructure/database/migrations/0018_delivery_actions.sql`（表、两个索引、字段注释、版本登记），验证方式：空库与已有库各迁移一次成功，`\d app.delivery_actions` 含终态 CHECK 且无观察文本列
- [x] 1.2 `packages/contracts/openapi/openapi.yaml` 升到 1.7.0，登记 `GET /v1/watch-sessions/{id}/deliveries`、`POST /v1/watch-sessions/{id}/deliveries`、`GET /v1/watch-sessions/{id}/snapshot` 与 `DeliveryAction`/`SessionSnapshot` schema，验证方式：`check-contracts.ps1` 通过
- [x] 1.3 `packages/contracts/events/events.md` 增 `delivery.queued`/`delivery.delivered`/`delivery.cancelled` 并补 `delivery` 事件域，验证方式：三处词汇一致与事件四列齐全检查通过
- [x] 1.4 `packages/contracts/domain/glossary.md` 增「投递动作」「会话快照」两条，验证方式：`acceptance.ps1` 基线的术语检查通过

## 2. 投递入队与列表（DA1）

- [x] 2.1 实现 `services/director/internal/delivery/store.go`：入队、按会话列表、终态收敛，验证方式：数据库用例覆盖入队字段完整性与列表只返回本会话
- [x] 2.2 入队 MUST 与判定记录同事务，验证方式：单测用回滚分支断言判定写入失败时动作不入库
- [x] 2.3 非 `deliver` 判定 MUST NOT 入队，验证方式：表驱动单测覆盖 5 种非 deliver 决策均返回 4xx 或空结果
- [x] 2.4 注册 `POST /v1/watch-sessions/{id}/deliveries` 与 `GET /v1/watch-sessions/{id}/deliveries`，验证方式：handler 测试覆盖缺令牌 404、未知会话、空列表
- [x] 2.5 列表字段白名单，验证方式：单测断言响应 JSON 不含 `payload`/`source_id`/`observation` 等字段

## 3. 取消链与清扫（DA2）

- [x] 3.1 送达前二次核对控制版本与事实版本，验证方式：单测覆盖"排队中静音""排队中事实推进"两条，终态分别为 `cancelled` 与 `replaced`
- [x] 3.2 显式取消端点 `POST /v1/watch-sessions/{id}/deliveries/{action_id}/cancel`，幂等，验证方式：连续两次取消返回相同终态且库里只有一行
- [x] 3.3 结束本场与删除请求 MUST 让队列即时失效，验证方式：脚本结束会话后读取列表为空
- [x] 3.4 过期清扫循环，验证方式：单测断言只影响 `expires_at < now()` 的 `queued` 行
- [x] 3.5 原因码收敛，验证方式：每条终态都有非空 `reason_code`，单测逐类断言

## 4. 会话快照（DA3）

- [x] 4.1 `services/gateway` 新增 `GET /v1/watch-sessions/{id}/snapshot`，组合会话档位、控制与 facts 公开投影，验证方式：handler 测试覆盖 confirmed 与 waiting 两种来源
- [x] 4.2 未知比分不填充，验证方式：单测断言 waiting/conflicted 时比分字段为 null 且状态枚举正确
- [x] 4.3 facts 不可达时降级，验证方式：单测覆盖超时与 5xx，断言返回 `unavailable` 且不返回上一次比分
- [x] 4.4 会话结束返回终态，验证方式：单测断言 `ended` 状态且投递策略为空

## 5. 门禁、脚本与证据

- [x] 5.1 新建 `scripts/delivery-scenario.ps1 -Case da1|da2|da3`，验证方式：每个用例一个退出码，失败打印断言差异
- [x] 5.2 `scripts/acceptance.ps1` 增 `DA1`/`DA2`/`DA3` 阶段，验证方式：三阶段各生成 `docs/acceptance/DA{n}-<YYYYMMDD>.md`
- [x] 5.3 写 `docs/handover/DA1.md`、`DA2.md`、`DA3.md`，区分已证实、待验证、未做与负责人待决，验证方式：四个分区都存在

## 6. 集成检查

- [x] 6.1 反向演练四条：结束后读取为空、静音使排队动作取消、更正使旧动作 replaced、过期不补发，验证方式：四条各有命令与结论，任一失败不进放行评审
- [x] 6.2 与 50 号问答链路并存检查：同一会话先问答再投递，验证方式：脚本断言互不影响，问答的取消不被投递清扫误伤

## Workflow follow-up

- 归档前确认 `openspec validate --strict` 通过，并把 `delivery-action`、`session-snapshot` 同步进主规格。
- 实时主题、信封与重连恢复属 55 号，归档后另开提案。
