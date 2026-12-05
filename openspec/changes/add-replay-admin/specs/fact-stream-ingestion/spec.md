# Spec Delta

## ADDED Requirements

### Requirement: 回放 MUST 只能经受控入口启动且脚本路径由服务端解析

回放 MUST 只能由服务端的管理入口启动。启动请求 MUST 只提供 `match_id` 与可选的
`speed`、`dry_run`；服务端 MUST 自行把 `match_id` 解析到仓库内的固定脚本路径，
MUST NOT 接受调用方提供的路径、命令、环境变量或任意文件。

解析到的脚本 MUST 仍然通过既有的槽位与动作白名单校验；校验失败 MUST 拒绝启动，
MUST NOT 写入任何账本条目。

#### Scenario: 调用方尝试指定路径

- **WHEN** 启动请求在 `match_id` 之外携带路径字段
- **THEN** 该字段被忽略或以 `422` 拒绝
- **AND** 服务端只读取白名单解析出的脚本

#### Scenario: 白名单内场次

- **WHEN** `match_id` 对应仓库内已登记的脚本
- **THEN** 回放按脚本推进，候选仍走既有确认规则
- **AND** 确认、冲突、更正与撤回语义不变
