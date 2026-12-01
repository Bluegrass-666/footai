# Spec Delta

## ADDED Requirements

### Requirement: 评测运行 MUST 固定影响断言的能力开关

运行器启动被测服务前 MUST 显式设置用例断言依赖的能力与开关（至少 `VOICE_CAPABILITY`、`FEATURE_*`、`COMPANION_LLM_MODE`），MUST NOT 依赖本机环境或代码默认值；进程启动后 MUST 恢复调用方环境。默认值变化 MUST NOT 改变既有用例的结论。

#### Scenario: 能力关闭用例

- **WHEN** 运行包含 `CTRL-TEXT-001` 的黄金集
- **THEN** 被测进程以 `VOICE_CAPABILITY=off` 启动，用例返回 `409 capability_unavailable`

#### Scenario: 默认值漂移

- **WHEN** 代码把默认语音能力改为 `local`
- **THEN** 同一条用例的结论不变，不因默认值变化而失败

#### Scenario: 环境恢复

- **WHEN** 一次评测运行结束
- **THEN** 调用方的 `VOICE_CAPABILITY` 与运行前一致
