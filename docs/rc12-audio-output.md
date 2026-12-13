# RC12 · 本机音频输出诊断

播放中按 I，在「渲染与显示」查看「播放器音频输出」。它来自 [mpv 音频输出参数](https://mpv.io/manual/stable/#property-list) 和 [已知样本格式](https://github.com/mpv-player/mpv/blob/v0.42.0/audio/format.c)，不是 Jellyfin 片源标签、请求直通选项或 Windows 首选设置。

- PCM：只在读到已知 PCM 样本格式时标记；内核输出声道和采样率各自单列。
- 码流直通：识别已知 IEC 61937 封装中的编码族，如 Dolby TrueHD、Dolby Digital Plus、DTS-HD。不把载波声道当成实际扬声器声道；不从编码族推断 Atmos、DTS:X；以功放或回音壁的输入信息确认接收端解码。
- 未确认：未读出或不认识的格式保留原始格式行，不能据此认定直通，也不能认定 PCM。

首版只读。真机第一轮用普通 AAC/AC3 音轨，检查现有 PCM 输出。仅看到 WASAPI 后端不能证明独占。


## Windows：请求 WASAPI 独占

主界面左侧「视频音频输出」（窄栏使用扬声器图标）可以选择「优先请求 WASAPI 独占」。默认共享，应用重启后回到共享；只影响新打开的视频窗口，不影响已播放窗口和音乐，不改独立的码流直通开关。切换不改 Jellyfin 播放方式或声道偏好。

按 I 看「Windows 输出请求」「音频输出后端」「播放器音频输出」。播放器确认的是 [mpv 的独占设置](https://mpv.io/manual/stable/#audio)，不把选项回读当成操作系统已经授予独占。若无声、设备被占用或设备不支持，退出视频，回左栏改为共享，再重新播放。同一设备上先确认共享有声，再尝试独占；真正独占仍需在有条件的 Windows 设备上验证。


## Windows：可选 HDMI 码流直通

在「视频音频输出」菜单单独勾选「HDMI 码流直通」，仅对新打开的视频生效，重启应用恢复关闭。向 [mpv audio-spdif](https://mpv.io/manual/stable/#audio) 请求 AC-3、E-AC-3、TrueHD 和 DTS-HD，不改 Jellyfin 协商或 PCM 独占选项。支持的接收端取决于设备和连接；WASAPI 的压缩码流路径本身可能使用独占设备。没有合适音轨或设备不支持时，实际输出可能为 PCM；不能单从 PCM 读数断定发生了直通失败。若没有声音，退出视频，关闭直通，再重新播放。

按 I 对照「HDMI 直通设置」和「播放器音频输出」。AAC 对照组应保持 PCM；有兼容接收端再测试 TrueHD 或 DTS-HD，核对片源、Jellyfin 路径、播放器输出、接收端读数。Atmos / DTS:X 以接收端信息另行确认。
