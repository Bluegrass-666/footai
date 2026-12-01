# Design

## Context

- `demo-001` 由迁移 `0002` 种下：一条 `matches` 与一条 `match_snapshots(version=1, state=waiting)`；后续任何发布事实的运行都会追加 `fact_ledger_entries` 并把快照推进到 `confirmed`。
- `facts` 的 `LatestSnapshot` 读取该场次最大版本；行不存在时返回 `pgx.ErrNoRows`（上层 404），因此"只删快照"不能得到等待态，必须重新写入。
- 已有六个场景通过 `lib-schedule-scenario.ps1` 的 `Reset-LedgerForMatch` 重置账本，但它们先调用 `Invoke-Refresh` 建立来源登记；`Get-MatchID` 依赖 `app.fact_source_refs`，全新库没有这条登记。
- 两个失败场景自带 `Invoke-Sql`、`Check`、`Invoke-Api`，不依赖共享库；D7 在同一个数据库上顺序运行各场景。

## Goals / Non-Goals

**Goals:**

- 两个场景在任意残留状态下都能从已知起点开始，连续运行结论一致。
- 重置只碰 `demo-001` 的账本、冲突与快照，不碰用户会话、观察或其他场次。
- 非本机环境拒绝执行重置。

**Non-Goals:**

- 修复 `CTRL-TEXT-001` 的评测期望（另一单）。
- 重置整库或重放全部迁移；不改 `acceptance.ps1` 的编排。
- 改变事实服务或快照接口行为。

## Decisions

### 1. 按内部 `match_id` 重置，不走来源登记

`demo-001` 的内部标识就是 `demo-001`，迁移 `0002` 已种下；`fact_source_refs` 只在刷新来源 fixture 后才有。若沿用 `Reset-LedgerForMatch`，新库会因 `Get-MatchID` 返回空而静默跳过重置，问题依旧。

### 2. 新函数放共享库，由两个场景 dot-source

在 `lib-schedule-scenario.ps1` 增加 `Reset-DemoMatchToWaiting`：

```powershell
function Reset-DemoMatchToWaiting {
    if ($env:APP_ENV -and $env:APP_ENV -ne 'local') {
        throw '拒绝在非本机环境重置演示场次'
    }
    $id = 'demo-001'
    Invoke-Sql "delete from app.conflict_members where cluster_id in (select cluster_id from app.conflict_clusters where match_id='$id')" | Out-Null
    Invoke-Sql "delete from app.conflict_clusters where match_id='$id'" | Out-Null
    Invoke-Sql "delete from app.fact_ledger_entries where match_id='$id'" | Out-Null
    Invoke-Sql "delete from app.match_snapshots where match_id='$id'" | Out-Null
    Invoke-Sql "insert into app.match_snapshots (match_id, version, state) values ('$id', 1, 'waiting')" | Out-Null
}
```

两个场景在文件顶部 dot-source 该库，在本地 `Invoke-Sql` 定义之后、启动服务之前调用——PowerShell 后定义的同名函数覆盖先前的，因此重置会使用场景自己的连接与环境。

备选：在每个脚本里内联五行 SQL。可行，但同一逻辑会出现三处；共享库已有同类重置函数，沿用更一致。

### 3. 重置后重新写入 `waiting` 快照

只删账本与快照会让 `LatestSnapshot` 返回不存在（404）。重新写入 `version=1, state=waiting` 与迁移种子一致，版本号从 1 重新开始，避免"版本倒退但状态正确"的歧义。

### 4. 只在启动服务前重置

两个场景先建进程再断言；重置放在建进程之前，第一次读取就得到等待态。若在断言中途重置，会把场景自己刚写入的数据清掉。

### 5. 不改 `acceptance.ps1`

仓库既有做法是"场景自带重置"（六个脚本已如此）。把重置塞进 D7 编排会让单独运行场景仍然不可重复，且把夹具知识集中到编排层，和 `stage-acceptance` 的"场景可独立验证"相冲突。

## Risks / Trade-offs

- **并发运行互相清数据** → 验收按顺序执行；函数注释写明"只用于本机验收，并发运行前先停另一个"。不做锁，避免为测试夹具引入基础设施。
- **重置掩盖场景对前序状态的隐式依赖** → 本单只修两个已知场景；规格把"自行重置"写成对所有场景的要求，后续场景按此执行。
- **dot-source 后同名函数覆盖** → 调用点放在本地函数定义之后；实现时按此顺序写，并在脚本注释说明。
- **误清非本机数据** → `APP_ENV` 守卫；未设置时按本机处理（与现有脚本一致）。

## Migration Plan

无数据库迁移。修改只落在脚本：先在两个场景上运行两次验证，再跑 D7 观察前两项是否消失；回滚是还原三个脚本文件。

## Open Questions

无。
