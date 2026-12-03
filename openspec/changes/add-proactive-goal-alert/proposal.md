# Proposal

## Why

MVP 第 4 条要求「少数节点按授权主动回应」。当前 `FEATURE_PROACTIVE_COMPANION=false`，director 只有模板级投递且仅管理端入队，companion 不主动发起；计划书因此只能写「本轮不做主动发起」。补一个受控的最小版本，可以让产品承诺完整，同时不引入话痨与依赖风险。

## What Changes

- 新增会话级授权 `allow_proactive`（默认 false，R1，随会话删除）；与部署开关 `FEATURE_PROACTIVE_COMPANION` 同时为真才生效。
- 只做「进球确认」一个节点；固定模板文案；同一事实只提醒一次，重连不补播。
- director 维护本场登记，按事实版本轮询（≤5s）触发；投递复用既有 `delivery` 的版本绑定、过期与取消。
- 硬配额：每场最多 2 条；间隔 ≥90 秒；用户说话/输入后 30 秒内不发。
- 抑制优先：安静、仅文字、低动态、结束、暂停、冲突/待确认、严格防剧透不可见、共享显示时不主动。
- 房间内一键关闭立即生效；文字 only，不触发声音与强动作。
- 契约 2.6.0（纯增量）；迁移 `0030` 加会话控制列。
- **不包含**：模型生成、其他事件节点、主动声音、跨场偏好、赛后推送。

## Capabilities

### New Capabilities

- `proactive-alert`: 双重开关、单一节点、模板文案、配额与冷却、抑制优先级、去重与急停。

### Modified Capabilities

- `eligibility`: 资格判定 MUST 把会话级授权作为受控输入；未授权时 MUST 输出 hold，不得产生投递。

## Impact

- **契约**：`packages/contracts/openapi/openapi.yaml` 的 controls 与投递字段；`info.version` 2.6.0。
- **数据**：迁移 `0030` 给会话控制增加 `allow_proactive` 布尔列（默认 false，R1）；不新增用户资料类别。
- **gateway**：`PATCH /controls` 校验并保存；会话读取返回。
- **director**：本场登记、事实版本轮询、配额、模板、投递与急停；复用既有 eligibility/delivery。
- **客户端**：进入页授权开关、房间内关闭、提醒展示。
- **不受影响**：companion 生成、事实域、voice/tts 声音路径、共享显示内容。
- **风险**：轮询与内存坐标在多实例下需粘性；配额跨重启依赖投递表去重。演示为单实例，风险可接受并在设计记录。
