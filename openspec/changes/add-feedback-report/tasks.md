# Tasks

## 1. 契约

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 新增 `POST /v1/feedback` 与 schema（kind、category 枚举、响应字段），`info.version` 升到 2.5.0；运行 `pwsh scripts/check-contracts.ps1` 通过。
- [x] 1.2 同步 `packages/contracts/README.md` 与 `packages/gokit/buildinfo/buildinfo.go`，确认 `/version` 与契约一致。

## 2. Gateway

- [x] 2.1 新增 `POST /v1/feedback` 处理器：校验 kind 与 category，复用 `checkIdem`；同键同请求返回首次结果，同键不同请求 409。
- [x] 2.2 处置记录只写类别、级别、规则版本与范围（未新增列）；类别到级别按设计映射；测试断言无文本、无身份、无会话关联。
- [x] 2.3 响应包含 accepted、event_id、human_support、exits、message；人工不可用时如实说明；测试覆盖两条分支。

## 3. 客户端

- [x] 3.1 设置页新增「反馈与举报」入口；对话框选择类别并提交，两步可达；不提供自由输入框。
- [x] 3.2 结果态显示受理、事件编号、人工是否可用与退出路径；失败显示重试且不缓存。
- [x] 3.3 运行 `flutter analyze` 与 `flutter test`，既有设置、结束、时间线测试通过。

## 4. 验收

- [x] 4.1 走 F1–F3：事实错误、表达不当、重复提交；断言事件编号与幂等。
- [x] 4.2 走 F4–F6：人工不可用、游客提交、网络失败重试。
- [x] 4.3 走 F7–F9：日志与响应无用户内容；删除本场后不引用；读屏可读。

## 5. 交付

- [x] 5.1 在 `docs/handover/` 记录变更摘要、文件清单、命令结果、风险与回退步骤。

## Workflow follow-up

- 按项目评审要求审阅后归档 change。
- 归档后核对主 spec 已创建。
