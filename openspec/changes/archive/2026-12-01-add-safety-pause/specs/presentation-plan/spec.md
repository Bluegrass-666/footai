# Spec Delta

## ADDED Requirements

### Requirement: 暂停生效时 MUST NOT 签发或执行计划

签发计划前 MUST 读取该场次的有效暂停与 `safety_version`。对应开关暂停时 MUST NOT 签发该类型的计划；已签发未执行的计划 MUST 取消或过期；客户端核对资格时 MUST 拒绝处于暂停的计划。

#### Scenario: 暂停期间请求计划

- **WHEN** 声音暂停生效后客户端请求新的声音计划
- **THEN** 不签发声音计划，回退到静态或文字

#### Scenario: 暂停前已签发的计划

- **WHEN** 计划签发后声音被暂停，计划尚未执行
- **THEN** 该计划被取消，客户端取到后不播放
