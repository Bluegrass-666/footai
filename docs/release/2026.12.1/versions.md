# 版本清单（versions）——候选 2026.12.1

| 项 | 值 | 来源 |
|---|---|---|
| 合同版本 `contract` | `2.1.0` | `packages/contracts/openapi/openapi.yaml` `info.version`；`/version` 的 `contract_version` 一致 |
| 客户端版本 `client` | `0.1.0` | `apps/companion_client/pubspec.yaml` |
| 代码提交 `commit` | `dffc843d5d8aa323c6fae0036f316b1c7c3509df` | `git rev-parse HEAD`（装配本候选时的 HEAD） |
| 黄金集 `golden_set` | `0.2.0`（2026-12-01 批准） | `packages/evaluation/baselines/baseline.json` |
| 提示词与规则 `prompts` / `rules` | 以 `packages/prompts` 当前目录为准（本轮未单独编号） | — |
| 环境基线 | 参照 `docs/handover/environment-baseline.txt` | 冻结值 |

说明：本候选期间未升级工具链；`FEATURE_*` 全部保持默认 `false`（`/version` 可复核）。
