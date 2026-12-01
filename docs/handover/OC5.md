# OC5 交接：运营导播台最小发布链

- 日期：2026-11-30
- 变更：`openspec/changes/add-operator-console`
- 门禁：`pwsh scripts/acceptance.ps1 -Stage OC5` → 16 项通过、0 失败（报告：`docs/acceptance/OC5-20261130.md`）

## 已交付

| 阶段 | 交付 | 证据 |
|---|---|---|
| OC1 | 迁移 0023、运营名册、OpenAPI 1.17.0、术语、示例名册、README | `acceptance -Stage OC1`；空库/已有库迁移 |
| OC2 | 逐操作鉴权、场次四态、旧管理令牌收口、拒绝审计、运行手册 | `acceptance -Stage OC2`；并发转换 1×200 + 1×409 |
| OC3 | 草稿/提交/复核/发布、五条门槛、发布投影、操作脚本 | `acceptance -Stage OC3`；五条门槛反例 |
| OC4 | 幂等记录（7 天）、同键不同内容 409、重复发布与旧修订 | `acceptance -Stage OC4`；数据库窗口测试 |
| OC5 | 更正/撤回、审计查询、保留清理、三个场景 | `acceptance -Stage OC5` |

## 已运行

- `go vet ./services/facts/...`、`go test ./services/facts/...`（含 `FACTS_TEST_DSN` 的幂等窗口测试）。
- 47 的 fixture 模式场景：`scenario-goal-confirmation`、`scenario-score-conflict` 在本轮改动后仍通过；其余两条见下。
- 运营模式 11 个场景全部通过。
- 保留清理脚本 dry-run 与 `-Apply` 均验证。

## 未运行 / 未证实

- 二人复核：单一本地环境无法产生真实第二名操作者，未做代码强制。
- 已排队语音/动作是否失效：facts 只发 `fact.retracted`，跨服务失效令留给 director 切片。
- 真实运营人员在压力下的行为、界面可用性、交接面板、支持工单：均未实现。
- 名册模式下的 47 全量场景未逐条重跑；只验证了冲突裁决端点改用运营令牌。

## 回退

1. 移除 `OPERATOR_ROSTER_FILE` 并重启 facts → 回到 fixture 模式，运营入口 404。
2. 0023 为纯增量，不执行反向 DDL；已发布事实保留。
3. 若需完全回退代码，按变更文件清单反向撤销；账本与快照不受影响。

## 待决

- `ledger-apply` 以“环境变量是否存在”判断运营模式，未校验名册内容；建议改为复用名册加载器。
- 迁移 0023 的唯一索引未处理历史重复更正；如需在已有库长期保留该约束，先做数据核验。

## 审查后修复（2026-11-30）

- `fact-conflicts` 两个端点按簇所属场次校验 `match_scope`，越界返回 403 `out_of_scope`。
- 幂等回放移到鉴权之后，并绑定操作者：伪造/过期 token 不再能回放首次结果。
- `reason_category` 在入口校验枚举，非法值返回 400 而不是 503。
- 更正/撤回先鉴权再读取事实条目，未认证请求不能再探测 entry 是否存在。
