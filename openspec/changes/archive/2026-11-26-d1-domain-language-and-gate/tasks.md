# Tasks

> 状态说明：D1 的实现已在工作区完成并通过门禁（未提交、未打标签）。以下实现与验证项按当前事实勾选；签字、提交与标签仍待完成。

## 1. 术语与契约

- [x] 1.1 在 `packages/contracts/domain/glossary.md` 增补六条术语，`memory_item` 改为 `shared_record`，总数达到 22 条
- [x] 1.2 在 `docs/8.附录/附录A-领域术语与统一语言.md` 增补七条术语，并把「共同瞬间」标为别名
- [x] 1.3 在 `CONTEXT.md` 同步七条术语
- [x] 1.4 把 `scripts/check-contracts.ps1` 的必需术语扩到 22 条，更新检查名与说明

## 2. 红线默认

- [x] 2.1 在 `scripts/check-defaults.ps1` 的必需开关中加入 `FEATURE_STABLE_IDENTITY`、`FEATURE_IDENTITY_RECOVERY`
- [x] 2.2 在 `.env.example` 登记上述两项，值为 `false`
- [x] 2.3 更新脚本说明与检查清单文案（六项改为八项）

## 3. 阶段验收入口

- [x] 3.1 新建 `scripts/acceptance.ps1`，支持 `-Stage D1..D7`、`-ProductDocsRoot`、`-ReportPath`
- [x] 3.2 实现内置检查：三处词汇一致（D1 七条）、D1 无新增迁移（≤0005）、DEC-0003/0004 存在
- [x] 3.3 固定 D2–D7 场景清单；脚本缺失判 `NOT_IMPLEMENTED`，产品文档根缺失判 `NOT_CONFIGURED`
- [x] 3.4 报告写入 `docs/acceptance/<stage>-<YYYYMMDD>.md`，含命令、输出摘要、未验证项

## 4. 证据与交接

- [x] 4.1 运行 `pwsh scripts/acceptance.ps1 -Stage D1`，结果通过 5 / 失败 0
- [x] 4.2 三项反向演练（删除术语、开关设为 true、未配置产品文档根）均返回非零
- [x] 4.3 写 `docs/handover/D1.md`，含范围、交付物、验收、未完成项与签字栏
- [x] 4.4 更新 `docs/acceptance/README.md` 与 `docs/handover/README.md` 的阶段命名
- [x] 4.5 写 `research/decisions/DEC-0003`、`DEC-0004`，并更新账本索引

## 5. 复核、提交与标签

- [ ] 5.1 产品负责人核对 D1 门禁与用户可见影响，签字
- [ ] 5.2 技术负责人核对契约、脚本与报告，签字
- [ ] 5.3 以单个可审阅意图提交工作区变更，标题写用户后果
- [ ] 5.4 创建标签 `d1-language`
