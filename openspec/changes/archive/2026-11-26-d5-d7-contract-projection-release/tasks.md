# Tasks

> 状态说明：D5–D7 已在工作区实现并通过门禁，但尚未提交、未打标签、未翻转开关。实现与验证项按当前事实勾选；收尾项保持未完成。

## 1. D5 契约与错误语义

- [x] 1.1 OpenAPI 重写为 1.1.0：健康、赛程/快照、会话、身份、资料、观察、删除、恢复
- [x] 1.2 `buildinfo.ContractVersion` 与契约版本同步
- [x] 1.3 登记 `X-Watch-Session`、`Idempotency-Key`、八个开关与关键错误码
- [x] 1.4 `check-contracts.ps1` 断言版本、业务路径、请求头、错误码、开关（17 项）
- [x] 1.5 `scenario-idempotency.ps1`（14 项）通过：陈旧版本、同键重放、同键异体、缺键、结束优先

## 2. D6 共享投影与恢复

- [x] 2.1 迁移 `0009`：`recovery_codes`、`recovery_challenges`
- [x] 2.2 共享会话白名单投影；私人资源共享下 403
- [x] 2.3 恢复码生成（个人设备、哈希、10 分钟、一次性）
- [x] 2.4 会话作用域 start/confirm；start 不返回显示名或主体标识
- [x] 2.5 客户端房间页共享显示开关
- [x] 2.6 `scenario-shared-display.ps1`（18 项）、`scenario-recovery.ps1`（18 项）、`scenario-cross-device-delete.ps1`（13 项）通过

## 3. D7 放行门禁

- [x] 3.1 `acceptance.ps1 -Stage D7` 覆盖 9 个场景脚本与 `run-evals.ps1`
- [x] 3.2 增加 D1–D6 交接完整性与决策记录检查
- [x] 3.3 D7 全量执行：通过 15 / 失败 0
- [x] 3.4 S5 评估回归 10/10 通过，0 失败
- [x] 3.5 九情境与六项反向演练映射写入 `docs/handover/D7.md`

## 4. 证据与文档

- [x] 4.1 `docs/acceptance/D5–D7-20261126.md` 生成
- [x] 4.2 `docs/handover/D5.md`、`D6.md`、`D7.md` 写清范围、证据、缺口与签字栏
- [x] 4.3 施工设计 §4.6/§7.2/§10.3/附录 A.4 已记录实现路径、投影规则与 DDL
- [x] 4.4 `flutter analyze` / `flutter test` / `flutter build web` 通过

## 5. 收尾（未完成）

- [ ] 5.1 产品负责人核对 D5–D7 的用户可见影响并签字
- [ ] 5.2 技术负责人核对契约、迁移与场景证据并签字
- [ ] 5.3 按阶段提交 D5（契约与幂等）
- [ ] 5.4 按阶段提交 D6（共享投影与恢复）
- [ ] 5.5 创建标签 `d5-contract`、`d6-shared-recovery`
- [ ] 5.6 单独决策是否翻转 `FEATURE_STABLE_IDENTITY` / `FEATURE_IDENTITY_RECOVERY`（不得在 D7 内顺手打开）
