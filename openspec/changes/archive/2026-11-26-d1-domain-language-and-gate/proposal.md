# Proposal

## Why

45 号章要求身份、会话、比赛事实、用户观察与用户资料使用同一套词，但同一对象在不同材料里存在多个名字（「共同瞬间」/「共同记录」/`memory_item`），而"词是否一致、高风险开关是否默认关闭"此前只能靠人工核对，没有可重复的门禁。D1 把语言与验收入口固定下来，后续 D2–D7 才能在一致的词汇与证据机制上继续。

## What Changes

- 增补七条契约术语：身份主体、访客主体、观看会话、设备环境、授权、删除请求、共同记录；「共同瞬间」降为别名，`memory_item` 改为 `shared_record`。
- 三处词汇同批更新：产品文档附录A、工作区 `CONTEXT.md`、`packages/contracts/domain/glossary.md`。
- 契约检查从 16 条术语扩展到 22 条，缺任一条即失败。
- 高风险 `FEATURE_*` 从 6 项扩展到 8 项（新增 `FEATURE_STABLE_IDENTITY`、`FEATURE_IDENTITY_RECOVERY`），全部默认 `false`，并在 `.env.example` 显式登记。
- 新增 `scripts/acceptance.ps1 -Stage D1..D7`：汇总阶段检查、生成含执行命令与未验证项的验收报告；场景脚本缺失判"未实现"，不静默跳过。
- 新增 D1 验收报告与交接记录；反向演练证明门禁会拦（缺术语、开关为 true、未配置产品文档根）。
- 不新增业务表、不改变接口或用户可见行为，不修改 45 号正文。

## Capabilities

### New Capabilities

- `domain-glossary`: 契约级术语登记与三处词汇一致性，规定新增术语的门槛、同批更新要求与一致性检查的失败条件。
- `stage-acceptance`: 按 D 阶段运行门禁、生成可追溯验收证据，并区分通过、失败、未实现、未配置四种结果。
- `safe-defaults`: 高风险能力开关默认关闭、显式登记，并以红线扫描阻断真实密钥、外部地址与本机变量入库。

### Modified Capabilities

- 无。现有项目尚无已归档的 capability spec，本次不修改任何既有需求。

## Impact

- 工作区：`scripts/check-contracts.ps1`、`scripts/check-defaults.ps1`、`.env.example`、`packages/contracts/domain/glossary.md`、`CONTEXT.md`、`docs/acceptance/`、`docs/handover/`、`research/decisions/`。
- 产品文档：`8.附录/附录A-领域术语与统一语言.md` 增补术语；`5.AI Coding工程实践/45-领域模型、身份与匿名会话-施工设计.md` 为流程来源，本次不修改其内容。
- 运行时接口、数据库、外部依赖：无变化。
- 用户可观察行为：无变化；本次只影响工程契约与证据链。
