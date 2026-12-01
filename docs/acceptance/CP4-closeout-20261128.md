# 阶段验收报告：CP4-closeout

- 生成时间：2026-11-28 18:50:24
- 阶段：CP4-closeout
- 工作区：football-companion
- 结果：通过 6 / 失败 0 / 未实现 0 / 未配置 0
- 结论：**通过**

## 检查结果

| 检查 | 结果 | 说明 |
| --- | --- | --- |
| 契约术语、事件与 OpenAPI | 通过 | 退出码 0 |
| 红线默认与占位值 | 通过 | 退出码 0 |
| 三处词汇一致（D1 七条） | 通过 | 三处齐全：10 条词 × 3 份 |
| 指标：relationship-metrics.ps1 | 通过 | 退出码 0 |
| 场景：relationship-scenario.ps1 -Case all | 通过 | 退出码 0 |
| 场景：memory-lifecycle-scenario.ps1 -Case all | 通过 | 退出码 0 |

## 执行命令

| 检查 | 命令 |
| --- | --- |
| 契约术语、事件与 OpenAPI | `pwsh scripts/check-contracts.ps1` |
| 红线默认与占位值 | `pwsh scripts/check-defaults.ps1` |
| 三处词汇一致（D1 七条） | `acceptance.ps1 内置检查` |
| 指标：relationship-metrics.ps1 | `pwsh scripts/relationship-metrics.ps1` |
| 场景：relationship-scenario.ps1 -Case all | `pwsh scripts/relationship-scenario.ps1 -Case all` |
| 场景：memory-lifecycle-scenario.ps1 -Case all | `pwsh scripts/memory-lifecycle-scenario.ps1 -Case all` |

## 原始输出摘要

### 契约术语、事件与 OpenAPI

```text
契约起点校验
工作区：football-companion

[PASS] OpenAPI 文件存在                     packages/contracts/openapi/openapi.yaml
[PASS] OpenAPI 声明 3.x                   openapi: 3.x
[PASS] info.version 存在                  契约版本号
[PASS] 契约版本 1.12.0                      info.version = 1.12.0
[PASS] 防剧透档位字段已登记                       spoiler_mode: strict | balanced | fast
[PASS] 三个健康端点路径                         /healthz / /readyz / /version
[PASS] 统一错误结构 Error                     components.schemas.Error
[PASS] 业务路径已登记                          32 组路径
[PASS] 私人资料头 X-Watch-Session            header parameter
[PASS] 幂等键 Idempotency-Key              header parameter
[PASS] 关键错误码已登记                         18/18
[PASS] 身份开关已登记                          features.feature_stable_identity / feature_identity_recovery
[PASS] 关系能力开关已登记                        features.feature_relationship_memory
[PASS] 账本与赛程字段已登记                       5/5
[PASS] 事件清单文件存在                         packages/contracts/events/events.md
[PASS] 二十九个事件齐全                         29/29
[PASS] 每个事件含用户后果与附带状态                   四列齐全
[PASS] 术语表文件存在                          packages/contracts/domain/glossary.md
[PASS] 27 条契约术语齐全                       27/27
[PASS] 每条术语含"不是什么"                      四列齐全
[PASS] 关系术语主名正确                         关系状态（关系阶段仅作别名）

结果：通过 21 / 失败 0
```

### 红线默认与占位值

```text
S0 红线静态扫描
工作区: D:\workspace\football-companion
扫描文件: 633 个（其中配置文件 2 个）

[WARN] docs/acceptance/VP3-20261128.md:25  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径
[WARN] docs/handover/CP1.md:4  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径
[WARN] docs/handover/CP2.md:4  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径
[WARN] docs/handover/F5.md:9  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径
[WARN] openspec/changes/archive/2026-11-26-d2-d4-session-identity-observation/design.md:5  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径
[WARN] openspec/changes/archive/2026-11-26-d5-d7-contract-projection-release/design.md:5  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径
[WARN] openspec/changes/archive/2026-11-26-f1-f5-fact-ledger-conflict/design.md:7  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径
[WARN] openspec/changes/archive/2026-11-26-i1-i5-schedule-source-governance/design.md:7  PERSONAL_PATH  出现个人绝对路径；交接与验收材料应改用相对路径

结果: 阻断 0 / 警告 8
```

### 指标：relationship-metrics.ps1

```text
指标报告已写入：D:\workspace\football-companion\docs\acceptance\relationship-metrics-20261128.md
```

### 场景：relationship-scenario.ps1 -Case all

```text
[PASS] rs1 关系开关关闭时 /v1/consents 不可达
[PASS] rs1 关系开关关闭时 /v1/relationship-state 不可达
[PASS] rs1 开关关闭时本场仍可用
[PASS] rs6 连看 5 场、0 次保存后仍为 initial
[PASS] rs8 共用设备新会话从初始开始且不读旧资料
[PASS] rs1 访客没有许可时状态为 initial
[PASS] rs1 访客保存偏好仍被拒为 identity_required
[PASS] rs1 无许可保存受保护对象返回 CONSENT_REQUIRED
[PASS] rs1 被拒后本场功能不受影响
[PASS] rs1 无许可时状态为 initial 且能力集为空
[PASS] rs2 保存许可返回 201 与说明版本
[PASS] rs2 状态变为 calibrated 且能力集恰为一项
[PASS] rs2 有许可后可以保存对应对象
[PASS] rs4 同键重放不产生第二张卡
[PASS] rs2 缺少范围的批量写入被拒
[PASS] rs5 旧版本写入返回 version_conflict
[PASS] rs7 高频修改以最新一次为准
[PASS] rs11 观赛许可创建成功
[PASS] rs11 观赛偏好可保存
[PASS] rs11 内容形状不对被拒为 422
[PASS] rs11 缺少 team_id 的主队偏好被拒为 422
[PASS] rs11 状态进入 shared_watching
[PASS] rs12 撤回观赛许可后退回 calibrated
[PASS] rs3 撤回后能力集不再包含该项
[PASS] rs3 撤回后再次写入被拒
[PASS] rs3 许可到期后写入返回 CONSENT_EXPIRED
[PASS] rs3 全部撤回后状态回到 initial 且能力集为空
[PASS] rs3 撤回许可不删除已保存的对象
[PASS] rs10 切到共享显示
[PASS] rs10 共享显示下读取许可被拒
[PASS] rs10 共享显示下读取状态被拒
[PASS] rs9 客户端文案不含状态名与等级词

结果：通过 32 / 失败 0
```

### 场景：memory-lifecycle-scenario.ps1 -Case all

```text
[PASS] ml1 关系开关关闭时召回入口不可达
[PASS] ml1 没有保存过时召回为空
[PASS] ml1 空召回也带版本
[PASS] ml1 访客召回为空且不引导身份
[PASS] ml2 保存表达偏好成功
[PASS] ml2 有效对象被召回
[PASS] ml2 召回带来源说明与用途
[PASS] ml2 未设置到期时标记需复核
[PASS] ml9 召回结果不含比分或事实字段
[PASS] ml9 召回类别都在允许集合内
[PASS] ml3 暂停对象成功
[PASS] ml3 暂停后不再被召回
[PASS] ml3 指定被暂停项时给出 MEMORY_PAUSED
[PASS] ml3 暂停时发出 memory.paused
[PASS] ml3 memory.paused 不携带对象内容
[PASS] ml5 恢复对象成功
[PASS] ml5 恢复后重新可召回
[PASS] ml4 删除对象成功
[PASS] ml4 删除后不再被召回
[PASS] ml4 召回版本推进（companion 据此丢弃旧生成）
[PASS] ml7 已删除对象的迟到写入被拒
[PASS] ml10 保存第二项对象
[PASS] ml10 到期前可召回
[PASS] ml10 到期后不再召回
[PASS] ml10 状态能力集同步减少
[PASS] ml6 删除处理期间返回 DELETE_IN_PROGRESS
[PASS] ml6 删除结束后恢复按资格召回
[PASS] ml8 结束本场成功
[PASS] ml8 结束后召回为空

结果：通过 29 / 失败 0
```

## 未验证项

无。

> 报告只证明所列检查在执行时点成立；不证明用户价值、生产可靠性或未列出的语境。
