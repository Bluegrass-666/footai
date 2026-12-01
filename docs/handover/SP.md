# SP 交接：安全暂停

- 日期：2026-12-01
- 变更：`openspec/changes/add-safety-pause`
- 门禁：`pwsh scripts/acceptance.ps1 -Stage SP3 -ProductDocsRoot product/docs` → 11 通过、0 失败、0 未实现、0 未配置（报告：`docs/acceptance/SP3-20261201.md`）

## 已交付

| 阶段 | 交付 | 证据 |
|---|---|---|
| SP1 | 迁移 0024（暂停表、两个版本计数器）、名册 `safety_observer` 与 `*` 全局范围、OpenAPI 1.18.0、`safety.paused/resumed` 事件、acceptance SP1–SP3 骨架 | `acceptance -Stage SP1`；`check-contracts.ps1` |
| SP2 | 暂停存储与路由、补理由、两步恢复、公开只读 `/safety`、`operator-pause/resume` 脚本、范围与恢复场景 | `acceptance -Stage SP2`；scope / release 场景 |
| SP3 | companion 暂停时只走文字、director 拒绝签发并取消排队动作、客户端停声、gateway 快照透传、六个场景 | `acceptance -Stage SP3`；详见下表 |

SP3 场景与断言项数：

| 场景 | 断言 |
|---|---|
| `scenario-pause-scope.ps1` | 场次与全局并集、只停指定开关 |
| `scenario-pause-release.ps1` | 同一人不能自确认、逾期未补理由不能确认 |
| `scenario-pause-companion.ps1` | 暂停前 `voice_optional` 且有 `audio.ready`；暂停后 `text_only`、有 `reply.ready`、无 `audio.ready`（9 项） |
| `scenario-pause-stage.ps1` | 拒绝入队与签发、列表读时取消、解除不复活、声音暂停不影响动作（10 项） |
| `scenario-pause-session.ps1` | 会话快照带 `safety` 与版本、事实版本不变（10 项） |
| `scenario-pause-facts-still-work.ps1` | 暂停期间发布、更正、撤回仍可用 |

## 已运行

- `acceptance -Stage SP1`、`SP2`、`SP3`（均需 `-ProductDocsRoot product/docs`），全部通过。
- `acceptance -Stage OC5`（2026-12-01）16 项通过、0 失败，最小发布链未被暂停改动破坏。
- `go build` / `go vet` / `go test ./services/director/...` 通过。
- 客户端：`flutter analyze` 无问题；`flutter test` 189 项通过（含安全暂停 6 项）。
- `scripts/drill-safety-reverse.ps1`（2026-12-01）：六条反向演练，13 项断言全部通过。
- 场景运行环境：Docker 中的 PostgreSQL 16、Redis 7.4 容器，fixture 场次，本机 18180/18280/18380 段临时端口。

## 反向演练（2026-12-01）

| 演练 | 断言 | 结果 |
|---|---|---|
| 越范围暂停无效 | 名册只授权场次 A，对 B 发起返回 403 `out_of_scope`，B 的 `/safety` 仍全 false | 通过 |
| 同一人不能确认恢复 | 同时具备 `safety_observer` 与 `publish_reviewer` 的同一令牌自确认返回 403；另一名复核人确认 200 | 通过 |
| 逾期不自动解除 | `reason_due_at` 改到过去后安全状态仍为暂停；确认返回 409 `reason_required` | 通过 |
| 解除不覆盖用户安静 | 会话 `quiet=true`、`text_only=true`，解除后两列不变，三项开关回 false | 通过 |
| 暂停不产生用户资料字段 | 两张暂停表无 session/user/observation/device 列；`user_observations` 计数不变 | 通过 |
| 无模式 404 | 未配置名册启动 facts，运营暂停入口返回 404 | 通过 |

## 未运行 / 未证实

- **proactive 暂停无可测行为**：companion 没有主动回合入口，「不主动发起」是因为能力不存在，不是因为护栏生效（design §6.2）。等主动表达切片再补场景，不得把现状当证据。
- **回合建立后再暂停的合成复查**（`services/companion/internal/httpapi/run.go:346`）未做确定性覆盖：桩生成太快，无法稳定在合成前插入暂停。
- **已签发未执行的舞台计划**依赖 2 秒级 TTL 过期，没有显式取消通道，也没有场景断言「签发后被暂停」的时序。
- **实时推送**不在本轮：暂停收敛以客户端轮询间隔（5 秒）为界，最长可见延迟未在真实网络测量。
- **真实第二名操作者**：双人恢复在本地用两个令牌模拟，未验证真人交接与压力下的配合。
- 4.3 与 4.4 已在 2026-12-01 完成：反向演练 13 项通过；SP3 门禁重跑 11 项通过（报告时间 13:12），变更任务全部勾选，等待归档。

## 回退

1. 解除全部暂停并移除名册中的 `safety_observer`（或移除 `OPERATOR_ROSTER_FILE`）后重启 facts：行为回到未配置状态，运营入口 404。
2. 0024 为纯增量，不执行反向 DDL；旧客户端忽略快照里的 `safety` 字段。
3. 客户端回退：去掉 `voiceAllowed` 上的安全条件即可恢复原行为，快照字段保留不影响。

## 待决

- 主动表达切片落地后，补 `proactive` 暂停的真实场景。
- 评估是否需要事件总线替代同步读取，以缩短暂停可见延迟。
- 舞台计划的显式取消：当前只靠过期，是否需要在暂停时主动作废仍待定。
