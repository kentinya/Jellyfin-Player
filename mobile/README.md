# Jellyfin Cinema · Android 0.2 预览

与 Windows 版共用 Jellyfin API、播放上报与 libmpv，不改 Windows 主线。一个 ARM64 APK 同时支持手机和平板。窗口达到 720 dp 时，片库和搜索使用双栏；缩窄会回到手机布局。

| 功能 | Android 预览 |
| --- | --- |
| 登录和片库 | HTTPS 账号密码、快速连接、保留会话；按账号可见的 Jellyfin 媒体库名称和 ID 分开浏览，支持分页 |
| 找片 | 电影排序、已看／未看和类型筛选；服务器搜索，首页查全库，片库内只查当前库；剧集可选季集条目 |
| 视频播放 | 续播、0.5–2×、播放内选集、内封音轨和字幕；原片可选服务器提供的文本外挂字幕 |
| 播放工具 | 章节、播放诊断、原片进度缩略图，以及服务器提供且可确定时间线的手动跳过片头／片尾 |
| 播放策略 | 默认强制原画，可切换原画优先或约 12 Mbps 的流畅优先；兼容流由 Jellyfin 协商，遵守服务器权限 |
| 音乐 | 音乐库、专辑、曲目、播放队列、上下曲、随机／循环、服务器歌词及有时间标记时的歌词跳转 |

**直放：** H.264/AAC SDR 保持为基础兼容路径；Android 10 及以上仅在系统报告硬解支持对应的 HEVC Main／Main 10，并通过片源分辨率、帧率等复核后，才选择 HEVC SDR 直放。只探测解码能力，不把它当成真机播放或 HDR 输出通过的证据。探测失败不扩大直放范围，强制原画不转码。

**当前边界：**没有宣称支持 Android HDR、杜比视界、Windows WASAPI、HDMI 直通、双字幕、离线下载或后台音乐。章节、进度图及跳过片段还取决于片源和服务器支持。当前 UI/API 测试使用模拟服务，实际设备解码和服务器转码仍待验证。

GitHub Actions 生成 ARM64 调试包，不是商店版或正式签名包。调试签名可能与旧预览不同，无法直接覆盖；不要为了试装贸然卸载已有版本。

在本目录用配有 Android SDK 的 Flutter 开发环境运行：

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

Android 播放依赖 [media_kit Android 原生库](https://pub.dev/packages/media_kit_libs_android_video/versions/1.3.8)。正式对外分发前需核对原生库及其组件的许可证和分发要求。
