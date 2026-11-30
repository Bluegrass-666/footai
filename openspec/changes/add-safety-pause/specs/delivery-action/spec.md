# Spec Delta

## ADDED Requirements

### Requirement: 暂停生效时未送达动作 MUST 取消

暂停对应开关后，已排队未送达的自动动作 MUST 取消且 MUST NOT 补发；取消 MUST 永久生效，同一动作标识不得在解除暂停后复活。

#### Scenario: 暂停后排队动作

- **WHEN** 一条自动动作已排队但尚未送达时暂停生效
- **THEN** 该动作被取消，解除暂停后也不补发
