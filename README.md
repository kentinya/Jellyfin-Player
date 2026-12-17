<p align="center"><img src="docs/readme/cover.svg" alt="Jellyfin Cinema · Windows x64" width="100%"></p>

<p align="center"><strong>连接自己的 Jellyfin，接着看、接着听。</strong><br>电影、剧集与音乐在同一个客户端。Windows x64 提供安装包，安卓手机和平板提供 ARM64 预览版。</p>

<p align="center"><strong>简体中文</strong> · <a href="README.en.md">English</a></p>

| 平台 | 下载 |
| :--- | :--- |
| **Windows x64 · 已发布版本** | [GitHub Releases](https://github.com/kentinya/Jellyfin-Player/releases) · 在 Assets 中选择安装包或便携包 |
| **Android ARM64 · 预览版** | [Android 构建记录](https://github.com/kentinya/Jellyfin-Player/actions/workflows/android-preview.yml) · 选择一次成功构建，在 Artifacts 下载预览包（需登录 GitHub） |

安卓预览包不是正式版；调试签名不同的版本可能无法直接覆盖。先保留已安装版本及其本地登录和设置，不建议仅为试用而卸载。

## 界面一览 · Windows

**首页**　全宽大海报由你手动切换；下方直接接上「继续观看」和最近入库。

<img src="docs/readme/home.webp" alt="Jellyfin Cinema 首页：大海报、顶部导航与继续观看" width="100%">

| 电影库 | 视频播放 |
| :--- | :--- |
| <img src="docs/readme/movies.webp" alt="支持按类型和观看状态筛选的电影海报墙" width="100%"> | <img src="docs/readme/video.webp" alt="视频播放时底部的悬浮控制条" width="100%"> |
| 按最近入库、发行年份或片名排序，也可以按类型和观看状态筛选。 | 按钮收进悬浮控制条：进度在上，播放／暂停居中，选集、音轨、字幕与全屏在右。 |

**音乐 · 正在播放**　点底栏封面展开。左侧是封面和曲目信息，右侧可切换歌词与队列。有时间戳的歌词会跟随播放，也可以点击歌词跳转。

<img src="docs/readme/music.webp" alt="音乐正在播放页：左侧专辑封面，右侧同步歌词，底部常驻控制栏" width="100%">

<sub>截图由应用画面渲染，使用示例媒体库；示例图片来自 <a href="https://unsplash.com/license">Unsplash</a>。</sub>

## 快速上手

1. 在 [Windows 发布列表](https://github.com/kentinya/Jellyfin-Player/releases) 的 **Assets** 下载 Windows x64 安装版（`Setup.exe`），或下载便携版（`portable.zip`）并完整解压后运行。
2. 打开应用，填写自己的 Jellyfin 服务器地址，例如 `https://jellyfin.example.com`。使用账号密码登录；服务器开启了 **快速连接**，也可以用已登录的设备确认连接码。
3. 从首页续播，或按服务器的媒体库浏览。Jellyfin Cinema 是客户端，不提供影视或音乐内容。

想校验下载文件？可在 PowerShell 运行 `Get-FileHash .\<文件名> -Algorithm SHA256`，与同一 Release 的 `SHA256SUMS.txt` 对照。

## 播放功能

| 功能 | 说明 |
| :--- | :--- |
| **视频直放与续播** | 提供原画优先、强制原画和流畅优先；在「播放信息」中查看直放、封装转换或转码等实际播放路径。 |
| **画质与音频** | 支持 HDR 色调映射、缩放和去色带等画质设置；提供可选的 WASAPI 独占及 HDMI 音频直通。实际输出取决于片源、解码器、Windows 设置和外接设备。 |
| **追剧与字幕** | 继续观看、下一集、章节和双文本字幕；进度缩略图和手动跳过片头片尾取决于服务端是否提供对应数据。 |
| **音乐播放** | 应用内常驻底栏、播放队列、随机和循环；有歌词的歌曲可在「正在播放」页阅读，收起后音乐继续播放。 |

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

## 安卓预览版

适配手机和平板，支持按实际 Jellyfin 媒体库浏览、续播、音轨和字幕切换，以及画中画。不同设备的解码器、显示器和输出路径不同，不能仅凭片源格式断定实际 HDR 或音频直通结果。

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
- 发布版本标签对应的 GitHub Release 后，[Windows installer build](.github/workflows/windows-build.yml) 会构建该标签、校验并上传 Windows x64 安装包与便携包。普通 push / PR 只执行检查，不上传 Release。
- 若已发布的 Release 缺少安装包，可从 `main` 手动运行该工作流，并填写准确的 `release_tag`；不会覆盖同名但内容不同的资产。
- 新版 Jellyfin 的认证使用 `Authorization: MediaBrowser …`，不依赖旧式 `X-Emby-*` 认证头。仅在服务器启用了对应功能时使用快速连接。

</details>

### 兼容性与依赖

直放资格由 Jellyfin 服务端、源文件、字幕和设备共同决定。Dolby Vision 的处理路径不代表经过杜比认证，也不保证显示器收到原生 Dolby Vision 信号。

[播放验证矩阵](docs/rc10-playback-validation.md) · [发布检查清单](RELEASE_CHECKLIST.md) · [Windows 运行库来源](docs/windows-runtime-provenance.md) · [第三方许可声明](THIRD_PARTY_NOTICES.md)

项目代码采用 [GPL-3.0-only](LICENSE)。第三方组件保留各自的[许可与声明](LICENSING.md)。
