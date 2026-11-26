# S0 环境基线核验报告

- 生成时间：2026-11-26 16:30:04
- 工作区：`football-backend`（相对路径，不记录个人绝对路径）
- 基线：`environment-baseline.txt`

| 状态 | 项目 | 基线 | 实际 | 说明 |
| --- | --- | --- | --- | --- |
| FAIL | PowerShell 7 | 7.7 | (未安装) | winget install --id Microsoft.PowerShell -e --source winget |
| FAIL | Go | 1.27 | (未安装) | 解压到 D:\tools\go，并把 D:\tools\go\bin 加入用户 PATH |
| FAIL | Flutter | 3.50 | (未安装) | 解压到 D:\tools\flutter，并把 D:\tools\flutter\bin 加入用户 PATH |
| FAIL | Dart | * | (未安装) | 随 Flutter SDK 提供，不应单独安装 |
| FAIL | Docker CLI | 存在即可 | (未安装) | winget install --id Docker.DockerDesktop -e --source winget |
| FAIL | Docker Server | 可连接 | (不可达) | 依赖 Docker CLI 先就绪 |
| FAIL | Docker Compose | v2 | (不可用) | 依赖 Docker CLI 先就绪 |
| FAIL | 磁盘 C: 可用 | ≥ 30 GB | 18.6 GB | 把 SDK、镜像与构建缓存迁到余量更大的盘，清理后再继续 |
| WARN | 工作区位置 | 非桌面/下载/同步盘 | (位于个人目录) | 44 号 §3.3 要求工作区不在桌面、下载目录或同步盘；迁移后重新核验 |
| PASS | 工作区可写 | 可创建并删除临时文件 | 通过 |  |
| PASS | 基线文件 | 存在且可解析 | environment-baseline.txt | 6 项 key/value |

结果：通过 2 / 警告 1 / 阻断 8
