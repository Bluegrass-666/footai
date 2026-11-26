# DEC-0001 工作区范围与目录基线

> 状态：**已确认**（2026-11-26，产品负责人指示：以文档为主，采用 44 号 §4.1 单仓结构）
> 记录日期：2026-11-26

## 用户问题

团队需要一个可重复、可交接、边界可见的工程起点，且不能把用户端渲染、服务端边界、评估材料与运营配置混在一处。

## 选择的方案

**单工作区、多应用与共享契约结构**（44 号 §4.1、§4.2），工作区根为 `D:\workspace\football-companion`：

| 路径 | 职责 |
|---|---|
| `apps/companion_client` | Flutter 用户端与多端降级呈现 |
| `services/{gateway,facts,companion,realtime,privacy,director}` | 六个服务，各自独立模块边界 |
| `packages/{contracts,prompts,evaluation,ui-tokens,gokit}` | 共享合同、提示词资产、评测工件、设计令牌、共享 Go 模块 |
| `infrastructure/` `operations/` `research/` `scripts/` `docs/` | 编排、治理、决策与验收证据 |

用户端与服务**不共享代码，只共享合同**（`packages/contracts`）。目录名是职责提示，不是访问权限替代。

## 没有选择的方案与原因

| 未选方案 | 原因 |
|---|---|
| 仅后端仓，用户端另起工作区 | 与 44 号 §4.1 不符；两端分仓会让"同一套事实、控制与无障碍语义"难以验证 |
| 按"前端 / 后端 / 模型"切分 | 违反 00 号 §8 的推进顺序——按用户承诺的依赖顺序而非技术层次组织 |
| 六个服务合并为一个模块 | 绕过事实、隐私、会话、编排的边界，是 44 号 §7.2 明确禁止的失败模式 |

## 影响的用户控制、事实、资料与无障碍路径

- 事实 / 观察分离、删除屏障、控制优先等红线在 `services/` 内有独立归属。
- 用户端的无障碍语义、状态文案与控制入口与后端引用同一份合同，避免两套解释。
- 用户端目录不得存放密钥、长期用户记录或人工投诉材料（44 号 §4.3）。

## 证据来源

44 号 §4.1 / §4.2 / §4.3 的结构设计 + 产品负责人确认。尚无实测证据。

## 放行条件

- 新成员能在无口头指导的情况下识别 `apps`、`services`、`packages`、`operations`、`research` 的边界；
- `services/privacy`、`packages/evaluation`、`operations/data-governance`、`research/decisions` 与用户端和事实服务同级存在；
- `packages/contracts` 能覆盖用户端所需的状态与事件。

## 回退条件

若 Flutter 工具链导致 S0 环境门槛过高（例如 Android SDK / Visual Studio 无法安装），可先只保留 web 目标（施工设计 D3），但**目录结构不拆分**。

## 下次复核

S2 契约起点验收时。
