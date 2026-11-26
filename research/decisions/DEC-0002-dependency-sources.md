# DEC-0002 依赖源与代理配置

> 状态：**已确认**（2026-11-26，由负责人批准执行）
> 记录日期：2026-11-26

## 用户问题

S2 需要引入 `jackc/pgx/v5`、`redis/go-redis/v9` 与 Flutter 依赖。官方源中 `proxy.golang.org` 在本机不可达，且 git 全局代理指向了一个错误端口，导致所有依赖拉取失败、阻塞施工。

## 选择的方案

| 工具 | 配置 | 值 |
|---|---|---|
| git | 移除 `http.proxy` / `https.proxy` | 直连（实测 3/3 可达） |
| Go | `GOPROXY` | `https://goproxy.cn,direct` |
| Go | `GOMODCACHE` / `GOCACHE` | `D:\tools\go-mod-cache` / `D:\tools\go-build-cache` |
| Dart/Flutter | 不设 `PUB_HOSTED_URL` | 保持官方 `pub.dev`（实测可返回包元数据） |

## 没有选择的方案与原因

| 未选方案 | 原因 |
|---|---|
| 全部使用官方源 | `proxy.golang.org` 直连 3 轮全部失败（curl 退出码 35，TLS 连接被中断），Go 无法工作 |
| 把 pub 也切到 `pub.flutter-io.cn` | 官方 `pub.dev` 实测可用且能返回真实包元数据；减少一个第三方依赖 |
| 修好本地代理后全部走代理 | 系统代理 `127.0.0.1:7897`（verge-mihomo）当前节点不可用，经它访问 HTTPS 全部失败；不把施工阻塞在对第三方代理软件的排障上 |

## 证据来源

本机实测（2026-11-26，3 轮直连，绕过系统代理）：

| 目标 | 结果 |
|---|---|
| github.com | 3/3 成功（200） |
| proxy.golang.org | 0/3 成功 |
| pub.dev | 2/3 成功，可返回包元数据 |
| goproxy.cn | 2/3 成功，实测可拉取 `go-redis` v9 版本列表 |
| pub.flutter-io.cn | 2/3 成功 |

拉取实测：
- `go get github.com/redis/go-redis/v9@latest` → 退出码 0，7.8 秒
- `go get github.com/jackc/pgx/v5@latest` → 退出码 0，2.8 秒（缓存已落 D 盘）
- `dart pub get`（依赖 `http`）→ 退出码 0，解析 11 个依赖，1.6 秒

## 影响的用户控制、事实、资料与无障碍路径

不直接影响产品边界。影响的是**进入项目的第三方代码来源**：经 `goproxy.cn`（七牛云运营）获取的 Go 模块仍受 `go.sum` 与 GOSUMDB 校验，但镜像运营方是可变更的第三方。

## 放行条件

- 依赖拉取退出码为 0；
- `go.sum` 正常生成并可校验；
- 缓存不落在 C 盘。

## 回退条件

- 若 `goproxy.cn` 出现不可用或校验异常：`go env -w GOPROXY=direct`（github 直连可用）或改用组织内网代理；
- 若本地代理恢复可用：可改为 `GOPROXY=https://proxy.golang.org,direct` 并重新评估。

## 下次复核

S2 结束时；或 `goproxy.cn` 出现任何校验失败、可用性问题时立即复核。

## 备注（对既有记录的更正）

S0.md 早期版本记录"github / pub.dev 全不可达"，该结论不准确：当时的测试使用 `Invoke-WebRequest`，会自动走系统代理 `127.0.0.1:7897`，而该代理节点不可用，导致所有 HTTPS 请求失败。绕过系统代理后，github 与 pub.dev 均可直连。此更正已同步到 S0.md。
