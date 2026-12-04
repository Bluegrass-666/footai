# Design

## Context

舞台配置服务在 `services/director/internal/stage`：会话级 `stage_config` 保存 `visibility` 与版本，GET/PATCH `/v1/watch-sessions/{id}/stage` 是唯一读写口；客户端 `StageController` 与 `Live2DStage` 目前把模型路径写死为 `rabbit/rabbit_768_16step.model3.json`。角色清单必须由服务端给出，因此清单与当前角色都要进入同一份会话级舞台配置，避免出现两套来源。

## Goals / Non-Goals

**Goals:**

- 角色清单与当前角色随舞台配置一起下发，客户端只按 `character_id` 取资源。
- 选择只改本场 `stage_config`，随会话版本递增，不写资料域。
- 资源失败回退到 `rabbit`，并有一句可见文字。

**Non-Goals:**

- 不做角色音色、动作目录、模型生成或在线下载。
- 不做跨场记忆或账户级偏好。
- 不新增共享显示分支（该功能已按产品决定从客户端移除）。

## Decisions

1. **清单放在 director 的静态目录，不进数据库**：`stage` 包内维护 `catalog`（id、显示名、资源相对路径），随二进制发布。新增角色只需加资源目录与一条目录项，不改表结构。替代方案“数据库目录表”需要运营写入与迁移，超出本阶段。
2. **当前角色存 `app.stage_config.character_id`**：与会话同一生命周期，删除随会话级联；无需新表。迁移 `0033_stage_character.sql` 增加列（初值 `rabbit`），迁移 `0034_stage_default_character.sql` 把默认值改为 `lixiaozhi`，既有行保持不变。
3. **写入走现有版本化 PATCH**：`character_id` 与 `visibility` 共用 `version`，未知 id 返回 `400 bad_request`，旧版本写返回 `409`。客户端拿到回执后更新本地，失败保持原角色。
4. **客户端按配置渲染**：`StageController.config` 增加 `characters` 与 `characterId`；`Live2DStage` 的 `modelPath` 从选中项取。资源加载失败（iframe error/超时）时本地回退备用角色 `rabbit` 并显示「角色画面暂不可用，已切换到备用角色」；备用也失败时只留文字。
5. **入口放左侧菜单**：箭头菜单增加「更换角色」，弹出以文字列出角色与当前选中；读屏可读，不依赖形象。切换即关闭菜单并刷新舞台。

## Risks / Trade-offs

- [两个新角色的资源路径写错或缺失] → 客户端回退默认角色并给文字说明；资源到位前清单可先只含 `rabbit`。
- [切换时舞台 iframe 重新加载有短暂空白] → 保留旧画面到新资源就绪，失败再回退；空白期间事实与输入不受影响。
- [目录扩容需要重新部署 director] → 现阶段可接受；若角色频繁增加，再演进为配置中心。

## Migration Plan

1. 迁移加列（0033，初值 `rabbit`；0034 改为默认 `lixiaozhi`），既有会话保留已存的值。
2. 部署 director 与契约 2.13.0；客户端随后发版。
3. 回退：客户端忽略新字段即可回到单角色；列保留不影响旧代码。

## Open Questions

- 两个角色是否需要各自的压缩/尺寸变体（手机/桌面）？可在资产到位后按现有资源规格决定，不影响本设计。
