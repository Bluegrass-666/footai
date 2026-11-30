# scripts — 本地验收与运行脚本（PowerShell 7）

## 目的

把环境核验、红线扫描、服务巡检、契约校验与验收汇总做成**可重复、可审计**的动作，替代文档里的 `make xxx`（决策 D4：Windows 无原生 make）。

**不解决**：业务逻辑、CI 平台配置。

## 合同

| 脚本 | 作用 | 关键行为 |
|---|---|---|
| `env.ps1` | 注入 `.env.local` 到当前会话 | 不落盘、不打印值 |
| `verify-env.ps1` | 版本 / 磁盘 / 权限检查 | 与 `environment-baseline.txt` 比对，差异即失败 |
| `check-defaults.ps1` | 红线静态扫描 | `FEATURE_*=true`、真实密钥前缀、非 local 外部地址、`.env.local` 被跟踪 |
| `dev-up.ps1` / `dev-down.ps1` | compose 包装 | 固定文件路径与 `--env-file` |
| `run-service.ps1 <name>` | 单服务前台启动 | 加载 env、注入 ldflags |
| `check-services.ps1` | 六服务健康巡检 | 启动 → 轮询 → 输出表格 → 停止 |
| `check-contracts.ps1` | 契约存在性与完整性 | 缺事件 / 缺词汇即失败 |
| `web-matrix.ps1` | Web 四格矩阵：构建、确定性测试、静态服务、四格清单 | 含语义树护栏（无头浏览器抓 `flt-semantics`）；没浏览器时记跳过、不算通过 |
| `cleanup-drill.ps1` | 本机数据清理演练 | **默认 `-DryRun`**，二次确认才删除 |
| `acceptance.ps1 -Stage S0\|S1\|S2` | 汇总门禁 | 生成 `docs/acceptance/<stage>-<date>.md`，失败即非零退出 |

**状态：`verify-env.ps1` / `check-defaults.ps1` / `dev-up.ps1` / `dev-down.ps1` / `cleanup-drill.ps1` / `check-contracts.ps1` / `check-services.ps1` 已实现；`run-service.ps1` / `env.ps1` / `acceptance.ps1` 待实现。**

## 场景验收

| 情境 | 期望 |
|---|---|
| 红线被改 | `check-defaults.ps1` 失败并阻断验收 |
| 未填外部密钥 | 服务仍能启动，`/version` 标记未配置 |
| 停掉 postgres | `/readyz` 503、`/healthz` 200 |
| 清理 | 默认只读，未确认归属不前删除 |

## 运行入口

```powershell
pwsh scripts/acceptance.ps1 -Stage S0
```

所有脚本不得读取或输出 `.env.local` 的变量值，不得把个人路径写入验收报告。
