<p align="center"><img src="docs/readme/cover.svg" alt="Jellyfin Cinema · Windows / Android" width="100%"></p>

<p align="center"><strong>连接自己的 Jellyfin，接着看、接着听。</strong><br>电影、剧集与音乐在同一个客户端。Windows x64 提供安装包，安卓手机和平板提供 ARM64 预览版。</p>

<p align="center"><strong>简体中文</strong> · <a href="README.en.md">English</a></p>

| 你要下载的版本 | 去哪里 |
| :--- | :--- |
| **正式版** | [GitHub Releases](https://github.com/kentinya/Jellyfin-Player/releases) · 两端同步版的同一条 Release 会同时列出 Windows x64 安装包、便携包和 Android ARM64 APK。旧版 Release 只有 Windows 资产。 |
| **Android 开发预览** | [ARM64 预览构建](https://github.com/kentinya/Jellyfin-Player/actions/workflows/android-preview.yml?query=branch%3Aandroid%2Fmobile-preview) · 选成功的一次，在 Artifacts 下载（需登录 GitHub）。 |

预览包和正式 APK 可并装。正式版第一次打开需登录自己的服务器，之后同签名版本可覆盖升级；不同调试签名的预览包不一定能相互覆盖。不要为试用先卸载已有预览。

## 界面一览 · Windows

**首页**　全宽大海报由你手动切换；下方直接接上「继续观看」和最近入库。

<img src="docs/readme/home.webp" alt="Jellyfin Cinema 首页：大海报、顶部导航与继续观看" width="100%">

| 电影库 | 视频播放 |
| :--- | :--- |
| <img src="docs/readme/movies.webp" alt="支持按类型和观看状态筛选的电影海报墙" width="100%"> | <img src="docs/readme/video.webp" alt="视频播放时底部的悬浮控制条" width="100%"> |
| 按最近入库、发行年份或片名排序，也可以按类型和观看状态筛选。 | 按钮收进悬浮控制条：进度在上，播放／暂停居中，选集、音轨、字幕与全屏在右。 |

**音乐 · 正在播放**　点底栏封面展开。左侧是封面和曲目信息，右侧可切换歌词与队列。有时间戳的歌词会跟随播放，也可以点击歌词跳转。

<img src="docs/readme/music.webp" alt="音乐正在播放页：左侧专辑封面，右侧同步歌词，底部常驻控制栏" width="100%">

<sub>首页来自当前 Flutter 桌面布局的示例渲染；播放和音乐保留实拍示例。示例图片来自 <a href="https://unsplash.com/license">Unsplash</a>。</sub>

## 快速上手

1. 在 [发布列表](https://github.com/kentinya/Jellyfin-Player/releases) 的 **Assets** 下载 Windows x64 安装版（`Setup.exe`），或下载便携版（`portable.zip`）并完整解压后运行。Android 用户可安装同一 Release 里的签名 APK；尚无正式 APK 时请按上方链接选择预览。
2. 打开应用，填写自己的 Jellyfin 服务器地址，例如 `https://jellyfin.example.com`。使用账号密码登录；服务器开启了 **快速连接**，也可以用已登录的设备确认连接码。
3. 从首页续播，或按服务器的媒体库浏览。Jellyfin Cinema 是客户端，不提供影视或音乐内容。

想校验下载文件？可在 PowerShell 运行 `Get-FileHash .\<文件名> -Algorithm SHA256`，与同一 Release 的 `SHA256SUMS.txt`（Windows）或 `SHA256SUMS-Android.txt` 对照。

## 当前代码支持什么

下表描述主分支，不代表旧版安装包已经包含这些功能。

| 场景 | Windows | Android |
| :--- | :--- | :--- |
| **片库与登录** | 按 Jellyfin 实际媒体库导航，首页有特色海报、继续观看和最近入库；设备 ID 持久化。 | 适配手机和平板，按实际媒体库浏览，支持搜索、筛选、快速连接和续播。 |
| **连接恢复** | 断网或 403 保留登录并可重试；401 引导重登；退出会尝试撤销服务端会话。 | 启动先验证已保存会话；401 引导重登，403 或断网保留。可信局域网 HTTP 可记住登录，换网需确认；支持解析到私有 IPv4 的域名和同源 Jellyfin HLS。 |
| **视频与字幕** | 原画优先、强制原画、流畅优先；转码可同源换音轨/字幕并从当前位置继续；章节、双文本字幕、进度缩略图与手动跳片头片尾。 | libmpv 与 Media3 按设备和片源选择；支持画中画、手势、音轨、外挂及双文本字幕；章节、缩略图和跳片头片尾取决于片源和服务端。 |
| **画质与音频** | HDR 色调映射、缩放、去色带；可选 WASAPI 独占与 HDMI 直通。硬解、直通和播放偏好可保存。 | 支持适配设备的 HDR / Dolby Vision 播放路径；SDR 屏可对兼容的 HDR 原片本地映射。libmpv 纹理路径可调缩放、色度重建和去色带；兼容 HDMI 路由可尝试直通。 |
| **音乐** | 独立音量、多碟顺序、队列、随机不重复、歌词和常驻底栏。 | 跨库和回首页不断歌、迷你播放器、歌词、系统媒体控件；临时失焦后可恢复，拔耳机或手动暂停后不会自行恢复。 |

<details>
<summary><strong>视频快捷键</strong></summary>

| 操作 | 快捷键 |
| :--- | :--- |
| 播放／暂停 | `Space` 或双击画面 |
| 显示／隐藏控件 | 单击画面 |
| 后退／前进 10 秒 | `←` / `→` |
| 调节音量／静音 | `↑` / `↓` 或滚轮；`M` 静音 |
| 全屏／退出全屏 | `F` 或 `F11`；`Esc` 退出 |
| 播放信息／选集 | `I` / `E` |

</details>

## Android 手机和平板

手机布局用底部导航，平板布局并排显示片库和详情。下图为当前 Flutter 应用用示例片库实际渲染的画面。

| 手机 | 平板 |
| :---: | :---: |
| <img src="docs/readme/android-phone-home.webp" alt="安卓版手机首页" width="270"> | <img src="docs/readme/android-tablet-home.webp" alt="安卓版平板双栏首页" width="630"> |

普通视频可用画中画；后台音乐由系统媒体服务承载，不等于保证所有设备灭屏不断流。耳机切换、各机型 HDR/Dolby Vision 面板输出、HDMI 功放直通仍需要对应真机验证。

[安卓构建说明](mobile/README.md) · [桌面功能对照](mobile/DESKTOP_PARITY.md)

## 开发与构建

项目使用 **Flutter** 构建界面、**libmpv** 播放媒体。Windows 构建使用 CI 中固定的 Flutter 版本、Visual Studio 的「使用 C++ 的桌面开发」工作负载；生成安装程序另需 Inno Setup 6。

<details>
<summary><strong>本地 Windows 构建与发布说明</strong></summary>

在仓库根目录用 PowerShell 执行：

```powershell
powershell -ExecutionPolicy Bypass -File tool/check_windows.ps1
powershell -ExecutionPolicy Bypass -File tool/package_windows.ps1 -RequireInstaller
powershell -ExecutionPolicy Bypass -File tool/verify_release.ps1
```

- 成功后在 `dist/` 查看安装包、便携包和 `SHA256SUMS.txt`。只需要便携包且未安装 Inno Setup 时，可去掉 `-RequireInstaller`。
- 普通 Windows CI 只构建和验证，不创建 Release。[双平台发布流程](.github/workflows/paired-release.yml) 从同一提交构建签名 APK、Windows 安装包和便携包，核对对应源码与校验值后，在同一 Release 中一起发布；测试或分发门禁未通过时不发布。
- 新版 Jellyfin 的认证使用 `Authorization: MediaBrowser …`，不依赖旧式 `X-Emby-*` 认证头。仅在服务器启用了对应功能时使用快速连接。

</details>

### 兼容性与依赖

直放资格由 Jellyfin 服务端、源文件、字幕和设备共同决定。Dolby Vision 的处理路径不代表经过杜比认证，也不保证显示器收到原生 Dolby Vision 信号。

[播放验证矩阵](docs/rc10-playback-validation.md) · [发布检查清单](RELEASE_CHECKLIST.md) · [Windows 运行库来源](docs/windows-runtime-provenance.md) · [第三方许可声明](THIRD_PARTY_NOTICES.md)

[Android 首次签名说明](docs/android-signing.md) · [Android 原生组件声明](mobile/android/ANDROID_NATIVE_NOTICES.md)

项目代码采用 [GPL-3.0-only](LICENSE)。第三方组件保留各自的[许可与声明](LICENSING.md)。
