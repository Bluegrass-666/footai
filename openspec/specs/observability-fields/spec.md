# observability-fields Specification

## Purpose
定义结构化日志的字段白名单、值禁区与请求号串联，使"不记录用户内容"从约定变成提交前可运行的检查，并让一次请求的错误体、日志与跨服务调用能被同一个 request_id 串起来。

## Requirements

### Requirement: 日志 MUST 只使用白名单键

所有结构化日志调用 MUST 只使用白名单内的键；新增键 MUST 在同一提交里更新白名单。检查脚本发现未登记键时 MUST 以非零退出码结束，并指出文件与键名。

#### Scenario: 未登记键被拒

- **WHEN** 某处日志使用白名单外的键
- **THEN** 检查脚本退出码为 1，并输出文件、行号与键名

#### Scenario: 已登记键通过

- **WHEN** 所有日志键都在白名单内
- **THEN** 检查脚本退出码为 0

### Requirement: 日志 MUST NOT 记录用户内容与凭据

日志 MUST NOT 记录正文、转写、音频、会话标识、授权头、令牌或其它凭据。值检查命中这些标识符时 MUST 失败；确需关联时 MUST 使用 request_id。

#### Scenario: 会话标识被拒

- **WHEN** 日志值参数是会话 ID
- **THEN** 检查脚本失败并指出该调用

#### Scenario: 中性字段允许

- **WHEN** 日志记录动作类别、结果码或耗时区间
- **THEN** 检查通过

### Requirement: request_id MUST 在请求、context、错误体与日志中一致

请求中间件 MUST 生成或沿用 `X-Request-Id`，并 MUST 写回请求头与 context。错误体与日志 MUST 使用同一个值；缺少该值时 MUST NOT 以空字符串对外表示。

#### Scenario: 无入站请求号

- **WHEN** 请求没有 `X-Request-Id`
- **THEN** 中间件生成一个，写回请求头、响应头与 context，错误体与日志使用同一个

#### Scenario: 有入站请求号

- **WHEN** 请求已带 `X-Request-Id`
- **THEN** 中间件沿用该值，不重新生成

### Requirement: 站内调用 MUST 转发 request_id 且外部供应商 MUST NOT 自动携带

网关、事实、陪看、导播、语音、TTS 与实时之间的 HTTP 调用 MUST 转发 `X-Request-Id`；调用外部模型或 ASR 供应商的请求 MUST NOT 由通用辅助自动携带该头。

#### Scenario: 站内转发

- **WHEN** 服务 A 在处理带 request_id 的请求时调用站内服务 B
- **THEN** B 收到同一个 `X-Request-Id`

#### Scenario: 外部不带

- **WHEN** 服务调用外部模型或 ASR 供应商
- **THEN** 请求不自动附带 `X-Request-Id`

### Requirement: 检查 MUST 可离线运行

检查脚本 MUST 不启动服务、不联网、不读取 `.env.local`，只读源码；运行前后工作区文件集合 MUST 不变。

#### Scenario: 离线只读

- **WHEN** 在干净工作区运行检查
- **THEN** 不监听端口、不修改文件，退出码只反映源码是否合规
