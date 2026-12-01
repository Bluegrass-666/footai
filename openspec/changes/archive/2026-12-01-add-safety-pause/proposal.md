# Proposal

## Why

54 号要求「高风险先收缩」，但当前运营面只有发布、更正、撤回，没有暂停自动呈现的入口。出现来源冲突、错误发布、安全风险或人员不足时，团队只能停服务或改配置，用户仍可能收到自动声音、动作与主动表达。事实可以等待，自动呈现必须先停——这是用户控制优先于运营配置的第一步。

## What Changes

- 新增角色 `safety_observer`；名册的 `match_scope` 允许 `*` 表示全局授权。
- 新增暂停状态：声音、动作、主动表达三项独立开关，可按场次或全局暂停，激活后立即生效。
- 紧急暂停允许「先收缩、后补理由」：理由必须在 30 分钟内补齐；逾期保持暂停并标记为待处理，不会自动解除。
- 恢复必须由另一名具备 `publish_reviewer` 的操作者确认；发起恢复的人不能自己确认。
- 暂停只阻断自动呈现与主动表达，不阻断事实发布、更正与撤回；用户安静、仅文字、严格保护与结束仍高于任何运营状态。
- facts 暴露当前安全状态：会话快照增加 `safety` 块（三项开关、版本、来源），director 与 companion 在签发和执行前核对。
- 新增事件 `safety.paused` / `safety.resumed`；已签发未执行的呈现计划在暂停后 MUST 被取消或过期。
- 客户端在轮询到暂停后停止当前播放；实时推送不在本轮，收敛时延以轮询间隔为界（写入未证明项）。
- OpenAPI 升 1.18.0，新增暂停、补理由、恢复申请与确认路径，仅 local 注册。
- **BREAKING**（仅本机运营面）：名册新增角色白名单；旧名册若含未登记角色会拒绝启动。

## Capabilities

### New Capabilities

- `safety-pause`: 三项独立暂停开关、场次/全局范围、紧急暂停与补理由时限、双人恢复、有效暂停的解析与传播。

### Modified Capabilities

- `presentation-plan`: 暂停生效时 MUST NOT 签发新计划；已签发未执行的计划 MUST 取消或过期。
- `companion-turn`: 暂停生效时 MUST NOT 开始新的语音或主动表达回合；文字回合不受影响。
- `delivery-action`: 暂停生效时未送达的自动动作 MUST 取消，且不补发。
- `session-snapshot`: 会话快照 MUST 暴露当前安全开关与版本，供客户端停止播放。

## Impact

- `services/facts`：新增迁移 `0024`、暂停存储与路由、名册角色、审计；快照组装加入 `safety`。
- `services/director`：签发计划前读取 facts 安全状态；暂停时取消未执行计划。
- `services/companion`：生成回合前读取安全状态；暂停时只允许文字。
- `apps/companion_client`：读取快照 `safety`，暂停时停止播放并显示最小说明。
- `packages/contracts`：OpenAPI 1.18.0、事件清单、术语表。
- `scripts/`：`operator-pause.ps1`、`operator-resume.ps1`、SP 场景与 `acceptance -Stage SP1..SP3`。
- 不新增用户资料类别；暂停状态属于运营责任域，审计按 R4 保留。
