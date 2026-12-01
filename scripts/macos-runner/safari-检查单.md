# macOS · Safari 检查单（人工）

> 配套：`../CP6-web-manual-check.md` 的八步。预计 15 分钟。结论按"通过 / 部分通过 / 未通过"记。

## 准备

1. 服务已起（`dev-up` + 迁移 + `check-services.ps1 -KeepRunning`）；
2. `cd apps/companion_client && flutter run -d chrome` 之外的 Safari 方式：
   ```bash
   flutter build web
   python3 -m http.server 5173 --bind 127.0.0.1 --directory build/web
   ```
   在 **Safari** 打开 `http://127.0.0.1:5173/`，从列表进入一场；
3. Safari 版本记下（菜单 关于 Safari）。

## 八步

| # | 操作 | 期望 | 结论 |
|---|---|---|---|
| 1 | 进入本场 | 三秒内看到双方、比分或"暂不可确认"、档位、结束；档位不靠滚动 | |
| 2 | 读事实 | 比分与状态同屏；未知比分不显示 `0:0` | |
| 3 | 依次切三档 | 每档都生效（切完仍能读事实） | |
| 4 | 依次切四种呈现方式 | 舞台随之出现/收起，不出现空白 | |
| 5 | 点"开启声音" | 状态说明变化；不需要声音时可关回 | |
| 6 | 仅用键盘 | Tab 顺序：档位三档 → 声音 → 呈现方式四档 → 共享显示 → 资料与偏好 → 文字提问 → 结束；每个控件有独立描边环 | |
| 7 | 放大到 200%（`Cmd` + 加号，Safari 需连按多次到 200%） | 结束按钮仍在可视区，关键控制可滚到，文字不被裁 | |
| 8 | 结束本场 | 一次动作结束；界面停在"已结束 · 不再更新比赛信息" | |

## 记录

把本表复制到 `docs/acceptance/CP6-web-macos-safari-<YYYYMMDD>.md`，补上：
执行时间、Safari 版本、视口尺寸（`window.innerWidth × innerHeight`）、每步结论与一句现象。

结论规则：八步全通过 → 通过；6 或 7 未做 → 部分通过；任何一步未通过 → 未通过（写现象）。
