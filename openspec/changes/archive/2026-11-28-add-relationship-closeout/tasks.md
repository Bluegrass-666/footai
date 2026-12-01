# Tasks

## 1. 许可到期：客户端

- [x] 1.1 在 `apps/companion_client/lib/profile_page.dart` 的许可行增加到期三档选择（本场 / 30 天 / 长期），选中后换算 `expires_at` 调 `POST /v1/consents`；验证：`flutter analyze` 通过，选择后界面显示到期日期
- [x] 1.2 未选择到期时保持"还没有设置到期"，不写默认期限；验证：不选任何档位提交后，`GET /v1/consents` 的该项 `expires_at` 为 null
- [x] 1.3 已过期的项显示为需要重新选择，且可重新设定；验证：把到期设为过去（SQL 造数据）后界面显示为过期
- [x] 1.4 `ask_panel.dart` 的召回来源行补到期信息；验证：`flutter analyze` 通过，来源行显示到期或"需复核"

## 2. 指标脚本

- [x] 2.1 新增 `scripts/relationship-metrics.ps1`：只读聚合六项指标，输出 `docs/acceptance/relationship-metrics-<YYYYMMDD>.md`；验证：脚本退出码 0，报告含六项
- [x] 2.2 运行数据两项（删除防回写率、跨会话隔离违规数）走 SQL 聚合，SQL 内不出现用户标识列；验证：`grep` 脚本内 SQL 无 `subject_id` 输出到报告
- [x] 2.3 场景证据四项读 `docs/acceptance/` 的既有报告；报告缺失时显示"无数据"而不是 0；验证：临时改报告路径后脚本输出"无数据"
- [x] 2.4 报告末尾固定列出不可替代项（日活、使用时长、连续场次、记忆数、通知打开率、阶段升级率、声音时长、用户不退出）；验证：报告含该段

## 3. 运营口径

- [x] 3.1 在 `operations/data-governance/README.md` 补六项指标的口径、来源与禁令；验证：文档段落存在且与脚本计算式一致
- [x] 3.2 明确"指标不得用于用户观察或排名"；验证：文档含该约束

## 4. 门禁与证据

- [x] 4.1 在 `scripts/acceptance.ps1` 的 `ValidateSet` 增加 `CP4-closeout` 并接上指标脚本与 CP4a/CP4b 场景；验证：`acceptance.ps1 -Stage CP4-closeout` 返回 0
- [x] 4.2 跑一次生成首份指标报告；验证：报告落在 `docs/acceptance/relationship-metrics-<日期>.md` 且六项齐全
- [x] 4.3 回归：`-Stage CP4a`、`-Stage CP4b`、`-Stage CP4c`、`-Stage CP4d` 仍全绿；验证：报告结论为"通过"
- [x] 4.4 写 `docs/handover/CP4-closeout.md`：用户结果、改动文件、命令与结果、未解决风险、回退方法；验证：五段齐全

## Workflow follow-up

- 归档前跑 `openspec validate --change add-relationship-closeout`，再用 `/opsx:archive` 把 delta 并入 `openspec/specs/operational-metrics|relationship-state/spec.md`。
- 归档提交命名示例：「许可的时长由用户自己定，护栏是否在生效有数可查」。
- 完成后 51 号的全部欠账仅剩"共同记录前端"与"身份不确定自动检测"两项，均已有问题卡。
