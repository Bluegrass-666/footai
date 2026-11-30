# Tasks

## 1. 检查本身

- [x] 1.1 在 `scripts/web-matrix.ps1` 加一项检查：构建成功后，用已起的静态服务地址调浏览器 `--dump-dom`，读回 DOM；验证：脚本输出里出现该项的 PASS/SKIP/FAIL 行。
- [x] 1.2 浏览器探测顺序 Chrome → Edge，路径写死常见安装位置并回退到 PATH；验证：本机两个都装时走 Chrome，临时改名 Chrome 后可走 Edge（或明确报找不到）。
- [x] 1.3 等待策略：`--virtual-time-budget=5000`，抓不到语义节点时隔 2 秒重试一次；验证：正常构建下第一次就通过，人为去掉 `ensureSemantics` 后两次都失败。
- [x] 1.4 失败输出：DOM 长度、是否含 `flt-semantics-placeholder`、是否含 `flutter-view`、前 200 字符；验证：三种情形（没有 Flutter / 有占位按钮无语义树 / 正常）输出可区分。

## 2. 退出码与汇总

- [x] 2.1 FAIL 让脚本以非零退出；SKIP 不改变退出码但打印「未验证」；验证：分别构造两种情形跑脚本看退出码。
- [x] 2.2 汇总报告里能看出这一项的状态（通过 / 跳过 / 失败）；验证：`CP6-web-matrix-<date>.md` 的脚本检查行数与结论一致。

## 3. 验收场景（先写场景再实现）

- [x] 3.1 场景 A「关掉语义树就变红」：临时注释 `ensureSemantics`、构建、跑脚本，必须失败；之后恢复并确认通过。验证：两次运行输出都留存。
- [x] 3.2 场景 B「没有浏览器时跳过」：把浏览器探测函数指向不存在的路径跑一次，必须出现 SKIP 且退出码为 0。验证：输出留存。

## 4. 文档

- [x] 4.1 `docs/acceptance/CP6-screen-reader-check.md` 补一节「护栏」：检查做什么、失败意味着什么、什么时候会显示跳过；验证：文档与脚本行为一致。
- [x] 4.2 `scripts/README.md` 若有脚本清单，补一行说明；没有则跳过并记录原因。

## 5. 回归

- [x] 5.1 `pwsh scripts/acceptance.ps1 -Stage S2`（或矩阵那一步）跑通，确认新检查没有拖慢或打断既有门禁；验证：`acceptance.ps1 -Stage CP6d` 跑过，矩阵这一步通过；门禁整体红是因为服务停着（`web-scenario` 创建会话得到 503），与护栏无关。
- [x] 5.2 确认没有新增依赖：`git diff` 里不出现 `package.json`、`node_modules`、Playwright 下载缓存。验证：diff 里没有 `package.json`、`node_modules`、Playwright。
