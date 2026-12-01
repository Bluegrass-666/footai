# Tasks

## 1. 配置键

- [x] 1.1 在 `.env.example` 增加 `OPERATOR_RETENTION_DRAFT_DAYS=30`、`OPERATOR_RETENTION_AUDIT_DAYS=90`、`OPERATOR_RETENTION_IDEMPOTENCY_DAYS=7`，注明单位、"缺省等于现有行为"、仅作用于 `app.operator_*`；验证：`pwsh scripts/check-defaults.ps1` 退出 0。

## 2. 脚本改造

- [x] 2.1 改写 `scripts/operator-retention.ps1`：从 `.env.local` 与进程环境读取三个键，缺省 30/90/7，非法值（非正整数）打印键名并以非零退出；输出实际生效的三个窗口；验证：不设变量运行，输出三条"缺省"说明且 dry-run 正常。
- [x] 2.2 显式取值验证：设 `OPERATOR_RETENTION_DRAFT_DAYS=14` 运行 dry-run，报告按 14 天计算并打印生效值；设 `OPERATOR_RETENTION_AUDIT_DAYS=abc` 运行，退出码非 0 且不执行删除。

## 3. 文档

- [x] 3.1 在 `56-…-施工设计.md` §6 补一句：R1/R2 的"不可调用"以读时过滤实现（`authorization_grants.expires_at`、召回路径），不依赖清理作业；验证：与 `consent.go` 查询条件一致。

## 4. 集成验证

- [x] 4.1 连续运行 `operator-retention.ps1`（dry-run，默认与自定义各一次）与 `check-defaults.ps1`，确认无删除、无错误；验证：两次 dry-run 输出差异只体现在窗口数值。

## Workflow follow-up

- 评审通过后归档本 change，并同步 `retention-policy` 主规格。
- 备份恢复演练与物理清理调度留给 58 号，不在本 change。
