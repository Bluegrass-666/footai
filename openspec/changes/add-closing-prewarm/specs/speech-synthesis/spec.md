# Spec Delta

## ADDED Requirements

### Requirement: 预热入口 MUST 只合成与缓存

系统 MUST 提供受控预热入口：给定文字与语言，合成音频并放入缓存，MUST NOT 绑定会话或回合，
MUST NOT 返回音频内容。同一文字重复预热 MUST 命中缓存、不再重复合成。

#### Scenario: 预热成功

- **WHEN** 提交一段未缓存的文字
- **THEN** 返回 `202` 并标记已缓存

#### Scenario: 预热过期后的正常请求

- **WHEN** 预热后缓存在保留期内，客户端请求同一文字
- **THEN** 直接命中缓存，不再调用合成引擎
