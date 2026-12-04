# 2026 世界杯季军赛（法国 4–6 英格兰）演示数据

真实比赛，人工按公开赛报录入；不是供应商 API、不是实时流。

## 事实来源

- 比赛：2026-07-18，Hard Rock Stadium，迈阿密
- 比分：法国 4–6 英格兰
- 进球：Rice 3′、Konsa 18′、Saka 37′/45+1′/87′(点)、Bellingham 90+8′；Mbappé 48′/66′、Barcola 54′、Dembélé 90+6′
- 助攻：Konsa←Rice、Saka 37′←Rashford、Saka 45+1′←Eze、Mbappé←Olise（两球）、
  Barcola←Mbappé、Dembélé←Upamecano、Bellingham←Saka；Rice 3′ 与 Saka 点球无助攻
- 点球：Gusto 犯规 Spence，Saka 87′
- 换人：法国 46′ 四换 + 90+1′ Koundé；英格兰 46′ Watkins、79′ Bellingham/Anderson、83′ James、90+3′ Chalobah
- 红黄牌：赛报记为 0

## 文件

- `seed.sql`：场次、来源 `wc2026-report`、场次映射；可重复执行
- `events.json`：25 条事件（10 进球、10 换人、1 点球、2 补时、1 中场、1 终场），供 `replay-stream`

## 本地运行

```powershell
# 1) 建场次与来源（需要 dev-up 后的 postgres）
pwsh scripts/seed-wc2026-third-place.ps1

# 2) 导入事件
pwsh scripts/replay-stream.ps1 -Script scripts/fixtures/wc2026-third-place/events.json -Speed 60

# 3) 验证
curl http://127.0.0.1:8081/v1/matches/wc2026-fra-eng/timeline
```

## 远端（staging）

```bash
psql "$POSTGRES_DSN" -v ON_ERROR_STOP=1 -f seed.sql
APP_ENV=staging POSTGRES_DSN="$POSTGRES_DSN" replay-stream -script events.json -speed 60
```

## 口径

- 补时分钟：45+1′ → 45，90+6′/90+8′ → 90（账本分钟为整数）
- 不写 `match_stage`，避免阶段互斥产生冲突
- `synthetic=false`、`tier=S3`、许可「公开赛报，仅内部演示」；对外传播前需复核许可
