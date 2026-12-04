# 荔小枝（Lithia）Live2D 资产

- 来源：用户原创模型，Cubism 5 导出（moc3 v5），仅用于本项目演示。
- 入口：`cheer3_final_16.model3.json`；贴图位于 `cheer3_final_16.4096/`。
- 处理：原始贴图为 6 张 4096×4096（约 22MB、显存约 400MB），Web 版按 **2048×2048**
  重采样后入库（约 1.3MB 总量），路径与文件名保持不变；原图与工程源文件保留在仓库外
  （本机 `D:\workspace\assets-source\荔小枝`），不随仓库分发。
- 未入库：`*.cmo3`（Cubism 工程源文件，66MB）、`*.can3`、`*.psd2live.json`，
  运行时不需要。
- Core 要求：moc3 v5 需要 Cubism 5 Core；本目录上一级
  `live2dcubismcore.min.js` 已换成 Cubism 5 版本，旧的 4.x Core 无法加载本模型。
