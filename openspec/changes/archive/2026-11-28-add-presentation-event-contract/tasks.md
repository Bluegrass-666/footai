# Tasks

## 1. 合同与事件

- [x] 1.1 `packages/contracts/openapi/openapi.yaml`：`POST …/stage/actions` 响应改为返回完整计划（保留 `decision` 字段兼容）；新增 `GET …/stage/presentations`、`POST …/stage/presentations/{pid}/cancel`、`POST …/stage/presentations/{pid}/receipt` 与 `PresentationPlan` / `PresentationReceipt` schema；验证：`check-contracts.ps1` 通过并列出三条新路径
- [x] 1.2 `info.version` 升次版本并同步 `buildinfo.ContractVersion`；验证：契约检查通过
- [x] 1.3 `events.md` 增 `presentation.plan` 与 `presentation.cancel`（注明本轮由拉取与本地状态落实）；验证：事件四列检查通过，登记数 31
- [x] 1.4 `glossary.md` 登记「表演计划 / `presentation_plan`」「呈现资格 / `presentation_eligibility`」；验证：术语检查通过

## 2. 计划签发与取消

- [x] 2.1 `stage/plan.go`：`Plan` 结构与签发（`presentation_id`、控制/事实版本、状态、动作、强度、`expires_at`、回退）；验证：单测断言字段齐全且时效为正
- [x] 2.2 `Runtime` 扩展：每会话保存当前计划，签发即作废旧计划；取消写入 `cancelled` 集合并永久生效；验证：单测覆盖"签发覆盖旧计划""取消后不可复活"
- [x] 2.3 服务端签发前跑一次 `CheckEligibility`；不通过不签发并按原因返回；验证：单测覆盖八项各自失败

## 3. 端侧核对与乱序收敛

- [x] 3.1 `stage.CheckEligibility(plan, now, ctx)` 纯函数，八项逐条可测；验证：表驱动单测，缺一项即失败
- [x] 3.2 客户端 `submitPlan`：取到计划后本地核对、超时效或版本落后返回 `ignored_stale`、不播放；验证：Flutter 单测覆盖三种失败
- [x] 3.3 `cancelPresentation`：本地立即停，再上报取消；验证：单测断言调用后不再播放同一计划
- [x] 3.4 回执上报：`applied/cancelled/degraded/failed/ignored_stale`，只带计划标识与版本；验证：单测断言回执体字段白名单

## 4. 场景与门禁

- [x] 4.1 `stage-scenario.ps1` 增 `st11..st15`；验证：逐个返回 0
- [x] 4.2 覆盖 st11（旧计划晚到 → `ignored_stale` 且不播放）、st12（取消先到、计划后到 → 保持取消）、st13（同一计划重复抵达 → 只执行一次）、st14（事实版本变化 → 计划失效）、st15（端侧资产未就绪 → 回退静态且不阻塞控制）；验证：st11–st15 全绿
- [x] 4.3 `acceptance.ps1` 的 `ValidateSet` 增加 `CP5c`；验证：`acceptance.ps1 -Stage CP5c` 返回 0
- [x] 4.4 回归：`-Stage CP5a`、`-Stage CP5b`、`-Stage CP4c` 仍全绿；验证：三份报告通过
- [x] 4.5 写 `docs/handover/CP5c.md`：用户结果、改动文件、命令与结果、未解决风险（含回族不可查询）、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-presentation-event-contract`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/presentation-plan|stage-state/spec.md`。
- 归档提交命名示例：「晚到的动作不会再补演」。
- CP5d（台账、降级与验收）依赖本变更放行后开始。
