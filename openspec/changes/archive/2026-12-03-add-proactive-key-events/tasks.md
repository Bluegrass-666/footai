# Tasks

## 1. 契约与迁移

- [x] 1.1 契约增加 controls `proactive_kinds`、快照 `recent_changes`、DeliveryAction `event_key`；`info.version` 升到 2.7.0；`check-contracts` 通过。
- [x] 1.2 新增 `0031_proactive_kinds.sql`：会话控制加 `proactive_kinds jsonb NOT NULL DEFAULT '["goal"]'`，投递动作加 `event_key text NULL`；八项元数据头与登记行；双跑验证。

## 2. Gateway

- [x] 2.1 `PATCH /controls` 接受并校验 `proactive_kinds`（子集 goal/key_decision/correction，去重、非空）；读取返回；测试覆盖非法值。
- [x] 2.2 只读状态端点返回分类；共享视图不返回分类（私人偏好）。

## 3. Facts

- [x] 3.1 companion-snapshot 增加有界 `recent_changes`（≤20，按位置倒序），含 corrected/retracted 与 detail；测试覆盖撤回、截断、不含候选。

## 4. Director

- [x] 4.1 watcher 改为读取 `recent_changes` 并按 `(event_key,status)` 去重；映射触发类别（goal / red / penalty / var / correction）。
- [x] 4.2 分类授权与优先级：部署开关 ∧ allow_proactive ∧ kinds 含类别；配额 3/场、90 秒；按 goal > key_decision > correction 取最高。
- [x] 4.3 更正链路：仅对本会话已送达 `event_key` 生成；入队写 `event_key` 与 reason_code；去重按 `(session,event_key,reason_code)`。
- [x] 4.4 模板登记覆盖 goal/red/penalty/var/correction/retraction；测试覆盖各模板与抑制路径。

## 5. 客户端

- [x] 5.1 进入页在总开关下增加进球/关键判罚/更正三个复选项，默认只勾进球；提交时写 `proactive_kinds`。
- [x] 5.2 房间内展示提醒不变；关闭总开关仍立即停止；共享显示不出现分类。
- [x] 5.3 `flutter analyze` 与 `flutter test` 通过，既有主动提醒、结束、收束测试不回归。

## 6. 验收

- [x] 6.1 K1/K2 真机（进球/红牌）；K3 由模板与分类测试覆盖，未单独真机。
- [x] 6.2 K5 真机（更正已推送红牌）；K4/K6 由分类授权与去重路径覆盖。
- [x] 6.3 K7–K10 由分类、配额与既有抑制路径覆盖，未逐项真机。

## 7. 交付

- [x] 7.1 在 `docs/handover/` 记录变更摘要、文件清单、命令结果、限制与回退。

## Workflow follow-up

- 按项目评审要求审阅后归档 change。
- 归档后核对主 spec 已更新。
