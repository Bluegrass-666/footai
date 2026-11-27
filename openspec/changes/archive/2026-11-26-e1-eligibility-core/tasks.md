# Tasks

> 状态说明：只做判定层（E1）。不建投递、不建实时连接、不产出表达内容。

## 0. 规划与决策

- [x] 0.1 写 `48-实时观察与直播延迟协调-施工设计.md`
- [x] 0.2 决定控制面：档位进 `PATCH /controls`，不新增端点
- [x] 0.3 决定引擎归属：`director/internal/eligibility` 纯函数包
- [x] 0.4 定义术语：`spoiler_mode`、`eligibility`、`decision_record`（附录A、`CONTEXT.md`、`glossary.md` 三处同步）

## 1. 契约与迁移

- [x] 1.1 契约升 `1.3.0`：`controls` 请求体新增 `spoiler_mode` 枚举，响应回显档位与控制版本
- [x] 1.2 迁移 `0012`：`watch_sessions` 增 `spoiler_mode`（NOT NULL，默认 `strict`，CHECK 三档）；新建 `decision_record`
- [x] 1.3 `decision_record` 字段：事实版本、控制版本、档位、窗口来源、判定结果、原因码、过期时刻；不含观察原文
- [x] 1.4 `check-contracts.ps1` 覆盖新字段；`check-defaults.ps1` 确认默认值仍是 `strict`
- [x] 1.5 验证迁移在空库与已有库均可重复执行

## 2. 资格引擎（纯函数）

- [x] 2.1 新增 `services/director/internal/eligibility`：`Decision` 枚举 `deliver`/`hold`/`silent`/`replace`/`cancel`/`need_user_confirmation`
- [x] 2.2 实现 48 §8.2 七条规则与原因码；未确认、冲突、撤回一律不出 `deliver`
- [x] 2.3 实现四段窗口与四类时效预算，阈值走配置，缺省用保守默认
- [x] 2.4 缺任一必需输入（事实版本、控制版本）时输出 `hold` 并记录缺失项
- [x] 2.5 表驱动单测覆盖每条规则与每个原因码，跑 `go test`

## 3. 宿主接线

- [x] 3.1 `director` 从 `GET /v1/matches/{id}/snapshot` 与 `GET /v1/watch-sessions/{id}` 取输入，组装判定输入
- [x] 3.2 判定后写 `decision_record`；写入失败时判定结果作废，不静默吞掉
- [x] 3.3 会话已结束、已删除或静音时，判定只输出 `cancel`，且不写待交付动作
- [x] 3.4 记录写入包含事实版本与控制版本，供事后复查

## 4. 脚本与门禁

- [x] 4.1 `scripts/eligibility-scenario.ps1` 跑 V1–V12 中除 V7 的十一个情境，逐条输出结论
- [x] 4.2 `scripts/acceptance.ps1` 增加 `E1` 阶段并纳入场景映射
- [x] 4.3 生成 `docs/acceptance/E1-YYYYMMDD.md`，逐条列出情境、期望、实际
- [x] 4.4 反向演练：断言严格保护下关键事件不会被判定为 `deliver`

## 5. 交接与放行

- [x] 5.1 写 `docs/handover/E1.md`，写明未做项：V7、投递与取消链、会话级快照接口、`fast` 入口
- [x] 5.2 在交接中写明 `fast` 档在接口层可达、界面不暴露，属于刻意
- [x] 5.3 打标签 `e1-eligibility`（单一提交，按 D1–D6 与 I1–I5 先例）
- [ ] 5.4 放行结论：技术门禁通过后由产品负责人签字，未签字不得称已交付
