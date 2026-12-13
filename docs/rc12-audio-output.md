# RC12 · 本机音频输出诊断

播放中按 I，在「渲染与显示」查看「播放器音频输出」。它来自 [mpv 音频输出参数](https://mpv.io/manual/stable/#property-list) 和 [已知样本格式](https://github.com/mpv-player/mpv/blob/v0.42.0/audio/format.c)，不是 Jellyfin 片源标签、请求直通选项或 Windows 首选设置。

- PCM：只在读到已知 PCM 样本格式时标记；内核输出声道和采样率各自单列。
- 码流直通：识别已知 IEC 61937 封装中的编码族，如 Dolby TrueHD、Dolby Digital Plus、DTS-HD。不把载波声道当成实际扬声器声道；不从编码族推断 Atmos、DTS:X；以功放或回音壁的输入信息确认接收端解码。
- 未确认：未读出或不认识的格式保留原始格式行，不能据此认定直通，也不能认定 PCM。

首版只读，不打开独占或直通，不改变音量、声道配置、音轨或播放协商。真机第一轮用普通 AAC/AC3 音轨，检查现有 PCM 输出。实际电影音轨直通和 WASAPI 独占在后续单独开发与验收；仅看到 WASAPI 后端不能证明独占。
