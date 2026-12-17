# Android / Windows 播放能力对齐

这里区分「已有入口」「协商路径可用」「已在实际设备验证」，不以播放器 UI 出现作为硬件能力通过。

| Windows 能力 | Android 状态与验收 |
| --- | --- |
| SDR 原画与服务器回退 | 现有 H.264、按设备探测的 HEVC；按本机 libmpv 解码器声明音轨，尝试保留视频只转音频。需真机与 Jellyfin 场景验证。 |
| 其他视频解码 | VP8、VP9 Profile 0、AV1 Main 8/10 已按 Android 硬解能力协商 SDR，检查片源尺寸、帧率和对应配置；待真机。VP9 高位深与 VC-1、MPEG-2/4、ProRes、FFV1 等仍需评估。 |
| HDR、杜比视界及画质选项 | 播放诊断已分开读取 Jellyfin 原片格式、mpv 解码色彩、mpv 渲染目标及安卓当前屏幕/模式声明能力。MediaKit 安卓纹理输出的实体屏幕 HDR 状态无可靠回读，显示「未确认」，不改变原画 HDR 拦截或安卓窗口模式。HDR10、HLG、DV P5/P7/P8 需分别真机验收；显示能力和 PQ 目标不是实际 HDR 信号证据。 |
| 专业音频 | 本机解码与输出参数分开。WASAPI 属于 Windows，Android 独占/直通需要 Android 输出链路和实体接收器验证；Atmos/DTS:X 等不可由源文件标签推断。 |
| 流畅度 | 新增逐秒读取的播放流畅度面板：安卓报告的刷新率、视频帧率、理论节奏、缓存暂停、解码/渲染丢帧累计和增量；文件级音频延迟 ±1000 ms。不会切换系统刷新率；高码率缓存默认关闭，按安卓内存状态选取前向缓存上限（64／96／128 MiB），内存不足保持默认；诊断区分播放器上限与实际缓存时长。实际屏幕呈现、安卓真机缓存收益待验证。 |
| 进阶播放 | 已有章节、手动跳片头片尾、Trickplay、内封音轨/字幕、服务器文本字幕；第二条内封文本字幕按当前文件选择，主字幕独立；原画以外与双字幕真机效果待验。 |
| 片库和音乐 | 已有登录/快速连接、续播、实际片库、筛选搜索、音乐队列和同步歌词；移动端后台音乐和真实设备升级仍需独立验收。 |

## HDR 真机验收入口

播放后打开「播放设置 → 播放诊断」。用同一屏幕依次对读 SDR 参照、服务器兼容流及后续可用的 HDR 原片。记录送流方式、原片/解码色彩、渲染目标、屏幕支持格式和显示设备独立报告的状态。只有显示设备或可信系统回读能区分实际 SDR / HDR / Dolby Vision 时才标为输出验证通过；仅看到 PQ、BT.2020 或设备能力不算通过。

- Android 文档：[HDR 播放与输出表面](https://developer.android.com/media/grow/hdr-playback)；[Display.Mode](https://developer.android.com/reference/android/view/Display.Mode)。
- mpv 手册：[video-target-params](https://mpv.io/manual/master/#properties)。
