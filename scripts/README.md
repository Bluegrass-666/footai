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
| `check-services.ps1` | 八服务健康巡检 | 启动 → 轮询 → 输出表格 → 停止 |
| `check-contracts.ps1` | 契约存在性与完整性 | 缺事件 / 缺词汇即失败 |
| `check-release-evidence.ps1 -Candidate <id>` | 发布证据包结构自检（`RG1`） | 六条断言只查结构；缺候选/缺清单退出码 3；**通过不是发布许可** |
| `scenario-*.ps1` / `drill-*.ps1` / `*-scenario.ps1` | 场景与演练脚本族 | 各自头部注释声明覆盖的情境；由 `acceptance.ps1` 的阶段映射调用 |
| `macos-runner/` | macOS 两格的执行包（Chrome 自动 / Safari 人工） | 只含驱动脚本与检查单，不含报告；结果回填到 `docs/acceptance/` |
| `web-matrix.ps1` | Web 四格矩阵：构建、确定性测试、静态服务、四格清单 | 含语义树护栏（无头浏览器抓 `flt-semantics`）；没浏览器时记跳过、不算通过 |
| `cleanup-drill.ps1` | 本机数据清理演练 | **默认 `-DryRun`**，二次确认才删除 |
| `acceptance.ps1 -Stage <代号>` | 阶段门禁汇总 | 代号见脚本 `ValidateSet`；`RG1` 需 `-Candidate`；生成 `docs/acceptance/<stage>-<date>.md`，失败即非零退出 |

**状态**：本表按主旨介绍，不追求逐条穷举；脚本的完整清单以 `scripts/` 目录与 `acceptance.ps1` 的 `ValidateSet` 为准，阶段结果以 `docs/acceptance/` 为准。此前"`acceptance.ps1` 待实现""六服务"等描述已过期，2026-12-01 修正。

## 场景验收

| 情境 | 期望 |
|---|---|
| 红线被改 | `check-defaults.ps1` 失败并阻断验收 |
| 未填外部密钥 | 服务仍能启动，`/version` 标记未配置 |
| 停掉 postgres | `/readyz` 503、`/healthz` 200 |
| 清理 | 默认只读，未确认归属不前删除 |

## 运行入口

```powershell
# 既有阶段（代号见 acceptance.ps1 的 ValidateSet）
pwsh scripts/acceptance.ps1 -Stage DB4

# 发布证据包结构自检（59 号 RG1；候选目录在 docs/release/<候选>/）
pwsh scripts/acceptance.ps1 -Stage RG1 -Candidate 2026.12.1
```

所有脚本不得读取或输出 `.env.local` 的变量值，不得把个人路径写入验收报告。
