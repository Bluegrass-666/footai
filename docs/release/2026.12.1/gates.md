# 门禁结果（gates）——候选 2026.12.1

判定人：工程负责人（起草）＋ 产品负责人（复核，待签）
判定范围：**只对 `scope.md` 声明的 L0 文字与快照负责**；被排除的通道不参与判定。

| 门 | 关注 | 结论 | 证据 | 说明 |
|---|---|---|---|---|
| PG0 基础控制 | 进入、静音、结束、文字 | **pass** | `docs/acceptance/CP6-web-windows-chrome-20261130.md`、`CP6-web-windows-edge-20261130.md`、`CP6-web-macos-chrome-20261130.md`、`CP6-web-macos-safari-20261130.md`、`docs/acceptance/CP6-screen-reader-check.md` | 四格八步均有"通过"结论；SC13 的读屏结束在语义树与真机两侧都有证据；SC5 的三路并发缺口涉及声音/舞台/实时，本候选已排除 |
| PG1 事实可信 | 确认、保护、更正、不可用 | **pass** | `docs/acceptance/D7-20261201.md`、`docs/acceptance/CP6b-20261129.md` | 待确认不透结果、冲突不选边、更正给最小说明均有场景；SC4 的在途残留缺口属声音/舞台，未在本范围开放 |
| PG2 实时恢复 | 票据、快照、乱序、取消、隔离 | **limited** | `docs/acceptance/RT1-20261201.md`、`RT2-20261201.md`、`RT3-20261201.md`、`RT4-20261201.md` | 只开放快照轮询路径；实时主题（L1）未开，`FEATURE_REALTIME=false`。SC11 仍 partial（后台恢复无测试驱动） |
| PG3 语音与音频 | 许可、停止、转写、字幕、设备 | **unverified** | —（本候选不开放） | L3 关闭；SC10 的真机噪声结论未定，见问题卡 |
| PG4 关系与记忆 | 许可、边界、删除、防回写 | **limited** | `docs/acceptance/SEC1-20261201.md`、`docs/acceptance/CP4b-20261129.md` | 删除路径与撤回屏障有证据（SC7）；跨场记忆与关系能力未开放；SC8 的本地残留仍 partial |
| PG5 无障碍与性能 | 语义、键盘、减少动效、低资源 | **limited** | 四格报告同上、`docs/acceptance/CP6-screen-reader-check.md` | 语义/键盘/字号在四格内通过；"减少动效"作为平台维度排除（SC12 仅服务端断言） |
| PG6 运行恢复 | 观察、限流、人工不可用、回退 | **pass** | `docs/acceptance/SEC1-20261201.md`、`SEC2-20261201.md`、`DR1-20261201.md` | 三道安全门 2026-12-01 全绿（9/9、6/6、5/5）；人工不可用如实说明有 `redteam rt16` 证据 |

## 结论行

`RG1` 通过与否都不构成发布许可；发布由人按 `decision.md` 作出。
