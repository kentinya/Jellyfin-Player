<p align="center">
  <img src="docs/readme/banner.webp" alt="Jellyfin Cinema · Windows 与 Android 客户端" width="100%">
</p>

<p align="center">
  <strong>连接你的 Jellyfin，看电影、追剧、听音乐。</strong>
</p>

<p align="center">
  <a href="https://github.com/kentinya/Jellyfin-Player/releases/download/v1.1.1/Jellyfin-Cinema-1.1.1-Windows-x64-Setup.exe"><strong>Windows&nbsp;安装版</strong></a> ·
  <a href="https://github.com/kentinya/Jellyfin-Player/releases/download/v1.1.1/Jellyfin-Cinema-1.1.1-Windows-x64-portable.zip"><strong>便携&nbsp;ZIP</strong></a> ·
  <a href="https://github.com/kentinya/Jellyfin-Player/releases/download/v1.1.1/Jellyfin-Cinema-1.1.1-Android-ARM64.apk"><strong>Android&nbsp;APK</strong></a>
  <br>
  <sub><a href="https://github.com/kentinya/Jellyfin-Player/releases/tag/v1.1.1">v1.1.1 更新说明</a> · <a href="https://github.com/kentinya/Jellyfin-Player/releases/download/v1.1.1/SHA256SUMS-All.txt">SHA-256</a> · <a href="README.en.md">English</a></sub>
</p>

<img src="docs/readme/overview.webp" alt="Windows 和 Android 手机首页，展示推荐海报、继续观看和电影库" width="100%">

## 连接你的媒体库

1. Windows x64 可运行安装程序或完整解压便携包。Android ARM64 手机和平板请安装 APK，已有正式版可直接升级。
2. 打开应用，输入自己的 Jellyfin 服务器地址，例如 `https://jellyfin.example.com`。
3. 用账号密码登录，或在已登录的设备上确认「快速连接」码。登录后，从首页的「继续观看」续播。

## 播放体验

- **电影与剧集**　按类型和观看状态筛选，播放时切换音轨、加载外挂字幕或同时显示两条文本字幕。
- **音乐**　浏览片库时继续听歌。点开迷你播放器查看队列和同步歌词，点击带时间戳的歌词即可跳转。
- **Windows**　支持 HDR 色调映射、去色带、WASAPI 独占和 HDMI 音频直通。
- **Android**　手机支持手势控制和画中画，平板可并排浏览片库与详情。播放器根据片源和设备选择 Media3 或 libmpv。

<p align="center">
  <img src="docs/readme/video.webp" alt="Windows 视频播放与悬浮控制条" width="49%">
  <img src="docs/readme/music.webp" alt="Windows 音乐播放与同步歌词" width="49%">
</p>

<details>
<summary><strong>查看更多截图 · 电影库与平板首页</strong></summary>

<img src="docs/readme/movies.webp" alt="Windows 电影库的海报墙和筛选器" width="100%">
<img src="docs/readme/android-tablet-home.webp" alt="Android 平板横屏首页与侧边导航" width="100%">

</details>

<details>
<summary><strong>Windows 播放快捷键</strong></summary>

| 操作 | 快捷键 |
| --- | --- |
| 播放或暂停 | `Space` 或双击画面 |
| 显示或隐藏控件 | 单击画面 |
| 后退或前进 10 秒 | `←` / `→` |
| 调节音量 / 静音 | `↑` / `↓` 或滚轮，`M` 静音 |
| 切换全屏 / 退出全屏 | `F` 或 `F11`，`Esc` 退出 |
| 播放信息 / 选集 | `I` / `E` |

</details>

<details>
<summary><strong>兼容性与安装说明</strong></summary>

- 媒体内容来自你自己的 Jellyfin 服务器。快速连接、章节、进度缩略图和跳过片头片尾需要服务器或片源提供相应支持。
- HDR、Dolby Vision、HDMI 直通和后台播放取决于片源、设备及系统设置。支持播放 Dolby Vision 片源不保证显示器收到原生杜比视界信号。
- Android 正式版与[开发预览版](https://github.com/kentinya/Jellyfin-Player/actions/workflows/android-preview.yml)可并装，首次使用需分别登录。下载预览构建需要登录 GitHub。

</details>

## 开发与许可

[Windows 构建](安装包构建说明.md) · [Android 构建](.github/workflows/android-preview.yml) · [签名指南](docs/android-signing.md) · [发布清单](RELEASE_CHECKLIST.md) · [更新日志](CHANGELOG.md) · [反馈问题](https://github.com/kentinya/Jellyfin-Player/issues)

<sub>项目代码采用 <a href="LICENSE">GPL-3.0-only</a>。<a href="LICENSING.md">第三方许可与声明</a> · 截图使用示例媒体库，部分图片来自 <a href="https://unsplash.com/license">Unsplash</a>。</sub>
