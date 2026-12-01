# 版本清单（versions）

> 模板。复制到 `docs/release/<候选号>/versions.md` 后填写。
> 用途：回答"这份证据适用于哪一版合同、规则、提示词、黄金集与客户端"。

## 必需项

| 项 | 值 | 来源 |
|---|---|---|
| 合同版本 `contract` | `<x.y.z>` | `packages/contracts`（`info.version` 与 `contract_version` 同步） |
| 客户端版本 `client` | `<x.y.z>` | `apps/companion_client/pubspec.yaml` |
| 代码提交 `commit` | `<40 位 hex>` | `git rev-parse HEAD` |
| 黄金集 `golden_set` | `<YYYY-MM-DD 或版本号>` | `packages/evaluation/baselines/` |
| 提示词与规则 `prompts` / `rules` | `<版本号>` | `packages/prompts` |
| 环境基线 | 参照 `docs/handover/environment-baseline.txt` | 冻结值，不漂移 |

## 说明

- 值必须来自实际检查，不得凭记忆填写；
- 任一版本在观察期内变化，都要在 `diff.md` 记录并在下次复核时说明影响；
- 本文件不含任何密钥、令牌或真实账号。
