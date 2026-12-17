# Android / Windows 播放能力对齐

这里区分「已有入口」「协商路径可用」「已在实际设备验证」，不以播放器 UI 出现作为硬件能力通过。

| Windows 能力 | Android 状态与验收 |
| --- | --- |
| SDR 原画与服务器回退 | 现有 H.264、按设备探测的 HEVC；按本机 libmpv 解码器声明音轨，尝试保留视频只转音频。普通 SDR 原片在起播遇到明确硬解故障时，先等 mpv 自身回退，仍未解出画面则同一原片、同一续播点关闭当前播放器硬解重试一次；不重新协商、不改其他视频的解码设置。需真机与 Jellyfin 场景验证。 |
| 其他视频解码 | VP8、VP9 Profile 0、AV1 Main 8/10 已按 Android 硬解能力协商 SDR，检查片源尺寸、帧率和对应配置；待真机。VP9 高位深与 VC-1、MPEG-2/4、ProRes、FFV1 等仍需评估。 |
| HDR、杜比视界及画质选项 | 播放诊断已分开读取 Jellyfin 原片格式、mpv 解码色彩、mpv 渲染目标及安卓当前屏幕/模式声明能力。MediaKit 安卓纹理输出的实体屏幕 HDR 状态无可靠回读，显示「未确认」，不改变默认 HDR 拦截或安卓窗口模式。独立入口仅对满足屏幕 HDR10 和 HEVC Main 10 HDR10 硬解条件的视频开放单次原片试播，不写观看进度。HDR10、HLG、DV P5/P7/P8 需分别真机验收；显示能力和 PQ 目标不是实际 HDR 信号证据。 |
| 专业音频 | 音频诊断区分原片轨道与当前输入、mpv 输出 PCM/封装码流、安卓报告的已连接设备和声明格式。未取得真实路由或接收器状态时明确标为未确认；不改路由、不主动启用直通，也不把 JOC 或源文件标签当作 Atmos/DTS:X 证据。 |
| 流畅度 | 新增逐秒读取的播放流畅度面板：安卓报告的刷新率、视频帧率、理论节奏、缓存暂停、解码/渲染丢帧累计和增量；文件级音频延迟 ±1000 ms。不会切换系统刷新率；高码率缓存默认关闭，按安卓内存状态选取前向缓存上限（64／96／128 MiB），内存不足保持默认；诊断区分播放器上限与实际缓存时长。实际屏幕呈现、安卓真机缓存收益待验证。 |
| 进阶播放 | 已有章节、手动跳片头片尾、Trickplay、内封音轨/字幕、服务器文本字幕；剧集确认正常播完后提示下一集并允许 8 秒内取消，按正剧季/集排序，不把特别篇、断线或手动退出当作连播；同系列临时记住明确选择的轨道语言和字幕关闭状态，缺失或同语种歧义就保留下一集默认；第二条内封文本字幕按当前文件选择，主字幕独立；原画以外与双字幕真机效果待验。 |
| 片库和音乐 | 已有登录/快速连接、续播、实际片库、筛选搜索、音乐队列和同步歌词；移动端后台音乐和真实设备升级仍需独立验收。 |

## HDR 真机验收入口

播放后打开「播放设置 → 播放诊断」。用同一屏幕依次对读 SDR 参照、服务器兼容流及后续可用的 HDR 原片。记录送流方式、原片/解码色彩、渲染目标、屏幕支持格式和显示设备独立报告的状态。只有显示设备或可信系统回读能区分实际 SDR / HDR / Dolby Vision 时才标为输出验证通过；仅看到 PQ、BT.2020 或设备能力不算通过。

- Android 文档：[HDR 播放与输出表面](https://developer.android.com/media/grow/hdr-playback)；[Display.Mode](https://developer.android.com/reference/android/view/Display.Mode)。
- mpv 手册：[video-target-params](https://mpv.io/manual/master/#properties)。

## HDR10 原片试播

影片详情选择「HDR10 试播」（剧集在该集右侧菜单），确认后只试播该文件。试播从头开始，不发送播放进度、播放开始或结束上报；不请求重封装或转码、不修改保存的播放策略。仅放行服务器确认的静态 HEVC Main 10/10-bit HDR10 并核对实际尺寸、帧率和当前显示设备，不把 HLG、HDR10+、含 Dolby Vision 元数据或信息不明的影片作为 HDR10 试播。

现有 MediaKit/libmpv 仍用 Flutter 纹理链路。本入口证明的是选择、取流与播放链路，不等于输出设备接收 HDR。安卓截图、Jellyfin HDR10 标签、解码 PQ 或色域回读都不能独立作为屏幕 HDR 证明。建议用同一台真机先播放 SDR 样片，再试播放 HDR10 样片，对照「诊断 → 色彩」与显示设备独立报告的状态。没有独立输出证据时只记原片试播结果，屏幕输出仍为未确认。

## 色彩链路定位

「播放诊断 → 查看详情 → 色彩」区分 mpv 的解码出口、滤镜出口与渲染目标。若滤镜出口仍报 PQ/HLG 而渲染目标是已知 SDR 曲线，只能定位到播放器渲染目标边界；如果渲染目标也是 PQ，也不能推断 Flutter 合成后的实体屏幕输出。色彩诊断的复制固定列出送流方式与色彩字段，不含片名、服务器、路径、账号或设备标识。

Android 上 MediaKit 此版本的 `SurfaceProducer` 交给 Flutter 纹理合成，而非独立的视频 `SurfaceView`；生产者选择 ImageReader 或其他实现不等于面板呈现证据。参考 [Flutter SurfaceProducer](https://api.flutter.dev/javadoc/io/flutter/view/TextureRegistry.SurfaceProducer.html)、[Android HDR 播放](https://developer.android.com/media/grow/hdr-playback)和 [mpv 属性](https://mpv.io/manual/stable/#properties)。不把渲染目标、系统截图或屏幕支持列表作为实际输出。

## 原生显示对照试播

影片详情 → HDR10 试播 → 原生显示试播。在原片、屏幕和实际尺寸/帧率/编码能力通过与纹理试播相同的检查后，建立独立实验播放器。仍使用现有 libmpv，明确选择 `mediacodec_embed` + `mediacodec`，目标是 Android 原生 `SurfaceView`（Flutter hybrid composition），不注册 Flutter 视频纹理、不请求服务端转码、不更新观看进度。常规播放和「开始试播」仍使用原有纹理路径。

实验页等 mpv 回报原生输出、MediaCodec 硬解与已知帧尺寸，同时确认表面绑定后才恢复音频。表面丢失、切到后台、读回不符或超时会停止，不暗中回退至纹理或软件解码。保留基础播放/暂停和诊断；字幕、进度拖动与画质选项不在这次对照试播。关闭时先停止、清空 libmpv 的 `wid` 并结束播放器，再延后释放 JNI Surface 句柄。

用同一设备、同一 HDR10 样片分别从两个入口播放。记下两边「播放诊断」中输出后端、硬解、色彩读数，以及显示设备独立报告的状态。原生输出绑定和 MediaCodec 硬解不是面板 HDR 证明；没有外部结果仍标未确认。参考 [mpv Android 嵌入输出](https://mpv.io/manual/stable/#options)和 [Android HDR 播放](https://developer.android.com/media/grow/hdr-playback)。

## 原画直放断线续播

普通 HTTP(S) 原画直放使用 libmpv/FFmpeg 的有界 Range 重连：在原播放器、原 URL 和已读到的字节位置继续，不重新协商、不重新打开文件，也不覆盖音轨、字幕、进度或暂停状态。一般缓冲不触发重新开片；只有引擎报告重连或明确的短暂网络故障并且播放器正缓冲时，显示简短的连接提示。正常 EOF 不重连，不把 401/403/404 或证书故障伪装成可恢复的断网。依赖服务器/代理正确支持 HTTP Range；不将这一策略套用到 HLS、服务端转码或实验 HDR 试播。
