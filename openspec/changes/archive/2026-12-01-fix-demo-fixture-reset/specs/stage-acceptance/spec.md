# Spec Delta

## ADDED Requirements

### Requirement: 场景 MUST 自行重置其依赖的合成夹具

依赖固定合成场次的场景脚本 MUST 在启动服务前把该场次恢复到已知初始状态（赛程、账本、冲突与快照），MUST NOT 依赖上一次运行的残留。重置 MUST 只作用于本机开发数据：`APP_ENV` 已设置且不是 `local` 时 MUST 拒绝执行并退出非零。同一场景重复运行 MUST 得到相同结论。

#### Scenario: 残留已确认快照

- **WHEN** `demo-001` 的快照已被上一次运行改为 `confirmed`
- **THEN** 场景在启动服务前恢复为 `waiting`，本次检查正常通过

#### Scenario: 重复运行

- **WHEN** 连续运行同一场景两次
- **THEN** 两次结论一致，且都不依赖手工清理数据库

#### Scenario: 非本机环境

- **WHEN** `APP_ENV` 为 `staging` 或其它非 `local` 值
- **THEN** 重置被拒绝，脚本以非零退出，且不删除任何数据
