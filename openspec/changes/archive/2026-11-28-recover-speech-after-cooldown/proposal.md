# Proposal

## Why

CP3a 定的规则是「连续三次合成失败，本场转无声」，且不可恢复。桩模式下不会触发；换成真模型后，回答长短有波动，连续三次踩 2.9 秒上限就会让整场永久没声音，实测一轮 10 次里出现过整场哑掉。

## What Changes

- 失败处置从「整场转无声」改为「冷却窗口」：连续三次失败后暂停合成 30 秒，到点自动重试。
- 每回合拆句上限从 2 段改为 3 段，让单段更短，降低踩超时上限的概率。
- 超时、队列、不落盘、段级幂等等合同不变。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `speech-synthesis`：失败处置改为可恢复的冷却；拆句上限由两段放宽到三段。

## Impact

- 代码：`services/companion/internal/httpapi/run.go`（失败计数与冷却）、`split.go`（段数上限）。
- 契约：无变化。
- 风险：段数变多，句间接缝更密，需要实听。
