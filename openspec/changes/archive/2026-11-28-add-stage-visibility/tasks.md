# Tasks

## 1. 合同先行

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 新增 `GET /v1/watch-sessions/{id}/stage` 与 `PATCH /v1/watch-sessions/{id}/stage`，定义 `StageConfig` schema（`visibility`、`version`、`degraded_reason`、`derived_from_session`）；验证：`pwsh scripts/check-contracts.ps1` 通过并列出两条路径
- [x] 1.2 `info.version` 升次版本并同步 `buildinfo.ContractVersion`；验证：契约检查通过，`/version` 一致
- [x] 1.3 `packages/contracts/events/events.md` 的 `stage.degraded` 补发射方说明（director 写结构化日志）；验证：事件四列检查仍通过
- [x] 1.4 `packages/contracts/domain/glossary.md` 登记「舞台可见性 / `stage_visibility`」「占位资产 / `placeholder_asset`」；验证：术语检查通过

## 2. 数据库

- [x] 2.1 新增 `infrastructure/database/migrations/0022_stage.sql`：`app.stage_config`（`session_id` 主键、`visibility`、`version`、`degraded_reason`、`updated_at`），`visibility` 带 CHECK 三档；验证：`\d app.stage_config` 显示结构与约束
- [x] 2.2 迁移只加表、不改既有表；验证：迁移脚本内无 `ALTER TABLE app.watch_sessions`

## 3. director：舞台读写与收敛

- [x] 3.1 新增 `services/director/internal/stage/config.go`：三档常量、默认 `static`、派生规则（会话 `ended`/`deleted` → `closed`；`display_mode=shared` → `hidden`）为纯函数；验证：表驱动单测覆盖四种派生
- [x] 3.2 新增 `services/director/internal/store` 的舞台读写（按 `expected_version` 校验）；验证：单测覆盖正常更新与版本冲突
- [x] 3.3 注册两条路由：读取派生态，写入返回新版本；共享显示与会话结束时读取返回 403 / 派生态；验证：`stage-scenario.ps1` st1–st5
- [x] 3.4 舞台降级时写一条 `stage.degraded` 结构化日志（只含原因类别与版本）；验证：场景运行后日志出现该事件且不含会话标识以外的内容

## 4. 客户端：占位组件

- [x] 4.1 新增 `apps/companion_client/lib/stage/stage_models.dart`：`StageVisibility` 枚举与 `StageConfig` 模型；验证：`flutter analyze` 通过
- [x] 4.2 新增 `apps/companion_client/lib/stage/stage_controller.dart`：`configureStage` / `hideStage` / `disposeSession`，返回 `applied/ignored_stale/cancelled/degraded/failed`；切换时本地先生效再上报；验证：单元测试覆盖"版本落后返回 ignored_stale""组件异常返回 degraded"
- [x] 4.3 新增 `apps/companion_client/lib/stage/stage_placeholder.dart`：`static` 与 `compact` 两种呈现（本轮视觉相同，文案说明更丰富表现后续版本出现）；验证：`flutter analyze` 通过
- [x] 4.4 在 `main.dart` 房间页接入组件与三档切换；共享显示时强制 `hidden` 且不展示切换入口；验证：手动走查 + st4
- [x] 4.5 断网或上报失败时保持更保守的本地状态，不弹错误；验证：st2

## 5. 场景与门禁

- [x] 5.1 新增 `scripts/stage-scenario.ps1`，实现 `-Case st1..st5`；验证：逐个返回 0
- [x] 5.2 覆盖 st1（首次进入为 static）、st2（隐藏后 200ms 内无角色组件，断网时同样成立）、st3（隐藏状态下事实与文字可用）、st4（共享显示 → hidden 且读取被拒）、st5（结束本场 → closed 且新计划被拒）；验证：st1–st5 全绿
- [x] 5.3 在 `scripts/acceptance.ps1` 的 `ValidateSet` 增加 `CP5a` 并接上场景脚本；验证：`acceptance.ps1 -Stage CP5a` 返回 0
- [x] 5.4 文案快照断言：界面不出现"我会想你""别把我关掉"一类表述；验证：st3 附带的文案检查通过

## 6. 联调与证据

- [x] 6.1 回归既有阶段：`-Stage CP3`、`-Stage CP4a`、`-Stage CP4d` 仍全绿；验证：三份报告通过
- [x] 6.2 写 `docs/handover/CP5a.md`：用户结果、改动文件、命令与结果、未解决风险、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-stage-visibility`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/stage-visibility/spec.md`。
- 归档提交命名示例：「角色在不在屏幕上，用户说了算」。
- CP5b（状态与动作目录）依赖本变更放行后开始。
