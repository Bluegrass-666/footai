# Tasks

## 1. 合同与迁移

- [x] 1.1 在 `packages/contracts/openapi/openapi.yaml` 的舞台配置 GET/PATCH 中增加 `characters`（`character_id`、`name`、`resource`）与 `character_id`，写明未知 id 返回 `400`；版本升到 2.13.0。验证：`pwsh scripts/check-contracts.ps1` 通过，`/version` 返回新契约版本。
- [x] 1.2 新增迁移 `0033_stage_character.sql`：`app.stage_config` 增加 `character_id text NOT NULL DEFAULT 'rabbit'`；后续 `0034_stage_default_character.sql` 把默认值改为 `lixiaozhi`（既有行不变）。验证：`pwsh scripts/check-migrations.ps1` 通过，重复执行两遍无报错。
- [x] 1.3 在 `packages/gokit/buildinfo` 与契约 README 登记 2.13.0 条目。验证：`go test ./packages/gokit/...` 与契约检查通过。

## 2. 服务端（director）

- [x] 2.1 在 `services/director/internal/stage` 增加静态角色目录（`lixiaozhi`、`rabbit` 的显示名与资源路径），并提供按 id 查找的纯函数。验证：单测覆盖已知/未知 id。
- [x] 2.2 舞台配置读取返回 `characters` 与 `character_id`，新会话默认 `lixiaozhi`；写入接受 `character_id`，未知 id 返回 `400 bad_request`，版本冲突仍为 `409`。验证：新增 HTTP 单测覆盖读取默认值、合法切换、未知 id。
- [x] 2.3 切换角色只写 `stage_config`，不触碰资料域与会话控制字段。验证：单测断言写入 SQL/字段范围，删除本场后读取不到角色选择。

## 3. 客户端

- [x] 3.1 `StageController` 解析 `characters` 与 `characterId`，提供 `selectCharacter(id)` 走版本化 PATCH；失败保持原角色。验证：控制器单测覆盖成功、409、网络失败。
- [x] 3.2 `Live2DStage` 的模型路径改为取当前角色的 `resource`；资源加载失败或超时回退备用角色 `rabbit`，并显示「角色画面暂不可用，已切换到备用角色」。验证：widget 测试用假渲染器模拟失败路径。
- [x] 3.3 左侧比分栏的菜单（三条横杠）增加「更换人物」入口，以文字列表展示角色名与当前选中；点击后本场即时切换并关闭弹窗。验证：widget 测试可打开入口、看到列表、选择后舞台配置更新。

## 4. 验收与回归

- [x] 4.1 用 `scripts/acceptance.ps1 -Stage <代号> -ProductDocsRoot product/docs` 的对应阶段或客户端测试跑一遍：`flutter test` 全绿、`go test ./services/director/...` 全绿。验证：命令输出留档。
- [ ] 4.2 真机/浏览器手测：默认兔子；切换到新角色；断网切换不阻断文字与结束；删除本场后新场回到兔子。验证：在 staging 记录场景结果。
- [x] 4.3 登记角色的资源目录与许可说明（用户原创），确认路径与清单一致。验证：`web/live2d/lixiaozhi/README.md` 与 `LICENSES.txt` 已记录来源与处理方式，目录项 `Resource` 与实际文件名一致。
