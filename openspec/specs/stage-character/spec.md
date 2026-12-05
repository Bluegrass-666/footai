# stage-character Specification

## Purpose
定义舞台角色的清单来源、本场选择与失败回退：角色由服务端下发，用户只在本场切换，资源不可用时回到默认角色且不影响文字与声音。

## Requirements

### Requirement: 角色清单 MUST 由服务端下发

服务端 MUST 在舞台配置中下发可选角色清单，每项 MUST 含稳定的 `character_id`、显示名与资源路径；清单 MUST 至少包含默认角色 `lixiaozhi` 与备用角色 `rabbit`。客户端 MUST NOT 硬编码可选角色清单，也 MUST NOT 用未在清单中的 id 渲染。未知 `character_id` 的写入 MUST 返回 `400 bad_request`，当前角色不变。

#### Scenario: 读取默认配置

- **WHEN** 新建本场并读取舞台配置
- **THEN** 返回角色清单，且当前角色为 `lixiaozhi`

#### Scenario: 未知角色

- **WHEN** 客户端写入清单之外的 `character_id`
- **THEN** 返回 `400 bad_request`，当前角色保持原值

### Requirement: 切换 MUST 只在本场生效且不写长期资料

用户选择角色 MUST 只作用于当前会话；新会话 MUST 回到默认角色。服务端 MUST NOT 把角色写入用户资料、跨场偏好或任何长期保留等级；删除本场时角色选择随会话一并失效。

#### Scenario: 换场回到默认

- **WHEN** 用户在本场切到「兔子」，结束后新建另一场
- **THEN** 新场当前角色为 `lixiaozhi`

#### Scenario: 删除本场

- **WHEN** 用户删除本场数据
- **THEN** 角色选择不再被读取，也不在任何资料中出现

### Requirement: 切换 MUST 有即时反馈且失败收敛

选择角色后，客户端 MUST 在本场立即切换到该角色的画面；服务端写入失败或超时 MUST NOT 阻断文字、声音、结束与删除。写入失败时客户端 MUST 保持/回到默认角色，并以下一次读取收敛，不反复重试。

#### Scenario: 断网切换

- **WHEN** 网络不可用且用户选择另一角色
- **THEN** 本场不出现错误弹窗，文字与结束仍可用；角色回到默认或保持不变

### Requirement: 资源不可用 MUST 回退默认角色

清单中的角色资源缺失、加载失败或渲染不受支持时，客户端 MUST 回退渲染备用角色 `rabbit`，并 MUST 用文字说明「角色画面暂不可用，已切换到备用角色」；备用角色也不可用时 MUST 只保留文字，不反复重试。文字、声音与所有控制路径 MUST 不受影响。

#### Scenario: 模型文件缺失

- **WHEN** 所选角色的 Live2D 资源加载失败
- **THEN** 画面显示默认角色，用户能看到一句文字说明，提问与结束仍可用

### Requirement: 切换入口 MUST 可被读屏与键盘使用

更换角色入口 MUST 位于左侧比分栏的菜单内（三条横杠按钮，入口文案「更换人物」），以文字列表呈现可选角色与当前选中项；MUST NOT 只靠角色形象或图标表达选择。共享显示功能已移除，本能力 MUST NOT 新增共享显示分支或访客最小模式。

#### Scenario: 读屏选择角色

- **WHEN** 读屏用户在左侧菜单打开「更换人物」
- **THEN** 能听到每个角色的名称与当前选中状态，并可选择一个
