<p align="center">
  <img src="docs/readme/banner.webp" alt="Jellyfin Cinema for Windows and Android" width="100%">
</p>

<p align="center">
  <strong>Watch movies and series or listen to music from your Jellyfin server.</strong>
</p>

<p align="center">
  <a href="https://github.com/kentinya/Jellyfin-Player/releases/latest"><strong>Latest downloads: Windows installer / portable ZIP · Android APK</strong></a>
  <br>
  <sub>Release notes and SHA-256 checksums are on the release page · <a href="README.md">简体中文</a></sub>
</p>

<img src="docs/readme/overview.webp" alt="Windows and Android home screens with featured titles, Continue Watching and the movie library" width="100%">

## Connect your library

1. On Windows x64, run the installer or extract the entire portable ZIP. On Android ARM64, install the signed APK. It can update an existing stable installation.
2. Open the app and enter your Jellyfin server address, such as `https://jellyfin.example.com`.
3. Sign in with your account or approve a Quick Connect code on a signed-in device. Select **Continue Watching** on the home screen to resume playback.
4. To add another server, open **Libraries** and select **+**. Switch using a server card or the server name at the top left of Home. Home shows content from the active server only.

## Appearance

Both platforms offer light and dark glass themes under **Settings → Appearance**. Changing the theme does not affect the video or subtitles.

## Playback

- **Movies and TV** — Filter by genre or watch status. Switch audio tracks, load external subtitles or display two text tracks at once.
- **Music** — Keep listening while you browse. Open the mini player to see your queue and synced lyrics, then select a timed line to jump to it.
- **Windows** — Adjust HDR tone mapping and debanding, enable WASAPI exclusive mode or use HDMI audio passthrough.
- **Android** — Use gestures and picture-in-picture on your phone, or browse titles and details side by side on a tablet. The player selects Media3 or libmpv based on the device and source.

<p align="center">
  <img src="docs/readme/video.webp" alt="Windows video player with floating controls" width="49%">
  <img src="docs/readme/music.webp" alt="Windows music player with synced lyrics" width="49%">
</p>

<details>
<summary><strong>More screenshots · Movie library and tablet home</strong></summary>

<img src="docs/readme/movies.webp" alt="Movie posters and filters on Windows" width="100%">
<img src="docs/readme/android-tablet-home.webp" alt="Home screen with sidebar navigation on an Android tablet" width="100%">

</details>

<details>
<summary><strong>Windows playback shortcuts</strong></summary>

| Action | Shortcut |
| --- | --- |
| Play or pause | `Space` or double-click |
| Show or hide controls | Single-click |
| Back or forward 10 seconds | `←` / `→` |
| Volume / mute | `↑` / `↓` or scroll wheel, `M` to mute |
| Toggle / exit full screen | `F` or `F11`, `Esc` to exit |
| Playback info / episodes | `I` / `E` |

</details>

<details>
<summary><strong>Compatibility and installation</strong></summary>

- Your Jellyfin server supplies the media. Quick Connect, chapters, timeline thumbnails and skip markers depend on server settings or available metadata.
- HDR, Dolby Vision, HDMI passthrough and background playback depend on the source, device and system settings. Playing a Dolby Vision file does not guarantee a native Dolby Vision signal at the display.
- The Android stable app and [development preview](https://github.com/kentinya/Jellyfin-Player/actions/workflows/android-preview.yml) can coexist. Sign in separately to each. Preview downloads require a GitHub account.

</details>

## Development and licensing

[Windows build](.github/workflows/windows-build.yml) · [Android build](.github/workflows/android-preview.yml) · [Signing guide](docs/android-signing.md) · [Changelog](CHANGELOG.md) · [Report an issue](https://github.com/kentinya/Jellyfin-Player/issues)

<sub>Project code uses <a href="LICENSE">GPL-3.0-only</a>. See <a href="LICENSING.md">third-party licenses and notices</a>. Screenshots show a sample library with photos from <a href="https://unsplash.com/license">Unsplash</a>.</sub>
