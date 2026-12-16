# Jellyfin Cinema · Android 开发预览

与 Windows 版共享 Dart 的 Jellyfin API、会话存储与播放上报，不复用 Windows 窗口和控件。Android 预览不会改变 Windows 正式版。

- 手机用底部导航，点海报打开详情；可用内容宽度达到 720 dp 后，改用侧栏与片库／详情双栏。平板分屏变窄时也会切回单栏。
- 预览覆盖 HTTPS 账号密码登录和快速连接、记住会话、继续观看、电影、剧集、服务器搜索与点播。当前目录每类最多展示 60 部。
- 首版播放器只请求直放，验收基线为 SDR H.264 / AAC MP4；不承诺 HDR、杜比视界、转码、音乐页和外挂字幕。可在播放中切换片源内封音轨和字幕。后台暂停，返回前台不会自动继续。
- GitHub Actions 生成 ARM64 调试 APK。它不是 Play 商店版，也未做发布签名、真实 Jellyfin 联调、设备兼容或 HDR 验收。

在本目录用配有 Android SDK 的 Flutter 开发环境运行：

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

Android 播放依赖 [media_kit Android 原生库](https://pub.dev/packages/media_kit_libs_android_video/versions/1.3.8)。对外分发正式包前，应核对 Android 原生库及其组件的许可证和分发要求。
