# Proposal

## Why

58 号 §8 要求事件响应先保护用户、停止伤害，再谈根因与恢复；仓库却没有任何事件响应手册：`operations/runbooks` 只有 operator、realtime、voice 三本，README 索引还指向两份不存在的文件。出事时"第一步做什么"目前只存在于原文和人的记忆里。

## What Changes

- 新建 `operations/runbooks/incident-response.md`：
  - INC1–INC4 分级与固定响应顺序；
  - 七类事件的处置入口与第一步（错误事实、删除回写、权限异常、关系越界、语音无法停止、日志含敏感内容、现实危机）；
  - A0–A4 到 INC1–INC4 的**参考对照**，明确不是 1:1；
  - 恢复纪律与"未配置现实支持渠道"的缺口说明。
- 新建 `operations/runbooks/postmortem-template.md`：以用户后果为核心的复盘问题，不复述内容、不以留存或归责为产物。
- 修正 `operations/runbooks/README.md`：把不存在的 `local-dev.md`、`degrade-checklist.md` 标为"未实现"并写负责人角色与下一步，同时索引两份新手册。
- 只写文档；不改服务、契约、门禁或 `FEATURE_*`。

## Capabilities

### New Capabilities

- `incident-response`: 事件分级、固定响应顺序、七类处置入口、复盘边界与危机渠道缺口。

### Modified Capabilities

无。

## Impact

- `operations/runbooks/`：新增两份手册，修正索引。
- `docs/handover/W8.md`：记录手册位置、危机渠道缺口与回退。
- 不影响运行时、验收门禁或指标。
