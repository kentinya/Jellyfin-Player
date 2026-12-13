# RC10 播放验收 · Windows

本表适用于 RC10 测试分支。自动化测试只验证媒体分类和播放选择，不能替代显卡、显示器及 Jellyfin 真机测试。没有实测记录的项目一律记为「未测」。

## 准备

1. 在 Jellyfin 测试库准备已知来源的本地文件：SDR、HDR10、Dolby Vision P5、P7（通用检查）、P7 Level 6（专项检查）、P8.1。P7 Level 6 片源可用于通用检查，两个结果分别记录。只用有权使用的片源。记录文件 SHA-256，避免将重新封装或不同版本误认成同一个样本。内容名和服务器地址无需写进公开记录。
2. 用 `ffprobe -v error -select_streams v:0 -show_streams -of json "样片.mkv"`核对编码、像素格式、色域、传递函数，以及 Dolby Vision 配置（如有）。若容器、工具版本不暴露 DV 信息，就记录「未确认」，不要单靠文件名认定 Profile。
3. 固定 Windows HDR 开关、显示器、显卡驱动、客户端版本、Jellyfin 版本、播放策略和音轨/字幕。首次用普通 SDR 输出；有 HDR 显示器再重跑 HDR 项。比较时不要同时换片源和播放状态。

## 最小测试矩阵

| 样本 | 片源证据 | 原画优先 | 强制原画 |
| --- | --- | --- | --- |
| SDR | BT.709 的已知 SDR 样片 | 正常色彩；能直放时走直放 | 可直放时正常播放，不请求服务器转码 |
| HDR10 | 已确认的 HDR10，通常为 BT.2020 + PQ + 10 bit，核对元数据 | 检查画面正常；在 HDR 和 SDR 屏下各记录一次目标传递函数（可测时） | 允许本地映射或软解，但不得转码 |
| DV P5 | DV Profile 5，不以 HDR10 基础层作兜底 | 记录本地播放或兼容转码；不能将错误色彩、黑屏或只有声音记为通过 | 支持时本地播放，不支持时明确失败；控制台无转码 |
| DV P7 | DV Profile 7；如可识别，注明 MEL/FEL | 单独记录基础层显示和转码；可见画面不等于已验证增强层 | 本地路径可用才播放；不请求转码 |
| DV P7 Level 6（P7.6） | `dvhe.07.06`；核对 `dv_profile=7`、`dv_level=6`，不要把基础层兼容 ID 6 当成 Level 6 | 若 Jellyfin 返回显式 Profile 和 Level，按 `I` 确认「原始媒体」显示「Dolby Vision P7 · Level 6」；不应标为 P8.1。记录直放／回退、起播及拖动结果；仅看到可用画面不证明增强层或 Dolby Vision 实际输出 | 本地路径可用才播放；对照控制台确认没有服务器转码 |
| DV P8.1 | Profile 8 + BL signal compatibility ID 1 | 本地能播时记录原画及实际软硬解；不能播时记录兼容回退 | 本地软解可用；无本地兼容路径时明确失败，无服务器转码 |

「是否直放」以播放器当前路径和 Jellyfin 控制台对照；仅音频转码或重封装不要记作视频重编码。按 `I` 分别看原片、解码、渲染目标和性能。mpv 的目标色域／传递函数不是屏幕实际收到的信号；用显示器／投影仪的输入信息另行核对，读不到就记「未验证」。不要因为看到“PQ”或“BT.2020”就把实际输出记成 Dolby Vision。

## 5 分钟回归

- **首帧**：点播放，确认海报未退场时没有抢先出声；画面出来后再判断对白与口型。
- **续播／切集**：找确实经服务端转码的项目（不要用直放代替），拖到中段，退出再打开，核对新位置；快速切两集，确认不会跳回旧集。
- **策略**：同一部源文件超过 12 Mbps 的标题，退出并分别用原画优先、流畅优先重开。后一档应选择可用低码率源或服务端协商结果，不把 12 Mbps 当实测网速，也不要求瞬时码率恒定。
- **本地降级**：有可复现的硬解失败片源再测；软解只影响当前播放，全局硬件解码选项及下一片源不变。无对应硬件／片源记「未测」。

## 记录模板

| 项目 | 样本 SHA-256 | 客户端 / Jellyfin / 显卡驱动 | Windows HDR / 屏幕 | 策略 | Jellyfin 路径及原因 | mpv 解码 / 渲染目标 | 显示器输入信号 | 结果 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 例：DV P8.1 | 待填 | 待填 | 待填 | 原画优先 | 待填 | 待填 | 未验证 | 未测 |

先用普通 SDR、HDR10、P8.1 建立可复跑基线；P5、P7 和 P7 Level 6 能取到片源再填实测证据，不能用其他 Profile 代填。复测保留相同时间点。若切换画质算法，先保持输出模式和刷新率不变再做单变量比较。

官方参考：[Dolby Vision codec string（含 dvhe.07.06）](https://ott.dolby.com/OnDelKits/Dolby_Vision_Online_Delivery_Kit/v1/Documentation/Specs/Visio_Profiles/help_files/topics/c_profiles_levels_string.html)、[Dolby Vision Profiles and Levels](https://professionalsupport.dolby.com/s/article/What-is-Dolby-Vision-Profile)、[Dolby Vision 编码与兼容性](https://professionalsupport.dolby.com/s/article/Dolby-Vision-Encoding-of-mezzanine-assets)、[mpv 运行时属性](https://mpv.io/manual/stable/#property-list)。
