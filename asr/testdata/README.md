# 测试带

`vp3-band.txt` 是一段真人中文录音的**标准文本**，用来算错字率。

音频本身（35.8 秒、16 kHz 单声道 wav）**不入库**：那是真人声音，属于个人资料。
需要复测时把音频放在本机任意位置，用环境变量指过去：

```powershell
$env:VOICE_TEST_BAND = 'C:\path\to\recording.wav'
$env:VOICE_TEST_BAND_TRUTH = 'asr/testdata/vp3-band.txt'
pwsh scripts\acceptance.ps1 -Stage VP3 -ProductDocsRoot <产品文档根>
```

或者直接跑：

```powershell
$env:MODELSCOPE_CACHE = 'D:\modelscope-cache'
pwsh asr\start.ps1
python asr\e2e_check.py --audio <wav> --ground-truth asr/testdata/vp3-band.txt --session <活动会话 id>
```

录音内容覆盖：普通提问、球员名（姆巴佩）、战术词（越位、边裁、角球、补时）、比分。
回合上限 30 秒，脚本只用前 30 秒，标准文本对应同一段。
