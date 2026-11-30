# 声音演示运行手册

## 触发信号

要给人演示「能出声」这一版时使用。

## 责任角色

负责人。开启声音属于高影响操作，演示前后由负责人确认。

## 最小权限

- 只在本机或演示实例上开启，端口只监听回环。
- 演示链接只在演示窗口内有效，带口令，结束后立即关闭。
- 不传播演示录屏。

## 与用户有关的影响说明

- 这一版的参考音**没有第三方书面许可**，只有负责人的内部使用授权（`operations/content-governance/voice-authorization-20261130.md`）。演示时不得对外表述为"已获授权的声音"。
- `VOICE_CAPABILITY` 默认已是 `local`；要关闭就显式设 `off`，会话立刻回到仅文字。

## 启动与回退

```powershell
# 默认：声音开启
# 回退：显式关闭
$env:VOICE_CAPABILITY = 'off'
```

回退后新建会话读取为 `text_only=true`，设置 `text_only=false` 返回 409 `capability_unavailable`；不需要回滚数据库。
