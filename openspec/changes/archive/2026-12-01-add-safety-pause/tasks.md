# Tasks

## 1. SP1 合同与骨架

- [x] 1.1 新增 `0024_safety_pause.sql`（暂停表、同作用域同目标唯一索引、场次级与全局级版本计数器），验证：空库与 0023 已有库升级成功，重复执行不报错
- [x] 1.2 名册新增 `safety_observer` 角色与 `*` 全局范围，验证：`go test ./services/facts/...` 覆盖新角色、`*` 与非法值，非法名册仍退出码 2
- [x] 1.3 OpenAPI 升 1.18.0：暂停、补理由、恢复申请、恢复确认、只读列表五条运营路径，场次级公开安全读取，`safety` 快照结构，验证：`pwsh scripts/check-contracts.ps1` 通过
- [x] 1.4 事件清单补 `safety.paused` / `safety.resumed` 并更新契约检查，验证：check-contracts 的事件断言通过
- [x] 1.5 `acceptance.ps1` 支持 `SP1..SP3` 与运营暂停工件检查，验证：`pwsh scripts/acceptance.ps1 -Stage SP1` 生成报告且不依赖未实现功能
- [x] 1.6 更新 `services/facts/README.md` 的合同段（三种开关、两种范围、恢复两步），验证：README 四段齐全且命令可执行

## 2. SP2 暂停核心

- [x] 2.1 实现暂停存储：创建、补理由、恢复申请、恢复确认、按场次解析有效暂停与 `safety_version`，验证：单元测试覆盖唯一性、并集、版本递增与逾期标记
- [x] 2.2 实现运营路由与入口校验（角色、作用域、幂等、审计），验证：越权与越范围返回 403，重复创建返回原记录
- [x] 2.3 实现公开只读 `GET /v1/matches/{id}/safety` 并在场次快照中加入 `safety`，验证：暂停后读取到三个布尔与版本，且不含人员或理由
- [x] 2.4 新增 `scripts/operator-pause.ps1` 与 `scripts/operator-resume.ps1`（申请与确认两种模式），验证：脚本回执区分已执行/已重复/已拒绝/需要理由
- [x] 2.5 编写 `scenario-pause-scope.ps1`：只停声音、场次与全局并集、解除一个仍暂停，验证：用户端读取结果与开关一致
- [x] 2.6 编写 `scenario-pause-release.ps1`：同一人自确认被拒、另一人确认后解除、逾期未补理由不能确认，验证：三种路径都有明确状态码
- [x] 2.7 在运行手册补充暂停、补理由与恢复确认步骤，验证：按手册可完成一次完整收缩与恢复

## 3. SP3 消费与客户端

- [x] 3.1 companion 生成回合前读取安全状态：`voice` 暂停只走文字，`proactive` 暂停不主动发起；场景覆盖，验证：`scenario-pause-companion.ps1` 通过且不生成语音（proactive 无实现路径，按 design §6.2 记入未证明项）
- [x] 3.2 director 签发计划前读取安全状态：对应开关暂停时拒绝签发，已签发未执行计划被取消；场景覆盖，验证：`scenario-pause-stage.ps1` 通过
- [x] 3.3 投递路径取消未送达自动动作且不补发，验证：暂停后排队动作在列表中为已取消
- [x] 3.4 客户端读取快照 `safety`，暂停时停止对应播放并显示最小说明；验证：`flutter test` 覆盖声音停止与文字保留
- [x] 3.5 gateway 会话快照加入 `safety` 并透传版本，验证：`scenario-pause-session.ps1` 或既有 web 场景断言通过
- [x] 3.6 更新 `docs/acceptance/SP*` 与 `docs/handover/SP.md`，验证：报告区分已运行、未运行与未证明项

## 4. 集成与放行

- [x] 4.1 回归 OC1–OC5 与 47 的既有场景（fixture 模式），验证：`acceptance -Stage OC5` 仍全部通过
- [x] 4.2 暂停期间事实发布、更正与撤回仍可用，验证：`scenario-pause-facts-still-work.ps1` 通过
- [x] 4.3 执行反向演练：越范围暂停无效、同一人不能确认恢复、逾期不自动解除、解除不覆盖用户安静、暂停不产生用户资料字段
- [x] 4.4 汇总 `pwsh scripts/acceptance.ps1 -Stage SP3`，验证：全部场景通过并生成报告

## Workflow follow-up

- 按项目审阅要求完成后归档该变更，并把 `safety-pause` 主规格与四个修改需求同步到主规格树。
