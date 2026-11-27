# Proposal

## Why

48 号的前提是：同一场比赛的"直播"不是一个统一时刻，资料到达时间不等于用户已经看到。现在系统里事实已经能确认与更正（F1–F5），会话已经有控制、隔离与快照（D2–D7），但两者之间没有任何一层回答"这句话现在能不能说"。缺了这层，后续任何表达都只能按资料到达时间直接送达，等于把"资料先到"当成"用户已看到"。

这个变更只补这一层判定，不建投递，也不建实时连接。

## What Changes

- 新增 `eligibility` capability：三档防剧透、四段延迟窗口、七条决策规则、不可变决策记录，以及"未知即不主动表达"。
- 防剧透档位（`strict` / `balanced` / `fast`，默认 `strict`）作为会话控制属性，走已有的 `PATCH /v1/watch-sessions/{id}/controls`，复用 `control_version`，不新增写入端点。
- 契约升到 1.3.0：`controls` 请求体新增 `spoiler_mode`，响应回显生效档位与版本。
- 新增迁移 `0012`：会话表新增档位列；新增 `decision_record` 表，记录每次判定的不可变摘要。
- 新增本机管理端点 `POST /v1/admin/eligibility/evaluate`（`APP_ENV=local` + `X-Admin-Token`），用于场景验收与事后复查；不面向用户。
- 新增 `scripts/eligibility-*.ps1` 与 `acceptance.ps1` 的 E 阶段门禁，用 fixture 表达跑 V1–V12 中不依赖实时连接的用例。

不在本次范围：WebSocket 或任何持久连接、`delivery_action` 投递表与取消链、重连跳号恢复、客户端展示、companion 与 director 的真实表达内容。V7（重连跳号）留给下一批。

## Capabilities

### New Capabilities

- `eligibility`: 延迟资格决策。定义判定输入、四段窗口、七条规则、输出动作集合与不可变决策记录；规定"未确认、冲突或已撤回一律不表达"和"未知即 hold"。

### Modified Capabilities

- `session-lifecycle`: 新增防剧透档位作为会话属性。默认 `strict`，切换必须带 `expected_version`，切回更保守档位时尚未交付的关键表达一律失效。
- `api-contract`: 契约 1.3.0。`controls` 请求体接受 `spoiler_mode`，声明合法值与默认值；旧客户端不传该字段时行为不变。

## Impact

- 代码：`services/director/internal/eligibility`（纯函数包，可脱离数据库与网络单测）、`services/director/cmd/director`（宿主：订阅事实版本与会话控制，落决策记录）、`services/gateway` 的 controls 处理、迁移 `0012`。
- 契约：`packages/contracts/openapi/openapi.yaml` 由 1.2.0 升到 1.3.0。
- 脚本与验收：新增 `scripts/eligibility-*.ps1`，`scripts/acceptance.ps1` 增加 `E1` 阶段，`docs/handover/E1.md`。
- 不受影响：`facts` 账本与 F1–F5 行为、公共比分投影、`realtime` 的"只转发"边界、`companion` 现有空壳行为、客户端。
