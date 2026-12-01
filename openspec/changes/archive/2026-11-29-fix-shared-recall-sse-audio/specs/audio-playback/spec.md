# Spec Delta

## ADDED Requirements

### Requirement: 播放失败 MUST 结束本轮声音并恢复可用

获取音频失败或浏览器拒绝播放时，客户端 MUST 停止本轮剩余音频、清除「正在说话」状态并恢复文字与输入入口；MUST NOT 停留在播放中，MUST NOT 自动重试。

#### Scenario: 音频段不可用

- **WHEN** 播放下一段时请求返回 410，`play()` 被拒绝
- **THEN** 面板不再显示「正在说话」，输入入口可用，正文仍在屏上

#### Scenario: 自动播放被拦截

- **WHEN** 浏览器阻止自动播放
- **THEN** 本轮静音收场，文字路径不受影响
