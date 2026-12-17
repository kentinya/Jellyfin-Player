<p align="center"><img src="docs/readme/cover.svg" alt="Jellyfin Cinema for Windows" width="100%"></p>

<p align="center"><strong>Pick up where you left off in your Jellyfin library.</strong><br>Browse movies, TV and music in one client. Windows x64 downloads and Android ARM64 previews are available.</p>

<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong></p>

| Platform | Download |
| :--- | :--- |
| **Windows x64 · Releases** | [GitHub Releases](https://github.com/kentinya/Jellyfin-Player/releases). Choose the installer or portable ZIP under Assets. |
| **Android ARM64 · Preview** | [Android builds](https://github.com/kentinya/Jellyfin-Player/actions/workflows/android-preview.yml). Open a successful run and download the preview under Artifacts (GitHub sign-in required). |

Android previews are not stable releases. Debug builds signed with different keys may not install over one another. Keep your existing installation and settings rather than uninstalling just to try a preview.

## Windows screenshots

**Home.** Change the featured poster yourself, then jump back to what you were watching or browse recently added titles.

<img src="docs/readme/home.webp" alt="Home with a featured poster and Continue Watching" width="100%">

| Movie library | Video player |
| :--- | :--- |
| <img src="docs/readme/movies.webp" alt="Filterable movie poster grid" width="100%"> | <img src="docs/readme/video.webp" alt="Floating video controls with a seek bar" width="100%"> |

**Now Playing.** Select the cover in the bottom bar to open the full music player. Switch between the queue and synced lyrics, or select a timed line to seek.

<img src="docs/readme/music.webp" alt="Music player with album art and synced lyrics" width="100%">

<sub>Rendered from the app with a sample library. Sample photos are from <a href="https://unsplash.com/license">Unsplash</a>.</sub>

## Getting started

1. Install the Windows x64 release or fully extract its portable ZIP. To verify the download, compare the SHA-256 from PowerShell's `Get-FileHash` with `SHA256SUMS.txt` from the same release.
2. Enter your Jellyfin server address. Sign in with your account, or approve a Quick Connect code from another signed-in device if your server has enabled it.
3. Pick up from Continue Watching or browse your server's libraries. This client does not host or provide media.

## Playback

- **Video:** Prefer the original, require direct play, or prioritize smooth streaming. Playback Info shows the negotiated path.
- **Picture and sound:** Windows offers HDR tone mapping, scaling, debanding, optional WASAPI exclusive mode and HDMI passthrough. Actual output depends on the source, decoder, OS and connected hardware; a Dolby Vision source does not prove a native Dolby Vision display signal.
- **Episodes and subtitles:** Chapters and dual text subtitles are available on compatible paths. Timeline previews and manual intro/outro skipping require server metadata.
- **Music:** Queue, shuffle, repeat and timed lyrics, with persistent on-screen controls as you browse.
- **Android preview:** Phone and tablet layouts, video and music, resume, audio and subtitle selection, and picture-in-picture. See the [Android guide](mobile/README.md) and [desktop parity notes](mobile/DESKTOP_PARITY.md) for limitations.

## Development

Flutter powers the UI. Windows playback uses libmpv; the Android preview also has a Media3 playback path. Windows requires the Flutter version pinned in CI and the Visual Studio **Desktop development with C++** workload. Building the installer also requires Inno Setup 6.

[Windows build workflow](.github/workflows/windows-build.yml) · [Android build workflow](.github/workflows/android-preview.yml) · [Changelog](CHANGELOG.md) · [Release checklist](RELEASE_CHECKLIST.md) · [Windows runtime provenance](docs/windows-runtime-provenance.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)

Project code: [GPL-3.0-only](LICENSE). See [licensing and third-party notices](LICENSING.md).
