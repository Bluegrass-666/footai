# Tasks

## 1. 合同与事件

- [x] 1.1 `StageConfig` 增加 `degradation`（`D0`–`D3`），`info.version` 升次版本；验证：`check-contracts.ps1` 通过，`/version` 一致
- [x] 1.2 `events.md` 增 `asset.unavailable`（注明由 director 写结构化日志）；验证：事件四列检查通过，登记数 32
- [x] 1.3 `glossary.md` 登记「舞台降级 / `stage_degradation`」；验证：术语检查通过

## 2. 台账接入签发路径

- [x] 2.1 `stage/ledger.go`：装载 `packages/assets/ledger.json`，产出可用资产集合（未过期、未下架）；验证：单测覆盖过期与下架两条
- [x] 2.2 签发前用可用集合过滤目录：资产不可用即 `no_motion` 并记 `asset.unavailable`；验证：单测 + st16
- [x] 2.3 `check-assets.ps1` 增加"下架的资产不得被目录引用"规则；验证：故意下架一条被引用资产时脚本返回非零

## 3. 降级层级

- [x] 3.1 `stage.DegradeStage(visibility, lowMotion, assetsUsable, renderOK)` 纯函数，按设计 D2 的表派生 D0–D3；验证：表驱动单测覆盖全部组合
- [x] 3.2 `StageConfig` 返回 `degradation`；恢复时重读用户选择，不补播；验证：单测 + st18
- [x] 3.3 客户端按降级级别显示中性文案（D1/D2/D3 各一句），不含角色情绪；验证：文案快照断言

## 4. 场景与门禁

- [x] 4.1 `stage-scenario.ps1` 增 `st16..st20`；验证：逐个返回 0
- [x] 4.2 覆盖 st16（资产下架 → 动作不可用、舞台静态）、st17（资产过期 → 不可用且台账报错）、st18（低动态 → 降级且信息不减少）、st19（完全隐藏时可完成六项核心任务）、st20（渲染门报告存在且结论被采用）；验证：st16–st20 全绿
- [x] 4.3 `acceptance.ps1` 的 `ValidateSet` 增加 `CP5d`，接上场景脚本与台账校验；验证：`acceptance.ps1 -Stage CP5d` 返回 0
- [x] 4.4 写 `docs/acceptance/CP5-redteam-<日期>.md`：V1–V10 逐条映射到用例与判定方式；验证：十条都有归属，改写的两条注明原因
- [x] 4.5 写 `docs/acceptance/CP5-render-gate-<日期>.md`：首帧与帧时间实测（或"未测"并说明影响）；验证：报告存在且结论写明紧凑档是否只保留文字级表现
- [x] 4.6 回归：`-Stage CP5a`、`-Stage CP5b`、`-Stage CP5c` 仍全绿；验证：三份报告通过
- [x] 4.7 写 `docs/handover/CP5d.md`：用户结果、改动文件、命令与结果、未解决风险（含台账重载与渲染门）、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-stage-degradation-and-acceptance`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/stage-degradation/spec.md`。
- 归档提交命名示例：「素材没了，角色就退成一行字」。
- 本变更放行后，52 号四轮全部落地；渲染门与授权门仍是独立待决项。
